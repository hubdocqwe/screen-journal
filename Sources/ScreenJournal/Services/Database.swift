import Foundation
import SQLite3

// MARK: - Models

struct ScreenshotRecord: Identifiable, Hashable {
    let id: Int64
    let path: String
    let capturedAt: Date
    let displayID: Int
    let width: Int
    let height: Int
    let fileSize: Int64
    let phash: UInt64?
    let appBundleID: String?
    let appName: String?
    let source: String
    let ocrStatus: Int
    let ocrText: String?

    var url: URL { URL(fileURLWithPath: path) }
    var isLegacy: Bool { source == "legacy" }
}

struct DayCount: Identifiable, Hashable {
    let day: String
    let count: Int
    var id: String { day }
}

struct AppUsageItem: Identifiable, Hashable {
    let bundleID: String
    let appName: String
    let seconds: Int
    var id: String { bundleID }
}

struct DailyReport: Identifiable, Hashable {
    let date: String
    let content: String
    let createdAt: Date
    let model: String?
    var id: String { date }
}

struct DayStats {
    let count: Int
    let totalBytes: Int64
    let firstAt: Date?
    let lastAt: Date?
}

// MARK: - Search text segmentation

enum SearchText {
    static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x20000...0x2A6DF, 0xF900...0xFAFF,
             0x3040...0x30FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    /// Spaces out CJK characters so FTS5's unicode61 tokenizer can match them,
    /// and strips punctuation while keeping alphanumerics.
    static func normalize(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if isCJK(scalar) {
                out.append(" ")
                out.append(scalar)
                out.append(" ")
            } else if scalar.value < 128, CharacterSet.alphanumerics.contains(scalar) {
                out.append(scalar)
            } else if scalar.value >= 128, CharacterSet.alphanumerics.contains(scalar) {
                out.append(scalar)
            } else {
                out.append(" ")
            }
        }
        return String(out).split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).joined(separator: " ")
    }

    static func ftsQuery(_ query: String) -> String? {
        let tokens = normalize(query).split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"" }.joined(separator: " AND ")
    }
}

