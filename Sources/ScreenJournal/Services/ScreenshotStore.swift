import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AppKit

struct CaptureOutcome {
    let hash: UInt64
    let saved: Bool
    let url: URL?
    let fileSize: Int64
    let width: Int
    let height: Int
}

final class ScreenshotStore {
    static let shared = ScreenshotStore()

    // MARK: - Perceptual hash

    static func dHash(image: CGImage) -> UInt64 {
        let w = 9
        let h = 8
        var pixels = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
            space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return 0 }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var hash: UInt64 = 0
        var bit = 0
        for y in 0..<h {
            for x in 0..<(w - 1) {
                if pixels[y * w + x] > pixels[y * w + x + 1] {
                    hash |= (UInt64(1) << UInt64(bit))
                }
                bit += 1
            }
        }
        return hash
    }

    static func hamming(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    // MARK: - Paths

    private static let folderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy/MM/dd"
        return f
    }()

    private static let fileTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HHmmss"
        return f
    }()

    static func fileURL(root: URL, date: Date, displayID: Int, ext: String) -> URL {
        let dir = root.appendingPathComponent(folderFormatter.string(from: date), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let time = fileTimeFormatter.string(from: date)
        var candidate = dir.appendingPathComponent("\(time)_\(displayID).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(time)_\(displayID)_\(n).\(ext)")
            n += 1
        }
        return candidate
    }

    // MARK: - Saving

    func process(
        image: CGImage, date: Date, displayID: Int,
        format: String, quality: Double, root: URL,
        previousHash: UInt64?, skipDuplicates: Bool, threshold: Int, force: Bool
    ) throws -> CaptureOutcome {
        let hash = Self.dHash(image: image)
        if !force, skipDuplicates, let previousHash, Self.hamming(hash, previousHash) <= threshold {
            return CaptureOutcome(hash: hash, saved: false, url: nil, fileSize: 0, width: image.width, height: image.height)
        }

        let ext = Self.extensionFor(format: format)
        let uti = Self.utiFor(format: format)
        let url = Self.fileURL(root: root, date: date, displayID: displayID, ext: ext)
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, uti, 1, nil) else {
            throw StoreError.encodeFailed
        }
        var props: [CFString: Any] = [:]
        if format != "png" {
            props[kCGImageDestinationLossyCompressionQuality] = max(0.1, min(1.0, quality))
        }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw StoreError.encodeFailed
        }
        let size = Format.fileSize(url)
        return CaptureOutcome(hash: hash, saved: true, url: url, fileSize: size, width: image.width, height: image.height)
    }

    static func extensionFor(format: String) -> String {
        switch format {
        case "jpeg": return "jpg"
        case "png": return "png"
        default: return "heic"
        }
    }

    static func utiFor(format: String) -> CFString {
        switch format {
        case "jpeg": return UTType.jpeg.identifier as CFString
        case "png": return UTType.png.identifier as CFString
        default: return UTType.heic.identifier as CFString
        }
    }

    // MARK: - Deletion & cleanup

    static func isUnderRoot(_ url: URL, root: URL) -> Bool {
        let rootPath = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/")
    }

    /// Deletes a screenshot's DB record and, for self-captured images only, the file on disk.
    static func delete(_ record: ScreenshotRecord, currentRoot: URL) {
        if !record.isLegacy {
            let url = record.url
            let legacyPath = AppConfig.legacyDir.standardizedFileURL.path + "/"
            let allowedRoots = [currentRoot, AppConfig.defaultScreenshotDir]
            let isLegacyFile = url.standardizedFileURL.path.hasPrefix(legacyPath)
            // Only ever remove files inside the app's own screenshot roots and never legacy files.
            if !isLegacyFile, allowedRoots.contains(where: { isUnderRoot(url, root: $0) }) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        _ = Database.shared.deleteScreenshot(id: record.id)
    }

    struct CleanupResult {
        let deletedCount: Int
        let freedBytes: Int64
    }

    func cleanup(retentionDays: Int, maxStorageGB: Int, root: URL) -> CleanupResult {
        let records = Database.shared.selfScreenshotsOldestFirst()
        guard !records.isEmpty else { return CleanupResult(deletedCount: 0, freedBytes: 0) }

        let now = Date()
        let cutoff: Date? = retentionDays > 0 ? now.addingTimeInterval(-Double(retentionDays) * 86400) : nil
        let maxBytes: Int64 = maxStorageGB > 0 ? Int64(maxStorageGB) * 1024 * 1024 * 1024 : 0

        var total: Int64 = records.reduce(0) { $0 + $1.fileSize }
        var toDelete: [ScreenshotRecord] = []
        var kept: [ScreenshotRecord] = []

        for rec in records {
            if let cutoff, rec.capturedAt < cutoff {
                toDelete.append(rec)
                total -= rec.fileSize
            } else {
                kept.append(rec)
            }
        }
        if maxBytes > 0, total > maxBytes {
            for rec in kept {
                if total <= maxBytes { break }
                toDelete.append(rec)
                total -= rec.fileSize
            }
        }

        var deleted = 0
        var freed: Int64 = 0
        for rec in toDelete {
            if Self.isUnderRoot(rec.url, root: root) {
                let size = rec.fileSize
                try? FileManager.default.removeItem(at: rec.url)
                _ = Database.shared.deleteScreenshot(id: rec.id)
                deleted += 1
                freed += size
            } else {
                // File is outside the configured save root (user changed setting).
                // Still drop the DB row so the index doesn't keep dangling entries.
                _ = Database.shared.deleteScreenshot(id: rec.id)
                deleted += 1
                freed += rec.fileSize
            }
        }
        return CleanupResult(deletedCount: deleted, freedBytes: freed)
    }

    // MARK: - Legacy (小黑日报) indexing

    private static let legacyStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    /// Walks ~/xiaohei-daily and indexes XHDyyyyMMddHHmmss.png files read-only.
    func indexLegacy(progress: ((Int) -> Void)? = nil) -> Int {
        let root = AppConfig.legacyDir
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else { return 0 }
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return 0 }

        var inserted = 0
        var scanned = 0
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            guard name.hasPrefix("XHD"), name.hasSuffix(".png") else { continue }
            let base = url.deletingPathExtension().lastPathComponent
            guard base.count == 17 else { continue }
            let stamp = String(base.dropFirst(3))
            guard stamp.allSatisfy({ $0.isNumber }), let date = Self.legacyStampFormatter.date(from: stamp) else { continue }

            if Database.shared.screenshotExists(path: url.path) { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? Format.fileSize(url)
            var width = 0
            var height = 0
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
                width = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0
                height = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            }
            let id = Database.shared.insertScreenshot(
                path: url.path, capturedAt: date, displayID: 0, width: width, height: height,
                fileSize: size, phash: nil, appBundleID: nil, appName: nil, source: "legacy",
                ocrStatus: 2, ocrText: nil
            )
            if id != nil { inserted += 1 }
            scanned += 1
            if scanned % 25 == 0 { progress?(inserted) }
        }
        return inserted
    }
}

enum StoreError: LocalizedError {
    case encodeFailed

    var errorDescription: String? {
        switch self {
        case .encodeFailed: return "图片编码失败"
        }
    }
}

// MARK: - Thumbnails

final class ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "app.screenjournal.thumbs", qos: .utility, attributes: .concurrent)

    private init() {
        cache.countLimit = 600
    }

    func thumbnail(path: String, maxPixel: CGFloat = 480) async -> NSImage? {
        let key = "\(path)#\(Int(maxPixel))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        return await withCheckedContinuation { (continuation: CheckedContinuation<NSImage?, Never>) in
            queue.async {
                let image = Self.loadThumbnail(path: path, maxPixel: maxPixel)
                if let image {
                    self.cache.setObject(image, forKey: key)
                }
                continuation.resume(returning: image)
            }
        }
    }

    static func loadThumbnail(path: String, maxPixel: CGFloat) -> NSImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func loadFullImage(path: String) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
