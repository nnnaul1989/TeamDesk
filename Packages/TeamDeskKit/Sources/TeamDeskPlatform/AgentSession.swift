import Foundation
import TeamDeskCore

typealias JSON = [String: Any]

/// Cách nói chuyện với một CLI qua stdin/stdout, mỗi dòng một JSON.
/// Chỉ dịch giao thức; việc chạy tiến trình nằm ở `CommandLineAgentRunner`.
protocol AgentSession {
    var arguments: [String] { get }
    /// Các dòng gửi ngay khi tiến trình khởi động.
    mutating func start() -> [Data]
    mutating func receive(_ line: Data) -> [SessionAction]
    mutating func reply(to request: PermissionRequest, allowed: Bool) -> Data
}

enum SessionAction {
    case event(AgentEvent)
    case send(Data)
    case ask(PermissionRequest)
    case finish(Result<String, CommandLineAgentRunner.RunError>)
}

extension Data {
    static func line(_ json: JSON) -> Data {
        ((try? JSONSerialization.data(withJSONObject: json)) ?? Data()) + [0x0A]
    }

    var json: JSON? { (try? JSONSerialization.jsonObject(with: self)) as? JSON }
}

/// Đường dẫn trong thông điệp của agent, viết gọn theo thư mục dự án.
struct ProjectPath {
    let display: String
    let isOutside: Bool

    init(_ path: String, root: URL) {
        let full = URL(filePath: path, relativeTo: root).standardizedFileURL.path
        for base in [root.standardizedFileURL.path, root.resolvingSymlinksInPath().path, "/private" + root.path] where full.hasPrefix(base + "/") {
            display = String(full.dropFirst(base.count + 1))
            isOutside = false
            return
        }
        display = full
        isOutside = true
    }
}
