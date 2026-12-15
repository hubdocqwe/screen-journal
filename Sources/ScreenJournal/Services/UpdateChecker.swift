import Foundation
import SwiftUI
import CryptoKit
import AppKit

struct UpdateInfo: Equatable {
    let version: String
    let tag: String
    let notes: String
    let zipURL: URL
    let shaURL: URL
    let pageURL: URL?
    let alternateZipURL: URL?
    let alternateShaURL: URL?
}

enum UpdateError: LocalizedError {
    case network(String)
    case missingAsset
    case verify(String)
    case process(String)

    var errorDescription: String? {
        switch self {
        case .network(let message): return message
        case .missingAsset: return "更新源缺少 zip 或 sha256 校验文件"
        case .verify(let message): return message
        case .process(let message): return message
        }
    }
}

// MARK: - Update feeds

private struct Appcast: Decodable {
    let version: String
    let tag: String?
    let notes: String?
    let zip: String
    let sha256: String?
}

/// Primary feed: static appcast.json + zip hosted on GitHub Pages (Fastly CDN)
/// with raw.githubusercontent.com as mirror. Both are reachable in networks
/// where GitHub's release-asset CDN is blocked or throttled.
private enum PagesFeed {
    static func fetchLatest(repo: String) async throws -> UpdateInfo? {
        let parts = repo.split(separator: "/").map(String.init)
        let owner = parts.first ?? repo
        let name = parts.last ?? repo
        let pagesBase = "https://\(owner).github.io/\(name)"
        let rawBase = "https://raw.githubusercontent.com/\(repo)/main/docs"
        // Read the manifest from raw.githubusercontent.com first: GitHub Pages
        // caches appcast.json for several minutes, while raw is always fresh.
        // Download the zip from Pages first (more reliable for large files),
        // with raw as mirror.
        let manifestBases = [rawBase, pagesBase]

        var best: UpdateInfo?
        var lastError: Error?
        for base in manifestBases {
            guard let manifestURL = URL(string: base + "/appcast.json") else { continue }
            do {
                let data = try await fetchData(url: manifestURL, timeout: 20)
                guard let appcast = try? JSONDecoder().decode(Appcast.self, from: data),
                      !appcast.version.isEmpty, !appcast.zip.isEmpty else {
                    continue
                }
                let version = appcast.version.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                let tag = appcast.tag ?? "v\(version)"
                guard let zipURL = URL(string: pagesBase + "/downloads/" + appcast.zip),
                      let shaURL = URL(string: pagesBase + "/downloads/" + appcast.zip + ".sha256") else {
                    continue
                }
                let altZipURL = URL(string: rawBase + "/downloads/" + appcast.zip)
                let altShaURL = URL(string: rawBase + "/downloads/" + appcast.zip + ".sha256")
                let info = UpdateInfo(
                    version: version,
                    tag: tag,
                    notes: appcast.notes ?? "",
                    zipURL: zipURL,
                    shaURL: shaURL,
                    pageURL: URL(string: "https://github.com/\(repo)/releases/tag/\(tag)"),
                    alternateZipURL: altZipURL,
                    alternateShaURL: altShaURL
                )
                // The two mirrors can have different CDN cache ages; always take the newest.
                if let current = best {
                    if VersionUtil.isNewer(info.version, than: current.version) { best = info }
                } else {
                    best = info
                }
            } catch {
                lastError = error
            }
        }
        if let best { return best }
        if let lastError { throw lastError }
        return nil
    }

