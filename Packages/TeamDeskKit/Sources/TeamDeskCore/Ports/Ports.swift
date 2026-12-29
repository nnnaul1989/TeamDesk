import Foundation

// Các interface mà phần còn lại của app gọi vào. Đổi thư viện hay cách làm bên dưới
// thì viết implementation mới trong TeamDeskPlatform và đổi một dòng trong TeamDeskApp.swift.

@MainActor
public protocol WorkflowStoring {
    /// `nil` khi chưa từng lưu. Ném lỗi khi dữ liệu có nhưng không đọc được.
    func load() throws -> WorkflowState?
    func save(_ state: WorkflowState) throws
}

@MainActor
public protocol TemplateStoring {
    /// Ném lỗi khi dữ liệu có nhưng không đọc được.
    func loadTemplates() throws -> [WorkflowTemplate]
    func saveTemplates(_ templates: [WorkflowTemplate]) throws
}

@MainActor
public protocol AgentLaunching {
    func launch(_ agent: Agent) async throws
}

@MainActor
public protocol ClipboardWriting {
    func copy(_ text: String)
}

@MainActor
public protocol FileOpening {
    func openFolder(_ url: URL)
    func revealInFinder(_ url: URL)
    /// Mở để đọc/sửa, không bao giờ chạy file.
    func openInEditor(_ url: URL) async throws
}

public struct ReceivedResult: Equatable, Sendable {
    public let text: String
    public let modified: Date

    public init(text: String, modified: Date) {
        self.text = text
        self.modified = modified
    }
}

/// Nhận câu trả lời mà agent để lại, xem `ResultFile`.
public protocol ResultReceiving: Sendable {
    /// `nil` khi chưa có kết quả hoàn chỉnh nào mới hơn `date`.
    func result(stageID: String, root: URL, after date: Date) async -> ReceivedResult?
}

public enum AgentAccess: Sendable {
    /// Hỏi trước mỗi lần sửa file.
    case ask
    /// Tự sửa file trong dự án; những việc khác vẫn hỏi.
    case autoEdit
}

/// Chạy agent không cần mở app của nó. Hủy `Task` thì agent phải dừng.
public protocol AgentRunning: Sendable {
    func supports(_ agent: Agent) -> Bool
    /// `onEvent` được gọi lần lượt trong lúc chạy, từ luồng bất kỳ. Trả về câu trả lời cuối cùng.
    /// Agent dừng chờ cho tới khi `onPermission` trả lời.
    func run(
        _ agent: Agent, prompt: String, in root: URL, access: AgentAccess,
        onEvent: @escaping @Sendable (AgentEvent) -> Void,
        onPermission: @escaping @Sendable (PermissionRequest) async -> PermissionDecision
    ) async throws -> String
}

/// Biết file nào đã đổi kể từ khi một chặng được giao.
public protocol ChangeTracking: Sendable {
    /// Ghi lại hiện trạng thư mục, thay mốc cũ của chặng nếu có.
    func captureBaseline(stageID: String, root: URL) async throws
    func hasBaseline(stageID: String, root: URL) async -> Bool
    /// `nil` khi chặng chưa có mốc cho thư mục này.
    func changes(stageID: String, root: URL) async throws -> ChangeSet?
    func diff(for change: FileChange, stageID: String, root: URL) async throws -> FileDiff
    /// Khôi phục các file về mốc; file được thêm sau mốc thì chuyển vào Thùng rác.
    /// Trả về đường dẫn thất bại; vẫn xử lý các file còn lại.
    func restore(_ changes: [FileChange], stageID: String, root: URL) async -> [String]
    func unrestorablePaths(_ changes: [FileChange], stageID: String, root: URL) async -> [String]
    /// Xóa các mốc, trừ mốc của `stageIDs` trong thư mục `root`.
    /// Có `olderThan` thì chỉ xóa mốc đặt trước thời điểm đó.
    func pruneSnapshots(keeping stageIDs: [String], root: URL?, olderThan: Date?) async throws
    func snapshotStorageSize() async -> Int64
}

/// Đọc và ghi luồng dùng chung trong thư mục dự án, xem `SharedWorkflow`.
public protocol SharedWorkflowSyncing: Sendable {
    /// `nil` khi thư mục chưa có file. Ném lỗi khi file có nhưng không đọc được
    /// (ví dụ còn dấu xung đột của Git); khi đó không được ghi đè.
    func read(root: URL) async throws -> SharedWorkflow?
    func write(_ workflow: SharedWorkflow, root: URL) async throws
}
