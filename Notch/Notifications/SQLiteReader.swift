import Foundation
import SQLite3

/// Petites lectures dans la base d'une autre app (WhatsApp…), jamais modifiée.
enum SQLiteReader {
    /// Lignes du résultat, en texte (`nil` pour NULL). Vide si la base ou la requête échoue.
    static func rows(in url: URL, _ sql: String, _ arguments: [any Sendable] = []) -> [[String?]] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 100)
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in arguments.enumerated() {
            if let text = value as? String {
                sqlite3_bind_text(statement, Int32(index + 1), text, -1, transient)
            } else if let number = value as? Double {
                sqlite3_bind_double(statement, Int32(index + 1), number)
            }
        }
        var rows: [[String?]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(
                (0..<sqlite3_column_count(statement)).map { column in
                    sqlite3_column_text(statement, column).map { String(cString: $0) }
                })
        }
        return rows
    }
}
