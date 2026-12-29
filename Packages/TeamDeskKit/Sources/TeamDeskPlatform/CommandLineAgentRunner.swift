import Foundation
import TeamDeskCore

/// Chạy agent bằng lệnh `claude` và `codex` đã cài trên máy.
/// Hỗ trợ thêm agent: thêm một `Tool` vào `tools`.
public struct CommandLineAgentRunner: AgentRunning {
    struct Tool: Sendable {
        let executable: String
        let arguments: @Sendable (AgentAccess, _ root: URL, _ output: URL) -> [String]
        /// Lấy câu trả lời từ stdout và file output; ném `RunError.failed` nếu công cụ báo lỗi.
        let answer: @Sendable (_ stdout: Data, _ output: URL) throws -> String
        /// Đổi một dòng stdout thành tiến trình.
        let events: @Sendable (_ line: Data, _ root: URL) -> [AgentEvent]
    }

    public enum RunError: LocalizedError {
        case unsupported(String)
        case notInstalled(String)
        case failed(String)
        case emptyAnswer

        public var errorDescription: String? {
            switch self {
            case .unsupported(let name): "\(name) chưa hỗ trợ chạy từ Team Desk."
            case .notInstalled(let name): "Không tìm thấy lệnh “\(name)” trên máy này."
            case .failed(let detail): detail.isEmpty ? "Agent dừng vì lỗi không rõ." : detail
            case .emptyAnswer: "Agent chạy xong nhưng không trả lời gì."
            }
        }
    }

    static let standardTools: [String: Tool] = ["claude": .claude, "codex": .codex]

    static let standardSearchPaths = [
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".local/bin").path,
        "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
    ]

    private let tools: [String: Tool]
    private let searchPaths: [String]

    public init() {
        self.init(tools: Self.standardTools, searchPaths: Self.standardSearchPaths)
    }

    init(tools: [String: Tool], searchPaths: [String]) {
        self.tools = tools
        self.searchPaths = searchPaths
    }

    public func supports(_ agent: Agent) -> Bool { tools[agent.id] != nil }

    public func run(
        _ agent: Agent, prompt: String, in root: URL, access: AgentAccess,
        onEvent: @escaping @Sendable (AgentEvent) -> Void
    ) async throws -> String {
        guard let tool = tools[agent.id] else { throw RunError.unsupported(agent.name) }
        guard let executable = searchPaths.map({ "\($0)/\(tool.executable)" })
            .first(where: FileManager.default.isExecutableFile) else { throw RunError.notInstalled(tool.executable) }

        // Dùng file thay cho pipe: prompt hay log dài không làm tiến trình bị kẹt.
        let scratch = FileManager.default.temporaryDirectory.appending(path: "teamdesk-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: scratch) }
        let input = scratch.appending(path: "prompt"), stdout = scratch.appending(path: "stdout")
        let stderr = scratch.appending(path: "stderr"), output = scratch.appending(path: "answer")
        try Data(prompt.utf8).write(to: input)
        for file in [stdout, stderr] { try Data().write(to: file) }

        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = tool.arguments(access, root, output)
        process.currentDirectoryURL = root
        // App mở từ Finder có PATH rất ngắn, trong khi agent cần gọi git, node…
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (searchPaths + [environment["PATH"]].compactMap { $0 }).joined(separator: ":")
        process.environment = environment
        process.standardInput = try FileHandle(forReadingFrom: input)
        process.standardOutput = try FileHandle(forWritingTo: stdout)
        process.standardError = try FileHandle(forWritingTo: stderr)

        let follower = Task {
            var lines = try LineFollower(stdout)
            var isLastRead = false
            while true {
                for line in lines.next() { tool.events(line, root).forEach(onEvent) }
                if isLastRead { return }
                try? await Task.sleep(for: .milliseconds(300))
                isLastRead = Task.isCancelled // Tiến trình đã xong: đọc nốt phần còn lại rồi dừng.
            }
        }
        let outcome: Result<Void, any Error>
        do { outcome = .success(try await Self.wait(for: process)) } catch { outcome = .failure(error) }
        follower.cancel()
        _ = await follower.result
        try outcome.get()
        try Task.checkCancellation()

        let printed = (try? Data(contentsOf: stdout)) ?? Data()
        let answer = Result { try tool.answer(printed, output) }
        if case .failure(let error as RunError) = answer { throw error }
        guard process.terminationStatus == 0 else {
            throw RunError.failed(Self.tail(of: (try? Data(contentsOf: stderr)) ?? Data()))
        }
        let text = try answer.get().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw RunError.emptyAnswer }
        return text
    }

    /// Hủy `Task` sẽ dừng tiến trình.
    private static func wait(for process: Process) async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                process.terminationHandler = { _ in continuation.resume() }
                do {
                    try process.run()
                    // Hủy có thể tới ngay trước khi tiến trình kịp chạy.
                    if Task.isCancelled { process.terminate() }
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            guard process.isRunning else { return }
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
    }

    private static func tail(of data: Data) -> String {
        String(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).suffix(600))
    }
}

extension CommandLineAgentRunner.Tool {
    /// `--restricted` bỏ qua cài đặt cá nhân, giới hạn file trong thư mục dự án và không cho chạy lệnh.
    static let claude = Self(executable: "claude") { access, root, _ in
        let editing = access == .editFiles
        return [
            "-p", "--output-format", "stream-json", "--verbose", "--restricted", "--strict-mcp-config",
            "--tools", editing ? "Read,Grep,Glob,Edit,Write" : "Read,Grep,Glob",
            "--permission-mode", editing ? "acceptEdits" : "dontAsk",
        ] + guideArguments(in: root)
    } answer: { stdout, _ in
        // Sự kiện "result" không nhất thiết là dòng cuối.
        let result = stdout.split(separator: 0x0A).reversed().lazy
            .compactMap { AgentEventParser.object($0) }
            .first { $0["type"] as? String == "result" }
        let text = result?["result"] as? String ?? ""
        if result?["is_error"] as? Bool == true { throw CommandLineAgentRunner.RunError.failed(text) }
        return text
    } events: { line, root in
        AgentEventParser.claude(line, root: root)
    }

    /// `--restricted` không tự nạp CLAUDE.md, nên phải nhắc Claude đọc hướng dẫn của dự án.
    private static func guideArguments(in root: URL) -> [String] {
        let guide = ["AGENTS.md", "CLAUDE.md"].first { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }
        return guide.map {
            ["--append-system-prompt", "Trước khi làm, đọc file \($0) ở thư mục hiện tại và tuân theo hướng dẫn trong đó."]
        } ?? []
    }

    /// Sandbox của Codex chặn ghi ra ngoài thư mục dự án, nhưng vẫn cho chạy lệnh bên trong.
    static let codex = Self(executable: "codex") { access, root, output in
        [
            "exec", "--json", "--skip-git-repo-check", "--color", "never",
            "--sandbox", access == .editFiles ? "workspace-write" : "read-only",
            "--cd", root.path, "--output-last-message", output.path, "-",
        ]
    } answer: { stdout, output in
        if let text = try? String(contentsOf: output, encoding: .utf8), !text.isEmpty { return text }
        if let message = AgentEventParser.codexError(in: stdout) { throw CommandLineAgentRunner.RunError.failed(message) }
        return ""
    } events: { line, root in
        AgentEventParser.codex(line, root: root)
    }
}
