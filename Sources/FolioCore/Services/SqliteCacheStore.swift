import Foundation
import SQLite3

/// WAL-mode SQLite store for local visual analysis caches (never synced to Google Drive).
public final class SqliteCacheStore: @unchecked Sendable {
    public let dbPath: String
    private let lock = NSLock()
    private var initialized = false

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    public init(dbPath: String) {
        self.dbPath = dbPath
    }

    public func initialize() throws {
        lock.lock()
        defer { lock.unlock() }
        if initialized { return }

        let dir = (dbPath as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let db { sqlite3_close(db) }
            throw NSError(domain: "SqliteCacheStore", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        defer { sqlite3_close(db) }

        let schemaSQL = """
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        CREATE TABLE IF NOT EXISTS visual_analysis (
            artwork_id TEXT PRIMARY KEY,
            labels_json TEXT NOT NULL,
            color_tags_json TEXT NOT NULL,
            avg_brightness REAL NOT NULL,
            avg_saturation REAL NOT NULL,
            feature_print BLOB,
            analyzed_at TEXT NOT NULL
        );
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, schemaSQL, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "schema error"
            sqlite3_free(errMsg)
            throw NSError(domain: "SqliteCacheStore", code: 2, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        initialized = true
    }

    public func loadAllVisualAnalyses() throws -> [String: VisualAnalysis] {
        try initialize()
        lock.lock()
        defer { lock.unlock() }

        let db = try openConnection()
        defer { sqlite3_close(db) }

        let sql = """
        SELECT artwork_id, labels_json, color_tags_json, avg_brightness, avg_saturation, feature_print, analyzed_at
        FROM visual_analysis;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw sqliteError(db)
        }
        defer { sqlite3_finalize(stmt) }

        var result: [String: VisualAnalysis] = [:]
        let decoder = JSONDecoder()

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idPtr = sqlite3_column_text(stmt, 0) else { continue }
            let idStr = String(cString: idPtr).uppercased()

            let labelsStr = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "[]"
            let colorsStr = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? "[]"
            let labels = (try? decoder.decode([String].self, from: Data(labelsStr.utf8))) ?? []
            let colorTags = (try? decoder.decode([String].self, from: Data(colorsStr.utf8))) ?? []
            let brightness = sqlite3_column_double(stmt, 3)
            let saturation = sqlite3_column_double(stmt, 4)

            var featureData: Data?
            if sqlite3_column_type(stmt, 5) != SQLITE_NULL {
                let bytesCount = Int(sqlite3_column_bytes(stmt, 5))
                if bytesCount > 0, let blobPtr = sqlite3_column_blob(stmt, 5) {
                    featureData = Data(bytes: blobPtr, count: bytesCount)
                }
            }

            let dateStr = sqlite3_column_text(stmt, 6).map { String(cString: $0) } ?? ""
            let analyzedAt = FolioDateCodec.date(from: dateStr) ?? Date()

            result[idStr] = VisualAnalysis(
                labels: labels,
                colorTags: colorTags,
                averageBrightness: brightness,
                averageSaturation: saturation,
                featurePrintData: featureData,
                analyzedAt: analyzedAt
            )
        }

        return result
    }

    public func upsertVisualAnalysis(artworkID: UUID, analysis: VisualAnalysis) throws {
        try initialize()
        lock.lock()
        defer { lock.unlock() }

        let db = try openConnection()
        defer { sqlite3_close(db) }

        try upsert(db: db, artworkID: artworkID.uuidString.uppercased(), analysis: analysis)
    }

