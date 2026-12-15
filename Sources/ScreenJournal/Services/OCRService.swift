import Foundation
import Vision
import ImageIO

final class OCRService {
    static let shared = OCRService()

    private let queue = DispatchQueue(label: "app.screenjournal.ocr", qos: .utility)
    private var isRunning = false

    private init() {}

    func enqueue() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.isRunning { return }
            self.isRunning = true
            self.processPending()
            self.isRunning = false
        }
    }

    private var ocrEnabled: Bool {
        (UserDefaults.standard.object(forKey: "ocrEnabled") as? Bool) ?? true
    }

    private func processPending() {
        while ocrEnabled {
            let batch = Database.shared.pendingOCRScreenshots(limit: 1)
            guard let record = batch.first else { break }

            let result = Self.recognize(path: record.path)
            Database.shared.setOCR(id: record.id, text: result.text, status: result.status)
            NotificationCenter.default.post(name: .ocrProgress, object: nil)
            Thread.sleep(forTimeInterval: 0.15)
        }
    }

    /// Returns recognized text (nil if empty) and status (1 = done, 2 = failed).
    static func recognize(path: String) -> (text: String?, status: Int) {
        guard FileManager.default.fileExists(atPath: path),
              let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else {
            return (nil, 2)
        }
        // Downscale before OCR: ~2200px is plenty for screen text and much faster on CPU.
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2200,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return (nil, 2)
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do {
            try handler.perform([request])
            let observations = request.results ?? []
            let text = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            return (text.isEmpty ? nil : text, 1)
        } catch {
            return (nil, 2)
        }
    }
}
