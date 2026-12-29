import Foundation
import TeamDeskCore
import Testing
@testable import TeamDeskPlatform

private func makeFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "teamdesk-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct FileResultInboxTests {
    @Test func acceptsOnlySettledFilesNewerThanHandoff() async throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: ResultFile.relativePath(stageID: "review"))
        let inbox = FileResultInbox()
        let handoff = Date.now.addingTimeInterval(-60)
        #expect(await inbox.result(stageID: "review", root: root, after: handoff) == nil)

        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("kết quả\n".utf8).write(to: file)
        #expect(await inbox.result(stageID: "review", root: root, after: handoff) == nil) // Vừa ghi xong.

        func setModified(_ offset: TimeInterval) throws {
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(offset)], ofItemAtPath: file.path)
        }
        try setModified(-10)
        #expect(await inbox.result(stageID: "review", root: root, after: handoff)?.text == "kết quả")
        try setModified(-120) // File cũ từ lượt trước.
        #expect(await inbox.result(stageID: "review", root: root, after: handoff) == nil)
    }

    @Test func resultPathStaysInsideItsFolder() {
        #expect(ResultFile.relativePath(stageID: "../../x") == "handoff/teamdesk/______x.md")
    }
}

@Suite struct CommandLineAgentRunnerTests {
    /// Chạy một shell script đóng vai CLI `claude` hoặc `codex`.
    private func run(
        _ script: String, as id: String = "claude", prompt: String = "",
        onEvent: @escaping @Sendable (AgentEvent) -> Void = { _ in },
        onPermission: @escaping @Sendable (PermissionRequest) async -> PermissionDecision = { _ in .deny }
    ) async throws -> String {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appending(path: id)
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let runner = CommandLineAgentRunner(tools: CommandLineAgentRunner.standardTools, searchPaths: [root.path, "/usr/bin", "/bin"])
        let agent = Agent(id: id, name: id, bundleIdentifier: "", symbolName: "")
        return try await runner.run(agent, prompt: prompt, in: root, access: .ask, onEvent: onEvent, onPermission: onPermission)
    }

    @Test(.timeLimit(.minutes(1))) func passesLongPromptThroughStandardInput() async throws {
        // Prompt dài hơn bộ đệm của pipe; script đếm số byte nhận được.
        let prompt = String(repeating: "x", count: 300_000)
        let script = #"n=$(head -n 1 | wc -c | tr -d ' '); echo "{\"type\":\"result\",\"result\":\"$n\"}""#
        #expect(try #require(Int(await run(script, prompt: prompt))) > 300_000)
    }

    @Test func reportsStandardErrorOnFailure() async {
        await #expect { try await run("echo 'chưa đăng nhập' >&2; exit 3") } throws: { $0.localizedDescription == "chưa đăng nhập" }
    }

    @Test func exitingWithoutAnswerIsAnError() async {
        await #expect(throws: CommandLineAgentRunner.RunError.self) { try await run("true") }
        await #expect(throws: CommandLineAgentRunner.RunError.self) { try await run(#"echo '{"type":"result","result":" "}'"#) }
    }