    static func fetchData(url: URL, timeout: TimeInterval) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue("ScreenJournal/\(AppConfig.appVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.network("没有收到服务器响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UpdateError.network("服务器返回 \(http.statusCode)")
        }
        return data
    }

    static func fetchFirst(urls: [URL], timeout: TimeInterval) async throws -> Data {
        var lastError: Error = UpdateError.network("下载失败")
        for url in urls {
            do {
                return try await fetchData(url: url, timeout: timeout)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }
}

/// Fallback feed: the repository's public releases Atom feed. Needs no token
/// and does not consume the GitHub REST API rate limit.
private enum GitHubFeed {
    static func fetchLatest(repo: String) async throws -> UpdateInfo? {
        guard let url = URL(string: "https://github.com/\(repo)/releases.atom") else {
            throw UpdateError.network("更新地址无效")
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("ScreenJournal/\(AppConfig.appVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/atom+xml", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.network("没有收到服务器响应")
        }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else {
            throw UpdateError.network("GitHub 返回 \(http.statusCode)")
        }
        guard let xml = String(data: data, encoding: .utf8) else { return nil }
        guard let entryStart = xml.range(of: "<entry>"),
              let entryEnd = xml.range(of: "</entry>", range: entryStart.upperBound..<xml.endIndex) else {
            return nil
        }
        let entry = String(xml[entryStart.lowerBound..<entryEnd.upperBound])

        guard let tag = firstMatch("<link[^>]*releases/tag/([^\"]+)", in: entry) else { return nil }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        guard !version.isEmpty else { return nil }

        let zipName = "ScreenJournal-v\(version).zip"
        let escapedTag = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? tag
        guard let zipURL = URL(string: "https://github.com/\(repo)/releases/download/\(escapedTag)/\(zipName)"),
              let shaURL = URL(string: "https://github.com/\(repo)/releases/download/\(escapedTag)/\(zipName).sha256") else {
            throw UpdateError.missingAsset
        }
        let notes = cleanNotes(firstMatch("<content[^>]*>(.*?)</content>", in: entry) ?? "")
        let pageURL = URL(string: "https://github.com/\(repo)/releases/tag/\(escapedTag)")
        return UpdateInfo(
            version: version, tag: tag, notes: notes,
            zipURL: zipURL, shaURL: shaURL, pageURL: pageURL,
            alternateZipURL: nil, alternateShaURL: nil
        )
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private static func cleanNotes(_ html: String) -> String {
        var text = html
        text = text.replacingOccurrences(of: "&lt;", with: "<")
        text = text.replacingOccurrences(of: "&gt;", with: ">")
        text = text.replacingOccurrences(of: "&quot;", with: "\"")
        text = text.replacingOccurrences(of: "&#39;", with: "'")
        text = text.replacingOccurrences(of: "&amp;", with: "&")
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private enum UpdateFeed {
    static func fetchLatest(repo: String) async throws -> UpdateInfo? {
        if let info = try? await PagesFeed.fetchLatest(repo: repo) {
            return info
        }
        return try await GitHubFeed.fetchLatest(repo: repo)
    }
}

// MARK: - Update checker

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    @Published var isChecking = false
    @Published var isDownloading = false
    @Published var isInstalling = false
    @Published var downloadProgress: Double = 0
    @Published var available: UpdateInfo?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let settings = AppSettings.shared

    func checkForUpdates(userInitiated: Bool) async {
        guard !isChecking else { return }
        isChecking = true
        if userInitiated {
            errorMessage = nil
            statusMessage = "正在检查更新…"
        }
        defer { isChecking = false }

        do {
            let info = try await UpdateFeed.fetchLatest(repo: AppConfig.updateRepo)
            settings.lastUpdateCheck = Date().timeIntervalSince1970
            if let info, VersionUtil.isNewer(info.version, than: AppConfig.appVersion) {
                available = info
                statusMessage = "发现新版本 v\(info.version)"
            } else {
                available = nil
                if userInitiated {
                    statusMessage = "当前已是最新版本（v\(AppConfig.appVersion)）"
                }
            }
        } catch {
            if userInitiated {
                errorMessage = "检查更新失败：\(error.localizedDescription)"
                statusMessage = nil
            }
        }
    }

    func downloadAndInstall() async {
        guard let info = available, !isDownloading, !isInstalling else { return }
        isDownloading = true
        errorMessage = nil
        statusMessage = "正在下载 v\(info.version)…"
        downloadProgress = 0
        defer { isDownloading = false }

        do {
            let shaURLs = [info.shaURL, info.alternateShaURL].compactMap { $0 }
            let shaData = try await PagesFeed.fetchFirst(urls: shaURLs, timeout: 60)
            guard let expected = String(data: shaData, encoding: .utf8)?
                .split(whereSeparator: { $0.isWhitespace })
                .first.map(String.init)?.lowercased(),
                expected.count == 64 else {
                throw UpdateError.verify("校验文件格式错误")
            }

            let zipURLs = [info.zipURL, info.alternateZipURL].compactMap { $0 }
            // Some networks throttle github.io to ~20 KB/s; the package is ~1.6 MB.
            let zipData = try await PagesFeed.fetchFirst(urls: zipURLs, timeout: 300)
            let actual = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
            guard actual == expected else {
                throw UpdateError.verify("下载的更新包 SHA256 校验失败")
            }
            downloadProgress = 1

            statusMessage = "正在安装 v\(info.version)…"
            let fm = FileManager.default
            let tmpRoot = fm.temporaryDirectory.appendingPathComponent("sj-update-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
            let zipURL = tmpRoot.appendingPathComponent("update.zip")
            try zipData.write(to: zipURL)
            let extractDir = tmpRoot.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try Self.run("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDir.path])

            let items = try fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)
            guard let newApp = items.first(where: { $0.pathExtension == "app" }) else {
                throw UpdateError.verify("更新包中没有应用程序")
            }

            isInstalling = true
            statusMessage = "即将重启以完成更新…"
            try Self.replaceAndRelaunch(currentApp: Bundle.main.bundleURL, newApp: newApp, tempRoot: tmpRoot)
            let delay = 0.6
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                NSApp.terminate(nil)
            }
        } catch {
            errorMessage = "更新失败：\(error.localizedDescription)"
            statusMessage = nil
            isInstalling = false
        }
    }

    private static func run(_ launchPath: String, _ args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let message = String(data: data, encoding: .utf8) ?? ""
            throw UpdateError.process("\(launchPath) 执行失败：\(message)")
        }
    }

    private static func replaceAndRelaunch(currentApp: URL, newApp: URL, tempRoot: URL) throws {
        let scriptURL = tempRoot.appendingPathComponent("install.sh")
        let script = """
        #!/bin/sh
        PID="$1"
        APP="$2"
        NEW="$3"
        TMP="$4"
        i=0
        while kill -0 "$PID" 2>/dev/null; do
          sleep 0.3
          i=$((i + 1))
          if [ "$i" -gt 100 ]; then exit 1; fi
        done
        rm -rf "$APP.old-update"
        if ! mv "$APP" "$APP.old-update" 2>/dev/null; then
          open "$APP"
          exit 1
        fi
        if mv "$NEW" "$APP"; then
          xattr -dr com.apple.quarantine "$APP" 2>/dev/null
          open "$APP"
          rm -rf "$APP.old-update"
          rm -rf "$TMP"
        else
          mv "$APP.old-update" "$APP" 2>/dev/null
          open "$APP"
          exit 1
        fi
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            scriptURL.path,
            String(ProcessInfo.processInfo.processIdentifier),
            currentApp.path,
            newApp.path,
            tempRoot.path
        ]
        try process.run()
    }
}
