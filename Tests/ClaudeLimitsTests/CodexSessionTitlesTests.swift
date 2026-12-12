import XCTest
import SQLite3
@testable import ClaudeLimits

final class CodexSessionTitlesTests: XCTestCase {
    func testSessionAndThreadHaveDistinctIDs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let resolver = CodexSessionTitles(code: root)
        let session = UUID().uuidString, thread = UUID().uuidString
        XCTAssertTrue(resolver.lookup([thread]).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        let catalog = root.appendingPathComponent("User/globalStorage/agent-host.db")
        let detail = root.appendingPathComponent("agentSessionData/\(session)/session.db")
        func execute(_ path: URL, _ sql: String) throws {
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            var db: OpaquePointer?
            defer { sqlite3_close(db) }
            XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
            XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        }
        try execute(catalog, """
            CREATE TABLE sessions_v2(session_uri, provider, modified_time, payload, external);
            INSERT INTO sessions_v2 VALUES ('codex:/\(session)','codex',1,'{"data":{"summary":"Урок"}}',0);
            """)
        try execute(detail, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE session_metadata(key,value);
            INSERT INTO session_metadata VALUES ('codex.threadId','\(thread)');
            """)
        XCTAssertEqual(resolver.lookup([thread, session]), [thread: "Урок"])
        try execute(catalog, "UPDATE sessions_v2 SET payload=replace(payload,'Урок','Evals')")
        XCTAssertEqual(resolver.lookup([thread]), [thread: "Evals"])
        try execute(catalog, "UPDATE sessions_v2 SET payload=NULL")
        let match = try XCTUnwrap(resolver.resolve([thread])[thread])
        XCTAssertNil(match.title)
        XCTAssertEqual(Navigator.agentHostURL(sessionID: match.sessionID)?.absoluteString,
                       "vscode://agents/agent-host-session/agent-host-codex/\(session)")
        XCTAssertNil(Navigator.agentHostURL(sessionID: "../other"))
        try execute(catalog, #"UPDATE sessions_v2 SET payload='{"data":{"summary":"Evals"}}'"#)
        let next = UUID().uuidString
        try execute(detail, "UPDATE session_metadata SET value='\(next)'")
        try execute(catalog, "UPDATE sessions_v2 SET modified_time=2")
        XCTAssertEqual(resolver.lookup([thread, next]), [next: "Evals"])
    }
}
