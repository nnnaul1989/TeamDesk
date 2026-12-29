import Foundation
import TeamDeskCore

/// Chạy agent bằng lệnh `claude` và `codex` đã cài trên máy.
/// Hỗ trợ thêm agent: viết một `AgentSession` và thêm vào `standardTools`.
public struct CommandLineAgentRunner: AgentRunning {
    struct Tool: Sendable {
        let executable: String
        let makeSession: @Sendable (_ prompt: String, _ root: URL, AgentAccess) -> any AgentSession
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

    static let standardTools: [String: Tool] = [
        "claude": Tool(executable: "claude") { ClaudeSession(prompt: $0, root: $1, access: $2) },
        "codex": Tool(executable: "codex") { CodexSession(prompt: $0, root: $1, access: $2) },
    ]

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
        onEvent: @escaping @Sendable (AgentEvent) -> Void,
        onPermission: @escaping @Sendable (PermissionRequest) async -> PermissionDecision
    ) async throws -> String {
        guard let tool = tools[agent.id] else { throw RunError.unsupported(agent.name) }
        guard let executable = searchPaths.map({ "\($0)/\(tool.executable)" })
            .first(where: FileManager.default.isExecutableFile) else { throw RunError.notInstalled(tool.executable) }

        // Agent ghi ra file thay cho pipe, để log dài không làm tiến trình bị kẹt.
        let scratch = FileManager.default.temporaryDirectory.appending(path: "teamdesk-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: scratch) }
        let stdout = scratch.appending(path: "stdout"), stderr = scratch.appending(path: "stderr")
        for file in [stdout, stderr] { try Data().write(to: file) }

        var session = tool.makeSession(prompt, root, access)
        let process = Process(), stdin = Pipe()
        process.executableURL = URL(filePath: executable)
        process.arguments = session.arguments
        process.currentDirectoryURL = root
        // App mở từ Finder có PATH rất ngắn, trong khi agent cần gọi git, node…
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (searchPaths + [environment["PATH"]].compactMap { $0 }).joined(separator: ":")
        process.environment = environment
        process.standardInput = stdin
        process.standardOutput = try FileHandle(forWritingTo: stdout)
        process.standardError = try FileHandle(forWritingTo: stderr)

        try Task.checkCancellation()
        let writer = LineWriter(stdin)
        try process.run()
        let outcome: Result<String, any Error>
        do {
            // onCancel dừng tiến trình ngay cả khi app đang thoát.
            outcome = .success(try await withTaskCancellationHandler {
                session.start().forEach(writer.send)
                var output = try LineFollower(stdout)
                var hasExited = false
                while true {
                    try Task.checkCancellation()
                    let lines = output.next()
                    for action in lines.flatMap({ session.receive($0) }) {
                        switch action {
                        case .event(let event): onEvent(event)
                        case .send(let data): writer.send(data)
                        case .ask(let request):
                            let decision = await onPermission(request)
                            writer.send(session.reply(to: request, allowed: decision != .deny))
                        case .finish(let result): return try result.get()
                        }
                    }
                    // Chỉ bỏ cuộc khi tiến trình đã thoát và đã đọc hết những gì nó in ra.
                    if hasExited, lines.isEmpty { throw RunError.failed(Self.tail(of: stderr)) }
                    hasExited = !process.isRunning
                    if lines.isEmpty, !hasExited { try await Task.sleep(for: .milliseconds(100)) }
                }
            } onCancel: {
                if process.isRunning { process.terminate() }
            })
        } catch {
            outcome = .failure(error)
        }
        writer.close()
        await Self.stop(process, grace: Task.isCancelled ? .zero : .seconds(2))

        try Task.checkCancellation()
        let text = try outcome.get().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw RunError.emptyAnswer }
        return text
    }

    /// Đợi tiến trình tự thoát, rồi mới buộc dừng. Chạy tách khỏi `Task` gọi nó để vẫn đợi được khi đã hủy.
    private static func stop(_ process: Process, grace: Duration) async {
        await Task.detached {
            func waitForExit(_ limit: Duration) async -> Bool {
                let deadline = ContinuousClock.now + limit
                while process.isRunning {
                    if ContinuousClock.now >= deadline { return false }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                return true
            }
            if await waitForExit(grace) { return }
            process.terminate()
            if await waitForExit(.seconds(5)) { return }
            kill(process.processIdentifier, SIGKILL)
        }.value
    }

    private static func tail(of file: URL) -> String {
        let data = (try? Data(contentsOf: file)) ?? Data()
        return String(String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).suffix(600))
    }
}
