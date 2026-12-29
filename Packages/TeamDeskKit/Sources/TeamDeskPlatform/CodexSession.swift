import Foundation
import TeamDeskCore

/// `codex app-server` (JSON-RPC). `codex exec` không hỏi quyền được nên không dùng.
/// Codex còn ghi app-server là thử nghiệm; nếu giao thức đổi thì chỉ cần sửa file này.
struct CodexSession: AgentSession {
    let prompt: String
    let root: URL
    let access: AgentAccess
    let arguments = ["app-server"]

    /// Thiếu lời nhắc này, Codex có lúc thấy sandbox chỉ đọc là dừng luôn, không hỏi quyền.
    private static let approvalGuide = """
    Người dùng đang chờ để duyệt quyền. Khi nhiệm vụ cần sửa file, cứ gọi apply_patch dù sandbox chỉ đọc: \
    ứng dụng sẽ hỏi người dùng. Khi một lệnh cần thêm quyền, hãy xin quyền chạy lệnh đó. \
    Đừng kết luận là không có quyền khi chưa xin. Nếu người dùng từ chối thì không tìm cách khác để làm việc đó.
    """

    private enum CallID { static let initialize = 1, thread = 2, turn = 3 }
    /// Id của câu hỏi có thể là số hoặc chuỗi, phải trả lại nguyên dạng.
    private var requestIDs: [String: Any] = [:]
    private var changes: [String: [JSON]] = [:]
    private var lastMessage = ""

    init(prompt: String, root: URL, access: AgentAccess) {
        self.prompt = prompt
        self.root = root
        self.access = access
    }

    func start() -> [Data] {
        [.line(["id": CallID.initialize, "method": "initialize",
                "params": ["clientInfo": ["name": "team_desk", "title": "Team Desk", "version": "1"]]])]
    }

    mutating func receive(_ line: Data) -> [SessionAction] {
        guard let message = line.json else { return [] }
        let params = message["params"] as? JSON ?? [:]
        guard let method = message["method"] as? String else { return response(message) }
        if let id = message["id"] { return request(method, id: id, params: params) }
        switch method {
        case "item/started", "item/completed":
            return item(params["item"] as? JSON ?? [:], completed: method == "item/completed").map { .event($0) }
        case "turn/completed":
            let turn = params["turn"] as? JSON ?? [:]
            if turn["status"] as? String == "completed" { return [.finish(.success(lastMessage))] }
            return [.finish(.failure(.failed((turn["error"] as? JSON)?["message"] as? String ?? "Codex dừng giữa chừng.")))]
        default:
            return []
        }
    }

    mutating func reply(to request: PermissionRequest, allowed: Bool) -> Data {
        .line(["id": requestIDs.removeValue(forKey: request.id) ?? request.id, "result": ["decision": allowed ? "accept" : "decline"]])
    }

    // MARK: - Khởi động

    private func response(_ message: JSON) -> [SessionAction] {
        if let error = message["error"] as? JSON {
            return [.finish(.failure(.failed(error["message"] as? String ?? "")))]
        }
        switch message["id"] as? Int {
        case CallID.initialize:
            return [
                .send(.line(["method": "initialized"])),
                .send(.line(["id": CallID.thread, "method": "thread/start", "params": [
                    "cwd": root.path, "approvalPolicy": "on-request",
                    "ephemeral": true, // Không thêm phiên vào danh sách của app Codex.
                    "sandbox": access == .autoEdit ? "workspace-write" : "read-only",
                    "developerInstructions": Self.approvalGuide,
                ]])),
            ]
        case CallID.thread:
            guard let id = ((message["result"] as? JSON)?["thread"] as? JSON)?["id"] as? String else {
                return [.finish(.failure(.failed("Codex không tạo được phiên làm việc.")))]
            }
            return [.send(.line(["id": CallID.turn, "method": "turn/start",
                                 "params": ["threadId": id, "input": [["type": "text", "text": prompt]]]]))]
        default:
            return []
        }
    }

    // MARK: - Hỏi quyền

