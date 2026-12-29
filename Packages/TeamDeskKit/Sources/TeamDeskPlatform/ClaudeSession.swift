import Foundation
import TeamDeskCore

/// `claude -p` ở chế độ stream-json. `--permission-prompt-tool stdio` là cách Agent SDK
/// dùng để chuyển câu hỏi quyền ra ngoài; không có trong `claude --help`.
struct ClaudeSession: AgentSession {
    let prompt: String
    let root: URL
    let access: AgentAccess
    private var inputs: [String: JSON] = [:]

    init(prompt: String, root: URL, access: AgentAccess) {
        self.prompt = prompt
        self.root = root
        self.access = access
    }

    /// `--restricted` bỏ qua cài đặt cá nhân và giới hạn file trong thư mục dự án.
    var arguments: [String] {
        [
            "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
            "--restricted", "--strict-mcp-config", "--tools", "Read,Grep,Glob,Edit,Write,Bash",
            "--permission-prompt-tool", "stdio",
            "--permission-mode", access == .autoEdit ? "acceptEdits" : "manual",
        ] + guideArguments
    }

    /// `--restricted` không tự nạp CLAUDE.md, nên phải nhắc Claude đọc hướng dẫn của dự án.
    private var guideArguments: [String] {
        let guide = ["AGENTS.md", "CLAUDE.md"].first { FileManager.default.fileExists(atPath: root.appending(path: $0).path) }
        return guide.map {
            ["--append-system-prompt", "Trước khi làm, đọc file \($0) ở thư mục hiện tại và tuân theo hướng dẫn trong đó."]
        } ?? []
    }

    func start() -> [Data] {
        [.line(["type": "user", "message": ["role": "user", "content": prompt]])]
    }

    mutating func receive(_ line: Data) -> [SessionAction] {
        guard let event = line.json, let type = event["type"] as? String else { return [] }
        switch type {
        case "control_request":
            return control(event)
        case "result":
            let text = event["result"] as? String ?? ""
            return [.finish(event["is_error"] as? Bool == true ? .failure(.failed(text)) : .success(text))]
        default:
            return steps(type: type, event: event).map { .event($0) }
        }
    }

    func reply(to request: PermissionRequest, allowed: Bool) -> Data {
        let answer: JSON = allowed
            ? ["behavior": "allow", "updatedInput": inputs[request.id] ?? [:]]
            : ["behavior": "deny", "message": "Người dùng từ chối việc này."]
        return .line(["type": "control_response", "response": ["subtype": "success", "request_id": request.id, "response": answer]])
    }

    private mutating func control(_ event: JSON) -> [SessionAction] {
        guard let id = event["request_id"] as? String, let request = event["request"] as? JSON else { return [] }
        guard request["subtype"] as? String == "can_use_tool", let tool = request["tool_name"] as? String else {
            return [.send(.line(["type": "control_response", "response": ["subtype": "error", "request_id": id, "error": "Không hỗ trợ"]]))]
        }
        let input = request["input"] as? JSON ?? [:]
        inputs[id] = input
        let (step, detail) = describe(tool: tool, input: input)
        let kind: PermissionRequest.Kind = switch step {
        case .edit: .edit
        case .command: .command
        default: .other
        }
        return [.ask(PermissionRequest(
            id: id, kind: kind, detail: detail,
            reason: kind == .command ? input["description"] as? String : nil,
            preview: preview(tool: tool, input: input),
            isOutsideProject: (input["file_path"] as? String).map { ProjectPath($0, root: root).isOutside } ?? false
        ))]
    }

    private func preview(tool: String, input: JSON) -> [DiffLine] {
        switch tool {
        case "Edit":
            return LineDiff.compute(old: Data((input["old_string"] as? String ?? "").utf8), new: Data((input["new_string"] as? String ?? "").utf8))
        case "Write":
            let old = (input["file_path"] as? String).flatMap { try? Data(contentsOf: URL(filePath: $0)) } ?? Data()
            return LineDiff.compute(old: old, new: Data((input["content"] as? String ?? "").utf8))
        default:
            return []
        }
    }

    private func steps(type: String, event: JSON) -> [AgentEvent] {
        guard let message = event["message"] as? JSON, let content = message["content"] as? [JSON] else { return [] }
        return content.enumerated().compactMap { index, block in
            switch (type, block["type"] as? String) {
            case ("assistant", "text"):
                guard let text = block["text"] as? String, !text.isEmpty else { return nil }
                let id = "\(event["uuid"] as? String ?? UUID().uuidString)-\(index)"
                return .step(AgentStep(id: id, kind: .message, detail: text, status: .done))
            case ("assistant", "tool_use"):
                guard let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
                let (kind, detail) = describe(tool: name, input: block["input"] as? JSON ?? [:])
                return .step(AgentStep(id: id, kind: kind, detail: detail, status: .running))
            case ("user", "tool_result"):
                guard let id = block["tool_use_id"] as? String else { return nil }
                return .finished(id: id, failed: block["is_error"] as? Bool ?? false)
            default:
                return nil
            }
        }
    }

    private func describe(tool: String, input: JSON) -> (AgentStep.Kind, String) {
        let path = (input["file_path"] as? String).map { ProjectPath($0, root: root).display }
        switch tool {
        case "Read": return (.read, path ?? "")
        case "Glob", "Grep": return (.search, input["pattern"] as? String ?? "")
        case "Edit", "Write": return (.edit, path ?? "")
        case "Bash": return (.command, input["command"] as? String ?? "")
        default: return (.other, tool)
        }
    }
}