    @Test func claudeErrorMessageIsShown() async {
        await #expect { try await run(#"echo '{"type":"result","is_error":true,"result":"hết hạn mức"}'; exit 1"#) } throws: {
            $0.localizedDescription == "hết hạn mức"
        }
    }

    @Test(.timeLimit(.minutes(1)), arguments: [(PermissionDecision.allow, "allow"), (.allowSimilar, "allow"), (.deny, "deny")])
    func claudeWaitsForPermission(decision: PermissionDecision, expected: String) async throws {
        let script = #"""
        read -r prompt
        echo '{"type":"control_request","request_id":"r1","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"ls"}}}'
        read -r answer
        case "$answer" in *'"behavior":"allow"'*) r=allow;; *'"behavior":"deny"'*) r=deny;; *) r=other;; esac
        echo "{\"type\":\"result\",\"result\":\"$r\"}"
        """#
        let answer = try await run(script, onPermission: { request in
            request.kind == .command && request.detail == "ls" ? decision : .deny
        })
        #expect(answer == expected)
    }

    @Test(.timeLimit(.minutes(1))) func codexRunsATurnAndAsks() async throws {
        let script = #"""
        read -r a; echo '{"id":1,"result":{}}'
        read -r b; read -r c; echo '{"id":2,"result":{"thread":{"id":"t"}}}'
        read -r d; echo '{"id":3,"result":{}}'
        echo '{"id":0,"method":"item/commandExecution/requestApproval","params":{"itemId":"i","command":"/bin/zsh -lc \"ls\""}}'
        read -r answer
        case "$answer" in *'"accept"'*) r=accept;; *) r=other;; esac
        echo "{\"method\":\"item/completed\",\"params\":{\"item\":{\"id\":\"m\",\"type\":\"agentMessage\",\"text\":\"$r\"}}}"
        echo '{"method":"turn/completed","params":{"turn":{"status":"completed"}}}'
        """#
        #expect(try await run(script, as: "codex", onPermission: { $0.detail == "ls" ? .allow : .deny }) == "accept")
    }

    @Test(.timeLimit(.minutes(1))) func reportsStepsWhileRunning() async throws {
        // Script chỉ chạy tiếp khi test đã nhận được bước đầu, nên test treo nếu bước chỉ về lúc kết thúc.
        let signal = FileManager.default.temporaryDirectory.appending(path: "teamdesk-signal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: signal) }
        let (events, sink) = AsyncStream.makeStream(of: AgentEvent.self)
        let script = """
        echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"a","name":"Glob","input":{"pattern":"*"}}]}}'
        while [ ! -f '\(signal.path)' ]; do sleep 0.1; done
        printf '{"type":"user","message":{"content":[{"type":"tool_'; echo 'result","tool_use_id":"a"}]}}'
        echo '{"type":"result","result":"xong"}'
        """
        let running = Task { try await run(script, onEvent: { sink.yield($0) }) }
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == .step(.init(id: "a", kind: .search, detail: "*", status: .running)))
        try Data().write(to: signal)
        #expect(await iterator.next() == .finished(id: "a", failed: false))
        #expect(try await running.value == "xong")
    }

    @Test func cancellingStopsTheProcess() async throws {
        let task = Task { try await run("exec sleep 30") }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(4))
    }
}

/// Mẫu JSON lấy từ lần chạy thật của `claude` và `codex app-server`.
@Suite struct AgentSessionTests {
    private let root = URL(filePath: "/p/du-an")

    private func events(_ actions: [SessionAction]) -> [AgentEvent] {
        actions.compactMap { if case .event(let event) = $0 { event } else { nil } }
    }
    private func asked(_ actions: [SessionAction]) -> PermissionRequest? {
        actions.lazy.compactMap { if case .ask(let request) = $0 { request } else { nil } }.first
    }
    private func sent(_ actions: [SessionAction]) -> [JSON] {
        actions.compactMap { if case .send(let data) = $0 { data.json } else { nil } }
    }

    @Test func claudeIsPointedToProjectGuide() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        func arguments() -> [String] { ClaudeSession(prompt: "", root: root, access: .ask).arguments }
        #expect(!arguments().contains("--append-system-prompt"))
        try Data("@AGENTS.md".utf8).write(to: root.appending(path: "CLAUDE.md"))
        #expect(arguments().last?.contains("CLAUDE.md") == true)
        try Data("x".utf8).write(to: root.appending(path: "AGENTS.md"))
        #expect(arguments().last?.contains("AGENTS.md") == true)
    }

    @Test func askingModeNeverEditsByItself() throws {
        #expect(!ClaudeSession(prompt: "", root: root, access: .ask).arguments.contains("acceptEdits"))
        #expect(ClaudeSession(prompt: "", root: root, access: .autoEdit).arguments.contains("acceptEdits"))
        for (access, sandbox) in [(AgentAccess.ask, "read-only"), (.autoEdit, "workspace-write")] {
            var codex = CodexSession(prompt: "", root: root, access: access)
            let start = try #require(sent(codex.receive(Data(#"{"id":1,"result":{}}"#.utf8))).last?["params"] as? JSON)
            #expect(start["sandbox"] as? String == sandbox)
            #expect(start["approvalPolicy"] as? String == "on-request")
            #expect(start["ephemeral"] as? Bool == true)
            #expect((start["developerInstructions"] as? String)?.contains("apply_patch") == true)
        }
    }

    @Test func readsClaudeEvents() {
        var session = ClaudeSession(prompt: "", root: root, access: .ask)
        func parse(_ json: String) -> [AgentEvent] { events(session.receive(Data(json.utf8))) }
        #expect(parse(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/p/du-an/src/a.swift"}}]}}"#)
            == [.step(.init(id: "t1", kind: .read, detail: "src/a.swift", status: .running))])
        #expect(parse(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true}]}}"#)
            == [.finished(id: "t1", failed: true)])
        #expect(parse(#"{"type":"assistant","uuid":"u","message":{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"xong"}]}}"#)
            == [.step(.init(id: "u-1", kind: .message, detail: "xong", status: .done))])
        #expect(parse(#"{"type":"rate_limit_event"}"#).isEmpty)
        #expect(parse("không phải json").isEmpty)
    }

    @Test func claudeEditRequestShowsChangeAndKeepsInput() throws {
        var session = ClaudeSession(prompt: "", root: root, access: .ask)
        func ask(_ path: String) throws -> PermissionRequest {
            try #require(asked(session.receive(Data(#"{"type":"control_request","request_id":"r","request":{"subtype":"can_use_tool","tool_name":"Edit","input":{"file_path":"\#(path)","old_string":"a = 1","new_string":"a = 2"}}}"#.utf8))))
        }
        let request = try ask("/p/du-an/calc.py")
        #expect(request.kind == .edit && request.detail == "calc.py" && !request.isOutsideProject)
        #expect(request.preview.map(\.kind) == [.removed, .added])
        let reply = try #require((session.reply(to: request, allowed: true).json?["response"] as? JSON)?["response"] as? JSON)
        #expect((reply["updatedInput"] as? JSON)?["new_string"] as? String == "a = 2")
        #expect(try ask("/p/du-an/../khac/x").isOutsideProject)
        #expect(try ask("/p/du-an-2/x").isOutsideProject)
    }

    @Test func readsCodexEvents() {
        var session = CodexSession(prompt: "", root: root, access: .ask)
        func parse(_ json: String) -> [AgentEvent] { events(session.receive(Data(json.utf8))) }
        #expect(parse(#"{"method":"item/completed","params":{"item":{"id":"i1","type":"commandExecution","command":"/bin/zsh -lc \"swift test\"","exitCode":1,"status":"completed"}}}"#)
            == [.step(.init(id: "i1", kind: .command, detail: "swift test", status: .failed))])
        #expect(parse(#"{"method":"item/started","params":{"item":{"id":"i2","type":"fileChange","changes":[{"path":"/p/du-an/a"},{"path":"/khác/b"}],"status":"inProgress"}}}"#)
            == [.step(.init(id: "i2", kind: .edit, detail: "a, /khác/b", status: .running))])
        #expect(parse(#"{"method":"turn/started","params":{}}"#).isEmpty)
    }

    @Test func codexFileRequestUsesTheAnnouncedChange() throws {
        var session = CodexSession(prompt: "", root: root, access: .ask)
        _ = session.receive(Data(#"{"method":"item/started","params":{"item":{"id":"i","type":"fileChange","changes":[{"path":"/p/du-an/calc.py","kind":{"type":"update"},"diff":"@@ -1 +1 @@\n-a = 2\n+a = 5\n"}]}}}"#.utf8))
        func ask(_ item: String) throws -> PermissionRequest {
            try #require(asked(session.receive(Data(#"{"id":7,"method":"item/fileChange/requestApproval","params":{"itemId":"\#(item)"}}"#.utf8))))
        }
        let request = try ask("i")
        #expect(request.detail == "calc.py" && !request.isOutsideProject)
        #expect(request.preview.map(\.text) == ["Dòng 1", "a = 2", "a = 5"])
        let reply = session.reply(to: request, allowed: false).json
        #expect(reply?["id"] as? Int == 7)
        #expect((reply?["result"] as? JSON)?["decision"] as? String == "decline")
        #expect(try ask("không rõ").isOutsideProject)
    }

    @Test(arguments: [("unknown", "echo \"a\" && ls"), ("read", #"echo \"a\" && ls"#)])
    func codexCommandRequestShowsFullCommand(type: String, expected: String) throws {
        var session = CodexSession(prompt: "", root: root, access: .ask)
        let params: JSON = ["command": #"/bin/zsh -lc "echo \"a\" && ls""#, "commandActions": [["type": type, "command": "echo \"a\" && ls"]]]
        let message = Data.line(["id": 1, "method": "item/commandExecution/requestApproval", "params": params])
        #expect(asked(session.receive(message))?.detail == expected)
    }

    @Test func codexFailureAndUnknownRequests() throws {
        var session = CodexSession(prompt: "", root: root, access: .ask)
        let failed = session.receive(Data(#"{"method":"turn/completed","params":{"turn":{"status":"failed","error":{"message":"hết lượt"}}}}"#.utf8))
        guard case .finish(.failure(let error)) = failed.first else { Issue.record("Phải báo lỗi"); return }
        #expect(error.localizedDescription == "hết lượt")
        #expect(sent(session.receive(Data(#"{"id":9,"method":"la/hoac","params":{}}"#.utf8))).first?["error"] != nil)
        let granted = sent(session.receive(Data(#"{"id":8,"method":"item/permissions/requestApproval","params":{}}"#.utf8))).first?["result"] as? JSON
        #expect((granted?["permissions"] as? JSON)?.isEmpty == true)
    }
}
