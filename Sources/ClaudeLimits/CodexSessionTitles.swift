import Foundation
import SQLite3

/// VS Code Agent Host uses a separate UUID for the session that owns a Codex thread.
/// Each scanner owns its cache and calls this on its serial background queue.
final class CodexSessionTitles {
    private let code: URL
    private var links: [String: (revision: String, thread: String)] = [:]

    init(code: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Code")) {
        self.code = code
    }

    /// threadIDs contains Codex rollout UUID strings. Returns only matched, nonempty
    /// VS Code display names keyed by those same IDs, newest session first on duplicates.
    func lookup(_ threadIDs: Set<String>) -> [String: String] {
        resolve(threadIDs).compactMapValues(\.title)
    }

    struct Match {
        let sessionID: String
        let title: String?
    }

    /// Input is the set of Codex thread UUIDs. The result maps each matched thread
    /// to its VS Code session UUID even before a display title has been generated.
    func resolve(_ threadIDs: Set<String>) -> [String: Match] {
        guard !threadIDs.isEmpty else { return [:] }
        let catalog = code.appendingPathComponent("User/globalStorage/agent-host.db")
        var result: [String: Match] = [:]
        let sql = """
            SELECT substr(session_uri, 8), modified_time, CASE WHEN json_valid(payload) THEN json_extract(payload, '$.data.summary') END
            FROM sessions_v2 WHERE provider='codex' AND session_uri LIKE 'codex:/%'
              AND external=0 ORDER BY modified_time DESC
            """
        read(catalog, sql) { row in
            guard let session = text(row, 0), UUID(uuidString: session) != nil,
                  let revision = text(row, 1) else { return }
            let title = text(row, 2)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if links[session]?.revision != revision {
                links[session] = nil
                let db = code.appendingPathComponent("agentSessionData/\(session)/session.db")
                read(db, "SELECT value FROM session_metadata WHERE key='codex.threadId'") { link in
                    if let id = text(link, 0), UUID(uuidString: id) != nil {
                        links[session] = (revision, id)
                    }
                }
            }
            let id = links[session]?.thread ?? session
            if threadIDs.contains(id), result[id] == nil {
                result[id] = Match(sessionID: session, title: title.isEmpty ? nil : title)
            }
        }
        return result
    }

    private func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }

    /// Missing, busy or incompatible VS Code storage leaves the transcript fallback intact.
    private func read(_ url: URL, _ sql: String, visit: (OpaquePointer) -> Void) {
        // Closed WAL databases may lack both sidecars. Retry only that case,
        // never bypass a live write-ahead log when resolving a thread.
        let status = query(url.path, sql, visit: visit)
        if status == SQLITE_CANTOPEN && !FileManager.default.fileExists(atPath: url.path + "-wal") {
            _ = query(url.absoluteString + "?immutable=1", sql, visit: visit)
        }
    }

    private func query(_ path: String, _ sql: String, visit: (OpaquePointer) -> Void) -> Int32 {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let opened = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard opened == SQLITE_OK else { return opened }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let prepared = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else { return prepared }
        while sqlite3_step(statement) == SQLITE_ROW { visit(statement) }
        return sqlite3_errcode(db)
    }
}
