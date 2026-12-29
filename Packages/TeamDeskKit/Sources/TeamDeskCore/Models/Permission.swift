/// Việc agent muốn làm nhưng cần người dùng đồng ý.
public struct PermissionRequest: Identifiable, Equatable, Sendable {
    public enum Kind: Hashable, Sendable {
        case edit, command, other
    }

    public let id: String
    public let kind: Kind
    /// Đường dẫn file, câu lệnh hoặc tên công cụ.
    public let detail: String
    public let reason: String?
    /// Nội dung sẽ đổi, khi agent cho biết.
    public let preview: [DiffLine]
    public let isOutsideProject: Bool

    public init(id: String, kind: Kind, detail: String, reason: String? = nil, preview: [DiffLine] = [], isOutsideProject: Bool = false) {
        self.id = id
        self.kind = kind
        self.detail = detail
        self.reason = reason
        self.preview = preview
        self.isOutsideProject = isOutsideProject
    }
}

public enum PermissionDecision: Sendable {
    case allow
    /// Cho phép và không hỏi lại việc tương tự trong lượt chạy này, xem `PermissionMemory`.
    case allowSimilar
    case deny
}

/// Những gì người dùng đã cho phép trong một lượt chạy.
/// Sửa file: mọi file trong dự án. Câu lệnh: chỉ đúng câu lệnh đó.
public struct PermissionMemory: Equatable, Sendable {
    private var allowsEdits = false
    private var commands: Set<String> = []

    public init() {}

    public static func canRemember(_ request: PermissionRequest) -> Bool {
        switch request.kind {
        case .edit: !request.isOutsideProject
        case .command: true
        case .other: false
        }
    }

    public func allows(_ request: PermissionRequest) -> Bool {
        guard Self.canRemember(request) else { return false }
        return request.kind == .edit ? allowsEdits : commands.contains(request.detail)
    }

    public mutating func remember(_ request: PermissionRequest) {
        guard Self.canRemember(request) else { return }
        if request.kind == .edit { allowsEdits = true } else { commands.insert(request.detail) }
    }
}
