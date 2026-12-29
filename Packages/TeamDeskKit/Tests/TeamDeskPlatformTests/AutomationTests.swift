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
    private let agent = Agent(id: "fake", name: "Giả", bundleIdentifier: "", symbolName: "")

    /// Chạy một shell script đóng vai agent.
    private func run(_ script: String, prompt: String = "", as tool: CommandLineAgentRunner.Tool? = nil, onEvent: @escaping @Sendable (AgentEvent) -> Void = { _ in }) async throws -> String {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let name = tool?.executable ?? "fake"
        let executable = root.appending(path: name)
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let plain = CommandLineAgentRunner.Tool(executable: name) { _, _, _ in [] } answer: { stdout, _ in String(decoding: stdout, as: UTF8.self) } events: { line, _ in
            [.step(.init(id: String(decoding: line, as: UTF8.self), kind: .other, detail: "", status: .done))]
        }
        let runner = CommandLineAgentRunner(tools: ["fake": tool ?? plain], searchPaths: [root.path, "/usr/bin", "/bin"])
        return try await runner.run(agent, prompt: prompt, in: root, access: .readOnly, onEvent: onEvent)
    }

    @Test func passesLongPromptThroughStandardInput() async throws {
        let prompt = String(repeating: "dòng $HOME `x`\n", count: 20_000)
        #expect(try await run("cat", prompt: prompt) == prompt.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test func reportsStandardErrorOnFailure() async {
        await #expect { try await run("echo 'chưa đăng nhập' >&2; exit 3") } throws: { $0.localizedDescription == "chưa đăng nhập" }
    }

    @Test func emptyAnswerIsAnError() async {
        await #expect(throws: CommandLineAgentRunner.RunError.self) { try await run("true") }
    }

    @Test func claudeErrorMessageIsShown() async {
        await #expect { try await run(#"echo '{"type":"result","is_error":true,"result":"hết hạn mức"}'; echo '{"type":"system"}'; exit 1"#, as: .claude) } throws: {
            $0.localizedDescription == "hết hạn mức"
        }
    }

    @Test func codexAnswerComesFromOutputFile() async throws {
        let script = #"while [ $# -gt 0 ]; do [ "$1" = --output-last-message ] && out=$2; shift; done; echo log; printf 'xong' > "$out""#
        #expect(try await run(script, as: .codex) == "xong")
    }

    @Test func codexFailureMessageIsShown() async {
        await #expect { try await run(#"echo '{"type":"turn.failed","error":{"message":"hết lượt"}}'; exit 1"#, as: .codex) } throws: {
            $0.localizedDescription == "hết lượt"
        }
    }

    @Test(.timeLimit(.minutes(1))) func reportsEveryLineWhileRunning() async throws {
        // Script chỉ chạy tiếp khi test đã nhận được "a", nên test treo nếu bước chỉ về lúc kết thúc.
        let signal = FileManager.default.temporaryDirectory.appending(path: "teamdesk-signal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: signal) }
        let (events, sink) = AsyncStream.makeStream(of: AgentEvent.self)
        let script = "echo a; while [ ! -f '\(signal.path)' ]; do sleep 0.1; done; echo b; printf c; echo d"
        let running = Task { try await run(script, onEvent: { sink.yield($0) }) }
        var iterator = events.makeAsyncIterator()
        func nextID() async -> String? { if case .step(let step) = await iterator.next() { step.id } else { nil } }
        #expect(await nextID() == "a")
        try Data().write(to: signal)
        #expect(await nextID() == "b")
        #expect(await nextID() == "cd")
        _ = try await running.value
    }

    @Test func cancellingStopsTheProcess() async throws {
        let task = Task { try await run("exec sleep 30") }
        try await Task.sleep(for: .milliseconds(300))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(4))
    }

    @Test func claudeIsPointedToProjectGuide() throws {
        let root = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        func arguments() -> [String] { CommandLineAgentRunner.Tool.claude.arguments(.readOnly, root, root) }
        #expect(!arguments().contains("--append-system-prompt"))
        try Data("@AGENTS.md".utf8).write(to: root.appending(path: "CLAUDE.md"))
        #expect(arguments().last?.contains("CLAUDE.md") == true)
        try Data("x".utf8).write(to: root.appending(path: "AGENTS.md"))
        #expect(arguments().last?.contains("AGENTS.md") == true)
    }

    @Test func readOnlyNeverGrantsWriting() {
        let root = URL(filePath: "/p"), output = URL(filePath: "/o")
        let claude = CommandLineAgentRunner.Tool.claude.arguments(.readOnly, root, output)
        #expect(claude.contains("Read,Grep,Glob"))
        #expect(!claude.contains("acceptEdits"))
        let codex = CommandLineAgentRunner.Tool.codex.arguments(.readOnly, root, output)
        #expect(codex.contains("read-only"))
        #expect(!codex.contains("workspace-write"))
    }
}

@Suite struct AgentEventParserTests {
    private let root = URL(filePath: "/p/du-an")

    @Test func readsClaudeEvents() {
        func parse(_ json: String) -> [AgentEvent] { AgentEventParser.claude(Data(json.utf8), root: root) }
        #expect(parse(#"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Read","input":{"file_path":"/p/du-an/src/a.swift"}}]}}"#)
            == [.step(.init(id: "t1", kind: .read, detail: "src/a.swift", status: .running))])
        #expect(parse(#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true}]}}"#)
            == [.finished(id: "t1", failed: true)])
        #expect(parse(#"{"type":"assistant","uuid":"u","message":{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"xong"}]}}"#)
            == [.step(.init(id: "u-1", kind: .message, detail: "xong", status: .done))])
        #expect(parse(#"{"type":"rate_limit_event"}"#).isEmpty)
        #expect(parse("không phải json").isEmpty)
    }

    @Test func readsCodexEvents() {
        func parse(_ json: String) -> [AgentEvent] { AgentEventParser.codex(Data(json.utf8), root: root) }
        #expect(parse(#"{"type":"item.completed","item":{"id":"i1","type":"command_execution","command":"/bin/zsh -lc \"swift test\"","exit_code":1,"status":"completed"}}"#)
            == [.step(.init(id: "i1", kind: .command, detail: "swift test", status: .failed))])
        #expect(parse(#"{"type":"item.started","item":{"id":"i2","type":"file_change","changes":[{"path":"/p/du-an/a"},{"path":"/khác/b"}],"status":"in_progress"}}"#)
            == [.step(.init(id: "i2", kind: .edit, detail: "a, /khác/b", status: .running))])
        #expect(parse(#"{"type":"turn.started"}"#).isEmpty)
    }
}
