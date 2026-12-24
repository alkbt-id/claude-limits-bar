import XCTest
@testable import ClaudeLimits

final class ClaudeSessionTests: XCTestCase {
    func testEmptyVSCodeSessionIsHiddenButActualIdleConversationRemains() {
        for state in [LiveSession.State.idle, .stopped] {
            XCTAssertFalse(LiveSessionScanner.shouldShow(
                state: state, entrypoint: "claude-vscode", hasConversation: false
            ))
            XCTAssertTrue(LiveSessionScanner.shouldShow(
                state: state, entrypoint: "claude-vscode", hasConversation: true
            ))
        }
        XCTAssertTrue(LiveSessionScanner.shouldShow(
            state: .idle, entrypoint: "cli", hasConversation: false
        ))
        XCTAssertTrue(LiveSessionScanner.shouldShow(
            state: .idle, entrypoint: nil, hasConversation: false
        ))
        XCTAssertTrue(LiveSessionScanner.shouldShow(
            state: .idle, entrypoint: "claude-vscode", hasConversation: false, historyDisabled: true
        ))
    }

    func testWorkAndPromptsRemainVisibleWithoutTranscript() {
        for state in [LiveSession.State.working(tool: nil), .background, .question(plan: false),
                      .permission(detail: nil, sure: true)] {
            XCTAssertTrue(LiveSessionScanner.shouldShow(
                state: state, entrypoint: "claude-vscode", hasConversation: false
            ))
        }
    }

    func testTitlesMetaSidechainsAndSyntheticMessagesDoNotCreateConversation() throws {
        let (dir, url, tail) = try transcript()
        defer { try? FileManager.default.removeItem(at: dir) }
        let records: [[String: Any]] = [
            ["type": "custom-title", "customTitle": "Named empty tab"],
            ["type": "user", "isMeta": true, "message": ["content": "Setup"]],
            ["type": "assistant", "isSidechain": true, "message": ["content": "Sidechain"]],
            ["type": "user", "queueTranscriptOnly": true, "message": ["content": "Notice"]],
            ["type": "assistant", "message": ["model": "<synthetic>", "content": "Setup"]],
        ]
        try write(records, to: url)
        tail.update()
        XCTAssertFalse(tail.hasConversation)
    }

    func testFirstRealMessageCreatesConversationAndTruncationClearsEvidence() throws {
        let (dir, url, tail) = try transcript()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write([["type": "user", "message": ["content": "Hello"]]], to: url)
        tail.update()
        XCTAssertTrue(tail.hasConversation)
        try Data("{}\n".utf8).write(to: url)
        tail.update()
        XCTAssertFalse(tail.hasConversation)
    }

    func testRealAssistantAndImageInputAreConversationEvidence() throws {
        for record: [String: Any] in [
            ["type": "assistant", "message": ["content": [["type": "text", "text": "Done"]],
                                                  "stop_reason": "end_turn"]],
            ["type": "user", "message": ["content": [["type": "image"]]]],
        ] {
            let (dir, url, tail) = try transcript()
            defer { try? FileManager.default.removeItem(at: dir) }
            try write([record], to: url)
            tail.update()
            XCTAssertTrue(tail.hasConversation)
        }
    }

    func testRecordedLastPromptPreservesResumedConversation() throws {
        let (dir, url, tail) = try transcript()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write([["type": "last-prompt", "lastPrompt": "Previous task"]], to: url)
        tail.update()
        XCTAssertTrue(tail.hasConversation)
    }

    func testSubagentHandBackAfterFinishedTurnStartsNewTurn() throws {
        let (dir, url, tail) = try transcript()
        defer { try? FileManager.default.removeItem(at: dir) }
        try write([
            ["type": "user", "message": ["content": "Prepare the lesson"]],
            ["type": "assistant", "message": ["content": [["type": "text", "text": "Waiting for reviewers"]],
                                              "stop_reason": "end_turn"]],
            // Recorded only: no turn follows.
            ["type": "user", "isMeta": true, "queueTranscriptOnly": true, "origin": ["kind": "task-notification"],
             "message": ["content": "<task-notification>"]],
            // A meta prompt without origin is setup, not a new turn.
            ["type": "user", "isMeta": true, "message": ["content": "<local-command-caveat>"]],
        ], to: url)
        tail.update()
        XCTAssertEqual(tail.last, .endTurn)

        let handBackAt = "2026-12-09T06:37:53.464Z"
        try append([
            ["type": "user", "isMeta": true, "timestamp": handBackAt,
             "origin": ["kind": "peer", "from": "a2e281ab0f9fabb90"],
             "message": ["content": "Another Claude session sent a message: [Subagent hand-back]"]],
        ], to: url)
        tail.update()
        XCTAssertEqual(tail.last, .working)
        XCTAssertEqual(tail.turnStart, UsageAPI.parseDate(handBackAt))
    }

    func testHandBackDuringTurnKeepsTurnStart() throws {
        let (dir, url, tail) = try transcript()
        defer { try? FileManager.default.removeItem(at: dir) }
        let promptAt = "2026-12-09T06:20:00.000Z"
        try write([
            ["type": "user", "timestamp": promptAt, "message": ["content": "Prepare the lesson"]],
            ["type": "user", "isMeta": true, "timestamp": "2026-12-09T06:25:00.000Z",
             "origin": ["kind": "peer"], "message": ["content": "[Subagent hand-back]"]],
        ], to: url)
        tail.update()
        XCTAssertEqual(tail.last, .working)
        XCTAssertEqual(tail.turnStart, UsageAPI.parseDate(promptAt))
    }

    func testBackgroundCommandsExcludeOnlyGitFSMonitorDaemon() {
        let wrapper = ["/bin/sh", "-c", "\"$@\"", "sh"]
        let daemon = ["fsmonitor--daemon", "run"]
        let commands: [[String]?] = [
            ["git"] + daemon,
            ["/usr/bin/git", "-c", "core.fsmonitor=true"] + daemon,
            wrapper + ["git", "-c", "core.fsmonitor=true"] + daemon,
            wrapper + ["/usr/bin/git", "-c", "core.fsmonitor=true"] + daemon,
            ["python", "worker.py"],
            ["worker"] + daemon,
            ["git", "status"],
            ["/bin/sh", "-c", "echo git fsmonitor--daemon run"],
            ["git"] + daemon + ["--verbose"],
            ["git", "fsmonitor--daemon", "stop"],
            nil,
        ]

        XCTAssertEqual(commands.compactMap { LiveSessionScanner.commandLine(for: $0) }, [
            "python worker.py",
            "worker fsmonitor--daemon run",
            "git status",
            "echo git fsmonitor--daemon run",
            "git fsmonitor--daemon run --verbose",
            "git fsmonitor--daemon stop",
            "?",
        ])
    }

    private func transcript() throws -> (URL, URL, TranscriptTail) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("session.jsonl")
        return (dir, url, TranscriptTail(url: url))
    }

    private func write(_ records: [[String: Any]], to url: URL) throws {
        var data = Data()
        for record in records {
            data.append(try JSONSerialization.data(withJSONObject: record))
            data.append(0x0A)
        }
        try data.write(to: url)
    }

    private func append(_ records: [[String: Any]], to url: URL) throws {
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        for record in records {
            try h.write(contentsOf: try JSONSerialization.data(withJSONObject: record))
            try h.write(contentsOf: Data([0x0A]))
        }
    }
}
