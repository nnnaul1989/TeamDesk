import Foundation
import TeamDeskCore

/// Đổi từng dòng JSON của `claude` và `codex` thành `AgentEvent`. Dòng lạ được bỏ qua,
/// để CLI thêm loại sự kiện mới cũng không làm hỏng lượt chạy.
enum AgentEventParser {
    typealias JSON = [String: Any]

    static func object(_ line: Data) -> JSON? {
        (try? JSONSerialization.jsonObject(with: line)) as? JSON
    }

    // MARK: - Claude

    static func claude(_ line: Data, root: URL) -> [AgentEvent] {
        guard let event = object(line), let type = event["type"] as? String,
              let message = event["message"] as? JSON, let content = message["content"] as? [JSON] else { return [] }
        return content.enumerated().compactMap { index, block in
            switch (type, block["type"] as? String) {
            case ("assistant", "text"):
                guard let text = block["text"] as? String, !text.isEmpty else { return nil }
                let id = "\(event["uuid"] as? String ?? UUID().uuidString)-\(index)"
                return .step(AgentStep(id: id, kind: .message, detail: text, status: .done))
            case ("assistant", "tool_use"):
                guard let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
                let (kind, detail) = describe(tool: name, input: block["input"] as? JSON ?? [:], root: root)
                return .step(AgentStep(id: id, kind: kind, detail: detail, status: .running))
            case ("user", "tool_result"):
                guard let id = block["tool_use_id"] as? String else { return nil }
                return .finished(id: id, failed: block["is_error"] as? Bool ?? false)
            default:
                return nil
            }
        }
    }

    private static func describe(tool: String, input: JSON, root: URL) -> (AgentStep.Kind, String) {
        let path = (input["file_path"] as? String).map { relative($0, to: root) }
        switch tool {
        case "Read": return (.read, path ?? "")
        case "Glob", "Grep": return (.search, input["pattern"] as? String ?? "")
        case "Edit", "Write": return (.edit, path ?? "")
        case "Bash": return (.command, input["command"] as? String ?? "")
        default: return (.other, tool)
        }
    }

    // MARK: - Codex

    static func codex(_ line: Data, root: URL) -> [AgentEvent] {
        guard let event = object(line), let type = event["type"] as? String,
              ["item.started", "item.updated", "item.completed"].contains(type),
              let item = event["item"] as? JSON, let id = item["id"] as? String else { return [] }
        let kind: AgentStep.Kind, detail: String
        switch item["type"] as? String {
        case "agent_message":
            (kind, detail) = (.message, item["text"] as? String ?? "")
        case "command_execution":
            (kind, detail) = (.command, unwrapShell(item["command"] as? String ?? ""))
        case "file_change":
            let paths = (item["changes"] as? [JSON] ?? []).compactMap { $0["path"] as? String }
            (kind, detail) = (.edit, paths.map { relative($0, to: root) }.joined(separator: ", "))
        case "web_search":
            (kind, detail) = (.search, item["query"] as? String ?? "")
        case "reasoning", nil:
            return []
        case let other?:
            (kind, detail) = (.other, other)
        }
        guard !detail.isEmpty else { return [] }
        let status: AgentStep.Status = if type != "item.completed" { .running }
            else if item["status"] as? String == "failed" || (item["exit_code"] as? Int ?? 0) != 0 { .failed } else { .done }
        return [.step(AgentStep(id: id, kind: kind, detail: detail, status: status))]
    }

    static func codexError(in stdout: Data) -> String? {
        for line in stdout.split(separator: 0x0A).reversed() {
            guard let event = object(line) else { continue }
            if let message = (event["error"] as? JSON)?["message"] as? String { return message }
            if event["type"] as? String == "error", let message = event["message"] as? String { return message }
        }
        return nil
    }

    // MARK: - Rút gọn

    static func relative(_ path: String, to root: URL) -> String {
        for base in [root.path, root.resolvingSymlinksInPath().path, "/private" + root.path] {
            let prefix = base.hasSuffix("/") ? base : base + "/"
            if path.hasPrefix(prefix) { return String(path.dropFirst(prefix.count)) }
        }
        return path
    }

    /// `/bin/zsh -lc "ls -la"` → `ls -la`
    static func unwrapShell(_ command: String) -> String {
        guard let match = command.wholeMatch(of: /(?s)\/bin\/(?:zsh|bash|sh) -lc (.+)/) else { return command }
        let inner = match.1
        guard inner.count >= 2, let quote = inner.first, quote == inner.last, quote == "\"" || quote == "'" else { return String(inner) }
        return String(inner.dropFirst().dropLast())
    }
}

/// Đọc phần mới được ghi thêm vào file, trả về từng dòng hoàn chỉnh.
struct LineFollower {
    private let handle: FileHandle
    private var partial = Data()

    init(_ url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
    }

    mutating func next() -> [Data] {
        partial.append((try? handle.readToEnd()) ?? Data())
        guard let end = partial.lastIndex(of: 0x0A) else { return [] }
        let complete = partial[...end]
        partial = Data(partial[(end + 1)...])
        return complete.split(separator: 0x0A).map { Data($0) }
    }
}