// MARK: - Database

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class Database {
    static let shared = Database()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "app.screenjournal.db")

    private let selectColumns = "id, path, captured_at, display_id, width, height, file_size, phash, app_bundle_id, app_name, source, ocr_status, ocr_text"

    private init() {
        let path = AppConfig.databaseURL.path
        if sqlite3_open_v2(path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            NSLog("ScreenJournal: failed to open database at %@", path)
        }
        queue.sync {
            self.migrate()
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    // MARK: Low-level helpers (call on `queue`)

    private func exec(_ sql: String) {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            if let err {
                NSLog("ScreenJournal SQL error: %@", String(cString: err))
                sqlite3_free(err)
            }
        }
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) != SQLITE_OK {
            NSLog("ScreenJournal prepare error: %@", String(cString: sqlite3_errmsg(db)))
            return nil
        }
        return stmt
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String?) {
        if let value {
            sqlite3_bind_text(stmt, idx, value, -1, SQLITE_TRANSIENT)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func bindInt(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int) {
        sqlite3_bind_int64(stmt, idx, Int64(value))
    }

    private func bindInt64(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Int64) {
        sqlite3_bind_int64(stmt, idx, value)
    }

    private func bindDouble(_ stmt: OpaquePointer?, _ idx: Int32, _ value: Double) {
        sqlite3_bind_double(stmt, idx, value)
    }

    private func colText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL, let c = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: c)
    }

    private func readScreenshot(_ stmt: OpaquePointer?) -> ScreenshotRecord {
        let id = sqlite3_column_int64(stmt, 0)
        let path = colText(stmt, 1) ?? ""
        let capturedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
        let displayID = Int(sqlite3_column_int64(stmt, 3))
        let width = Int(sqlite3_column_int64(stmt, 4))
        let height = Int(sqlite3_column_int64(stmt, 5))
        let fileSize = sqlite3_column_int64(stmt, 6)
        let phash: UInt64? = sqlite3_column_type(stmt, 7) == SQLITE_NULL
            ? nil
            : UInt64(bitPattern: sqlite3_column_int64(stmt, 7))
        let appBundleID = colText(stmt, 8)
        let appName = colText(stmt, 9)
        let source = colText(stmt, 10) ?? "self"
        let ocrStatus = Int(sqlite3_column_int64(stmt, 11))
        let ocrText = colText(stmt, 12)
        return ScreenshotRecord(
            id: id, path: path, capturedAt: capturedAt, displayID: displayID,
            width: width, height: height, fileSize: fileSize, phash: phash,
            appBundleID: appBundleID, appName: appName, source: source,
            ocrStatus: ocrStatus, ocrText: ocrText
        )
    }

    private func migrate() {
        exec("PRAGMA journal_mode=WAL;")
        exec("PRAGMA synchronous=NORMAL;")
        exec("PRAGMA busy_timeout=3000;")
        exec("""
        CREATE TABLE IF NOT EXISTS screenshots (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT NOT NULL,
            captured_at REAL NOT NULL,
            display_id INTEGER NOT NULL DEFAULT 0,
            width INTEGER NOT NULL DEFAULT 0,
            height INTEGER NOT NULL DEFAULT 0,
            file_size INTEGER NOT NULL DEFAULT 0,
            phash INTEGER,
            app_bundle_id TEXT,
            app_name TEXT,
            source TEXT NOT NULL DEFAULT 'self',
            ocr_status INTEGER NOT NULL DEFAULT 0,
            ocr_text TEXT
        );
        CREATE UNIQUE INDEX IF NOT EXISTS idx_screenshots_path ON screenshots(path);
        CREATE INDEX IF NOT EXISTS idx_screenshots_captured_at ON screenshots(captured_at);
        CREATE INDEX IF NOT EXISTS idx_screenshots_source ON screenshots(source);
        CREATE TABLE IF NOT EXISTS app_usage (
            day TEXT NOT NULL,
            bundle_id TEXT NOT NULL,
            app_name TEXT NOT NULL,
            seconds INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (day, bundle_id)
        );
        CREATE TABLE IF NOT EXISTS reports (
            date TEXT PRIMARY KEY,
            content TEXT NOT NULL,
            created_at REAL NOT NULL,
            model TEXT
        );
        CREATE VIRTUAL TABLE IF NOT EXISTS ocr_fts USING fts5(text, tokenize='unicode61');
        """)
    }

    private func insertFTS(id: Int64, text: String?) {
        guard let stmt = prepare("DELETE FROM ocr_fts WHERE rowid = ?") else { return }
        bindInt64(stmt, 1, id)
        sqlite3_step(stmt)
        sqlite3_finalize(stmt)

        guard let text, !text.isEmpty else { return }
        let normalized = SearchText.normalize(text)
        guard !normalized.isEmpty else { return }
        guard let ins = prepare("INSERT INTO ocr_fts(rowid, text) VALUES (?, ?)") else { return }
        bindInt64(ins, 1, id)
        bindText(ins, 2, normalized)
        sqlite3_step(ins)
        sqlite3_finalize(ins)
    }

    // MARK: Screenshots

    @discardableResult
    func insertScreenshot(
        path: String, capturedAt: Date, displayID: Int, width: Int, height: Int,
        fileSize: Int64, phash: UInt64?, appBundleID: String?, appName: String?,
        source: String, ocrStatus: Int = 0, ocrText: String? = nil
    ) -> Int64? {
        queue.sync {
            let sql = """
            INSERT OR IGNORE INTO screenshots
            (path, captured_at, display_id, width, height, file_size, phash, app_bundle_id, app_name, source, ocr_status, ocr_text)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """
            guard let stmt = prepare(sql) else { return nil }
            bindText(stmt, 1, path)
            bindDouble(stmt, 2, capturedAt.timeIntervalSince1970)
            bindInt(stmt, 3, displayID)
            bindInt(stmt, 4, width)
            bindInt(stmt, 5, height)
            bindInt64(stmt, 6, fileSize)
            if let phash {
                sqlite3_bind_int64(stmt, 7, Int64(bitPattern: phash))
            } else {
                sqlite3_bind_null(stmt, 7)
            }
            bindText(stmt, 8, appBundleID)
            bindText(stmt, 9, appName)
            bindText(stmt, 10, source)
            bindInt(stmt, 11, ocrStatus)
            bindText(stmt, 12, ocrText)
            let rc = sqlite3_step(stmt)
            sqlite3_finalize(stmt)
            guard rc == SQLITE_DONE else { return nil }
            let changes = sqlite3_changes(db)
            guard changes > 0 else { return nil }
            let id = sqlite3_last_insert_rowid(db)
            if let ocrText, !ocrText.isEmpty {
                insertFTS(id: id, text: ocrText)
            }
            return id
        }
    }

    func screenshotExists(path: String) -> Bool {
        queue.sync {
            guard let stmt = prepare("SELECT 1 FROM screenshots WHERE path = ? LIMIT 1") else { return false }
            bindText(stmt, 1, path)
            let exists = sqlite3_step(stmt) == SQLITE_ROW
            sqlite3_finalize(stmt)
            return exists
        }
    }

    func screenshots(from: Date, to: Date) -> [ScreenshotRecord] {
        queue.sync {
            let sql = "SELECT \(selectColumns) FROM screenshots WHERE captured_at >= ? AND captured_at < ? ORDER BY captured_at ASC, id ASC"
            guard let stmt = prepare(sql) else { return [] }
            bindDouble(stmt, 1, from.timeIntervalSince1970)
            bindDouble(stmt, 2, to.timeIntervalSince1970)
            var result: [ScreenshotRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(readScreenshot(stmt))
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    func screenshots(onDay day: String) -> [ScreenshotRecord] {
        guard let range = DateKey.dayRange(day) else { return [] }
        return screenshots(from: range.start, to: range.end)
    }

    func dayCounts() -> [DayCount] {
        queue.sync {
            let sql = "SELECT date(captured_at, 'unixepoch', 'localtime') AS d, COUNT(*) FROM screenshots GROUP BY d ORDER BY d DESC"
            guard let stmt = prepare(sql) else { return [] }
            var result: [DayCount] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let day = colText(stmt, 0) {
                    result.append(DayCount(day: day, count: Int(sqlite3_column_int64(stmt, 1))))
                }
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    func count(onDay day: String) -> Int {
        guard let range = DateKey.dayRange(day) else { return 0 }
        return queue.sync {
            guard let stmt = prepare("SELECT COUNT(*) FROM screenshots WHERE captured_at >= ? AND captured_at < ?") else { return 0 }
            bindDouble(stmt, 1, range.start.timeIntervalSince1970)
            bindDouble(stmt, 2, range.end.timeIntervalSince1970)
            var count = 0
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            sqlite3_finalize(stmt)
            return count
        }
    }

    func stats(onDay day: String) -> DayStats {
        guard let range = DateKey.dayRange(day) else {
            return DayStats(count: 0, totalBytes: 0, firstAt: nil, lastAt: nil)
        }
        return queue.sync {
            let sql = "SELECT COUNT(*), COALESCE(SUM(file_size), 0), MIN(captured_at), MAX(captured_at) FROM screenshots WHERE captured_at >= ? AND captured_at < ?"
            guard let stmt = prepare(sql) else { return DayStats(count: 0, totalBytes: 0, firstAt: nil, lastAt: nil) }
            bindDouble(stmt, 1, range.start.timeIntervalSince1970)
            bindDouble(stmt, 2, range.end.timeIntervalSince1970)
            var stats = DayStats(count: 0, totalBytes: 0, firstAt: nil, lastAt: nil)
            if sqlite3_step(stmt) == SQLITE_ROW {
                let count = Int(sqlite3_column_int64(stmt, 0))
                let total = sqlite3_column_int64(stmt, 1)
                var first: Date?
                var last: Date?
                if sqlite3_column_type(stmt, 2) != SQLITE_NULL {
                    first = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                }
                if sqlite3_column_type(stmt, 3) != SQLITE_NULL {
                    last = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
                }
                stats = DayStats(count: count, totalBytes: total, firstAt: first, lastAt: last)
            }
            sqlite3_finalize(stmt)
            return stats
        }
    }

    func deleteScreenshot(id: Int64) -> ScreenshotRecord? {
        queue.sync {
            guard let stmt = prepare("SELECT \(selectColumns) FROM screenshots WHERE id = ?") else { return nil }
            bindInt64(stmt, 1, id)
            var record: ScreenshotRecord?
            if sqlite3_step(stmt) == SQLITE_ROW {
                record = readScreenshot(stmt)
            }
            sqlite3_finalize(stmt)
            guard record != nil else { return nil }

            guard let del = prepare("DELETE FROM screenshots WHERE id = ?") else { return nil }
            bindInt64(del, 1, id)
            sqlite3_step(del)
            sqlite3_finalize(del)
            insertFTS(id: id, text: nil)
            return record
        }
    }

    // MARK: OCR

    func pendingOCRScreenshots(limit: Int) -> [ScreenshotRecord] {
        queue.sync {
            let sql = "SELECT \(selectColumns) FROM screenshots WHERE ocr_status = 0 AND ocr_text IS NULL ORDER BY id ASC LIMIT ?"
            guard let stmt = prepare(sql) else { return [] }
            bindInt(stmt, 1, limit)
            var result: [ScreenshotRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(readScreenshot(stmt))
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    func pendingOCRCount() -> Int {
        queue.sync {
            guard let stmt = prepare("SELECT COUNT(*) FROM screenshots WHERE ocr_status = 0 AND ocr_text IS NULL") else { return 0 }
            var count = 0
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            sqlite3_finalize(stmt)
            return count
        }
    }

    func setOCR(id: Int64, text: String?, status: Int) {
        queue.sync {
            guard let stmt = prepare("UPDATE screenshots SET ocr_text = ?, ocr_status = ? WHERE id = ?") else { return }
            bindText(stmt, 1, text)
            bindInt(stmt, 2, status)
            bindInt64(stmt, 3, id)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
            insertFTS(id: id, text: text)
        }
    }

    func resetLegacyOCR() -> Int {
        queue.sync {
            guard let stmt = prepare("UPDATE screenshots SET ocr_status = 0, ocr_text = NULL WHERE source = 'legacy'") else { return 0 }
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
            return Int(sqlite3_changes(db))
        }
    }

    func searchScreenshots(query: String, limit: Int = 300) -> [ScreenshotRecord] {
        guard let fts = SearchText.ftsQuery(query) else { return [] }
        return queue.sync {
            let sql = "SELECT s.id, s.path, s.captured_at, s.display_id, s.width, s.height, s.file_size, s.phash, s.app_bundle_id, s.app_name, s.source, s.ocr_status, s.ocr_text FROM ocr_fts JOIN screenshots s ON s.id = ocr_fts.rowid WHERE ocr_fts MATCH ? ORDER BY s.captured_at DESC LIMIT ?"
            guard let stmt = prepare(sql) else { return [] }
            bindText(stmt, 1, fts)
            bindInt(stmt, 2, limit)
            var result: [ScreenshotRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(readScreenshot(stmt))
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    // MARK: App usage

    func addAppUsage(day: String, bundleID: String, appName: String, seconds: Int) {
        guard seconds > 0 else { return }
        queue.sync {
            let sql = """
            INSERT INTO app_usage (day, bundle_id, app_name, seconds) VALUES (?, ?, ?, ?)
            ON CONFLICT(day, bundle_id) DO UPDATE SET seconds = seconds + excluded.seconds, app_name = excluded.app_name
            """
            guard let stmt = prepare(sql) else { return }
            bindText(stmt, 1, day)
            bindText(stmt, 2, bundleID)
            bindText(stmt, 3, appName)
            bindInt(stmt, 4, seconds)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    func appUsage(day: String) -> [AppUsageItem] {
        queue.sync {
            let sql = "SELECT bundle_id, app_name, seconds FROM app_usage WHERE day = ? AND seconds > 0 ORDER BY seconds DESC"
            guard let stmt = prepare(sql) else { return [] }
            bindText(stmt, 1, day)
            var result: [AppUsageItem] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let bid = colText(stmt, 0) ?? ""
                let name = colText(stmt, 1) ?? bid
                let secs = Int(sqlite3_column_int64(stmt, 2))
                result.append(AppUsageItem(bundleID: bid, appName: name, seconds: secs))
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    func usageTotalsByDay() -> [String: Int] {
        queue.sync {
            guard let stmt = prepare("SELECT day, SUM(seconds) FROM app_usage GROUP BY day") else { return [:] }
            var result: [String: Int] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let day = colText(stmt, 0) {
                    result[day] = Int(sqlite3_column_int64(stmt, 1))
                }
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    // MARK: Reports

    func saveReport(date: String, content: String, model: String?) {
        queue.sync {
            let sql = """
            INSERT INTO reports (date, content, created_at, model) VALUES (?, ?, ?, ?)
            ON CONFLICT(date) DO UPDATE SET content = excluded.content, created_at = excluded.created_at, model = excluded.model
            """
            guard let stmt = prepare(sql) else { return }
            bindText(stmt, 1, date)
            bindText(stmt, 2, content)
            bindDouble(stmt, 3, Date().timeIntervalSince1970)
            bindText(stmt, 4, model)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    func report(forDay day: String) -> DailyReport? {
        queue.sync {
            let sql = "SELECT date, content, created_at, model FROM reports WHERE date = ?"
            guard let stmt = prepare(sql) else { return nil }
            bindText(stmt, 1, day)
            var report: DailyReport?
            if sqlite3_step(stmt) == SQLITE_ROW {
                let date = colText(stmt, 0) ?? day
                let content = colText(stmt, 1) ?? ""
                let created = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                report = DailyReport(date: date, content: content, createdAt: created, model: colText(stmt, 3))
            }
            sqlite3_finalize(stmt)
            return report
        }
    }

    func allReports() -> [DailyReport] {
        queue.sync {
            let sql = "SELECT date, content, created_at, model FROM reports ORDER BY date DESC"
            guard let stmt = prepare(sql) else { return [] }
            var result: [DailyReport] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let date = colText(stmt, 0) ?? ""
                let content = colText(stmt, 1) ?? ""
                let created = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                result.append(DailyReport(date: date, content: content, createdAt: created, model: colText(stmt, 3)))
            }
            sqlite3_finalize(stmt)
            return result
        }
    }

    // MARK: Storage stats & cleanup support

    func totalBytes(source: String) -> Int64 {
        queue.sync {
            guard let stmt = prepare("SELECT COALESCE(SUM(file_size), 0) FROM screenshots WHERE source = ?") else { return 0 }
            bindText(stmt, 1, source)
            var total: Int64 = 0
            if sqlite3_step(stmt) == SQLITE_ROW {
                total = sqlite3_column_int64(stmt, 0)
            }
            sqlite3_finalize(stmt)
            return total
        }
    }

    func countBySource(_ source: String) -> Int {
        queue.sync {
            guard let stmt = prepare("SELECT COUNT(*) FROM screenshots WHERE source = ?") else { return 0 }
            bindText(stmt, 1, source)
            var count = 0
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
            sqlite3_finalize(stmt)
            return count
        }
    }

    func selfScreenshotsOldestFirst() -> [ScreenshotRecord] {
        queue.sync {
            let sql = "SELECT \(selectColumns) FROM screenshots WHERE source = 'self' ORDER BY captured_at ASC, id ASC"
            guard let stmt = prepare(sql) else { return [] }
            var result: [ScreenshotRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                result.append(readScreenshot(stmt))
            }
            sqlite3_finalize(stmt)
            return result
        }
    }
}