    public func removeVisualAnalysis(artworkID: UUID) throws {
        try initialize()
        lock.lock()
        defer { lock.unlock() }

        let db = try openConnection()
        defer { sqlite3_close(db) }

        let sql = "DELETE FROM visual_analysis WHERE artwork_id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw sqliteError(db)
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, artworkID.uuidString.uppercased(), -1, Self.sqliteTransient)
        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw sqliteError(db)
        }
    }

    public func syncVisualAnalyses(for artworks: [Artwork]) throws {
        try initialize()
        lock.lock()
        defer { lock.unlock() }

        let db = try openConnection()
        defer { sqlite3_close(db) }

        try exec(db: db, sql: "BEGIN IMMEDIATE TRANSACTION;")
        do {
            var validIDs: Set<String> = []
            for artwork in artworks {
                let idStr = artwork.id.uuidString.uppercased()
                validIDs.insert(idStr)
                if let analysis = artwork.visualAnalysis {
                    try upsert(db: db, artworkID: idStr, analysis: analysis)
                }
            }

            var existingIDs: [String] = []
            var selStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT artwork_id FROM visual_analysis;", -1, &selStmt, nil) == SQLITE_OK,
               let selStmt {
                defer { sqlite3_finalize(selStmt) }
                while sqlite3_step(selStmt) == SQLITE_ROW {
                    if let ptr = sqlite3_column_text(selStmt, 0) {
                        existingIDs.append(String(cString: ptr))
                    }
                }
            }

            for existing in existingIDs where !validIDs.contains(existing) {
                var delStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM visual_analysis WHERE artwork_id = ?;", -1, &delStmt, nil) == SQLITE_OK,
                   let delStmt {
                    defer { sqlite3_finalize(delStmt) }
                    sqlite3_bind_text(delStmt, 1, existing, -1, Self.sqliteTransient)
                    _ = sqlite3_step(delStmt)
                }
            }

            try exec(db: db, sql: "COMMIT;")
        } catch {
            try? exec(db: db, sql: "ROLLBACK;")
            throw error
        }
    }

    private func openConnection() throws -> OpaquePointer {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let db else {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let db { sqlite3_close(db) }
            throw NSError(domain: "SqliteCacheStore", code: 3, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        sqlite3_busy_timeout(db, 3000)
        return db
    }

    private func exec(db: OpaquePointer, sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "exec error"
            sqlite3_free(errMsg)
            throw NSError(domain: "SqliteCacheStore", code: 4, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    private func upsert(db: OpaquePointer, artworkID: String, analysis: VisualAnalysis) throws {
        let sql = """
        INSERT INTO visual_analysis (
            artwork_id, labels_json, color_tags_json, avg_brightness, avg_saturation, feature_print, analyzed_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(artwork_id) DO UPDATE SET
            labels_json = excluded.labels_json,
            color_tags_json = excluded.color_tags_json,
            avg_brightness = excluded.avg_brightness,
            avg_saturation = excluded.avg_saturation,
            feature_print = excluded.feature_print,
            analyzed_at = excluded.analyzed_at;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw sqliteError(db)
        }
        defer { sqlite3_finalize(stmt) }

        let encoder = JSONEncoder()
        let labelsJSON = String(data: (try? encoder.encode(analysis.labels)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        let colorsJSON = String(data: (try? encoder.encode(analysis.colorTags)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]"
        let dateStr = FolioDateCodec.string(from: analysis.analyzedAt)

        sqlite3_bind_text(stmt, 1, artworkID, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 2, labelsJSON, -1, Self.sqliteTransient)
        sqlite3_bind_text(stmt, 3, colorsJSON, -1, Self.sqliteTransient)
        sqlite3_bind_double(stmt, 4, analysis.averageBrightness)
        sqlite3_bind_double(stmt, 5, analysis.averageSaturation)

        if let data = analysis.featurePrintData, !data.isEmpty {
            data.withUnsafeBytes { rawBuf in
                _ = sqlite3_bind_blob(stmt, 6, rawBuf.baseAddress, Int32(data.count), Self.sqliteTransient)
            }
        } else {
            sqlite3_bind_null(stmt, 6)
        }

        sqlite3_bind_text(stmt, 7, dateStr, -1, Self.sqliteTransient)

        guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw sqliteError(db)
        }
    }

    private func sqliteError(_ db: OpaquePointer) -> NSError {
        let msg = String(cString: sqlite3_errmsg(db))
        return NSError(domain: "SqliteCacheStore", code: Int(sqlite3_errcode(db)), userInfo: [NSLocalizedDescriptionKey: msg])
    }
}