    private mutating func request(_ method: String, id: Any, params: JSON) -> [SessionAction] {
        let key = "\(id)"
        let reason = params["reason"] as? String
        switch method {
        case "item/commandExecution/requestApproval":
            requestIDs[key] = id
            return [.ask(PermissionRequest(id: key, kind: .command, detail: Self.fullCommand(params), reason: reason))]
        case "item/fileChange/requestApproval":
            requestIDs[key] = id
            let changes = changes[params["itemId"] as? String ?? ""] ?? []
            let paths = changes.compactMap { $0["path"] as? String }.map { ProjectPath($0, root: root) }
            return [.ask(PermissionRequest(
                id: key, kind: .edit, detail: paths.map(\.display).joined(separator: ", "), reason: reason,
                preview: Self.preview(changes),
                // Không biết sửa file nào thì coi như ngoài dự án, để luôn phải hỏi.
                isOutsideProject: paths.isEmpty || paths.contains(where: \.isOutside)
            ))]
        case "item/permissions/requestApproval":
            return [.send(.line(["id": id, "result": ["permissions": JSON()]]))] // Không cấp thêm quyền.
        default:
            return [.send(.line(["id": id, "error": ["code": -32601, "message": "Team Desk không hỗ trợ yêu cầu này"]]))]
        }
    }

    /// Người dùng phải thấy trọn câu lệnh. Codex chỉ đưa nguyên văn trong `commandActions` khi
    /// loại là `unknown`; các loại khác là bản tóm tắt, nên dùng câu lệnh gốc.
    private static func fullCommand(_ params: JSON) -> String {
        let actions = params["commandActions"] as? [JSON] ?? []
        if actions.count == 1, actions[0]["type"] as? String == "unknown", let command = actions[0]["command"] as? String { return command }
        return unwrapShell(params["command"] as? String ?? "")
    }

    private static func preview(_ changes: [JSON]) -> [DiffLine] {
        LineDiff.renumbered(changes.flatMap { change -> [DiffLine] in
            let diff = change["diff"] as? String ?? ""
            switch (change["kind"] as? JSON)?["type"] as? String {
            case "add": return LineDiff.compute(old: Data(), new: Data(diff.utf8))
            case "delete": return LineDiff.compute(old: Data(diff.utf8), new: Data())
            default: return LineDiff.parse(unified: diff)
            }
        })
    }

    // MARK: - Tiến trình

    private mutating func item(_ item: JSON, completed: Bool) -> [AgentEvent] {
        guard let id = item["id"] as? String else { return [] }
        let kind: AgentStep.Kind, detail: String
        switch item["type"] as? String {
        case "agentMessage":
            (kind, detail) = (.message, item["text"] as? String ?? "")
            if completed, !detail.isEmpty { lastMessage = detail }
        case "commandExecution":
            (kind, detail) = (.command, Self.unwrapShell(item["command"] as? String ?? ""))
        case "fileChange":
            let changes = item["changes"] as? [JSON] ?? []
            self.changes[id] = completed ? nil : changes
            (kind, detail) = (.edit, changes.compactMap { $0["path"] as? String }.map { ProjectPath($0, root: root).display }.joined(separator: ", "))
        case "webSearch":
            (kind, detail) = (.search, item["query"] as? String ?? "")
        case "reasoning", "userMessage", nil:
            return []
        case let other?:
            (kind, detail) = (.other, other)
        }
        guard !detail.isEmpty else { return [] }
        let failed = ["failed", "declined"].contains(item["status"] as? String) || (item["exitCode"] as? Int ?? 0) != 0
        return [.step(AgentStep(id: id, kind: kind, detail: detail, status: !completed ? .running : failed ? .failed : .done))]
    }

    /// `/bin/zsh -lc "ls -la"` → `ls -la`
    static func unwrapShell(_ command: String) -> String {
        guard let match = command.wholeMatch(of: /(?s)\/bin\/(?:zsh|bash|sh) -lc (.+)/) else { return command }
        let inner = match.1
        guard inner.count >= 2, let quote = inner.first, quote == inner.last, quote == "\"" || quote == "'" else { return String(inner) }
        return String(inner.dropFirst().dropLast())
    }
}
