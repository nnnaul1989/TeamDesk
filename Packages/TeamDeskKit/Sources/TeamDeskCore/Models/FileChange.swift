import Foundation

public struct FileChange: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case added, modified, deleted
    }

    /// Đường dẫn tương đối so với thư mục dự án.
    public let path: String
    public let kind: Kind
    public var id: String { path }

    public init(path: String, kind: Kind) {
        self.path = path
        self.kind = kind
    }
}

public struct ChangeSet: Equatable, Sendable {
    /// Thời điểm đặt mốc so sánh.
    public let baselineDate: Date
    public let changes: [FileChange]

    public init(baselineDate: Date, changes: [FileChange]) {
        self.baselineDate = baselineDate
        self.changes = changes
    }
}

public enum FileDiff: Equatable, Sendable {
    case lines([DiffLine])
    /// Không hiển thị được nội dung; kèm lý do cho người dùng.
    case unavailable(String)
}

public struct DiffLine: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable {
        case context, added, removed
        /// Đoạn không đổi được thu gọn.
        case gap
    }

    public let id: Int
    public let kind: Kind
    public let text: String
    public let oldNumber: Int?
    public let newNumber: Int?

    public init(id: Int, kind: Kind, text: String, oldNumber: Int?, newNumber: Int?) {
        self.id = id
        self.kind = kind
        self.text = text
        self.oldNumber = oldNumber
        self.newNumber = newNumber
    }
}
