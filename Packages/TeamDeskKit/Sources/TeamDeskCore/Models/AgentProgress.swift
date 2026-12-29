/// Một việc agent làm trong lúc chạy.
public struct AgentStep: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable {
        case message, read, search, edit, command, other
    }

    public enum Status: Sendable {
        case running, done, failed
        /// Lượt chạy kết thúc khi bước này chưa xong.
        case stopped
    }

    public let id: String
    public let kind: Kind
    /// Đường dẫn, lệnh, từ khóa tìm kiếm hoặc lời nhắn của agent.
    public let detail: String
    public var status: Status

    public init(id: String, kind: Kind, detail: String, status: Status) {
        self.id = id
        self.kind = kind
        self.detail = detail
        self.status = status
    }
}

public enum AgentEvent: Equatable, Sendable {
    /// Bước mới, hoặc bản cập nhật của bước cùng `id`.
    case step(AgentStep)
    case finished(id: String, failed: Bool)
}

public struct AgentLog: Equatable, Sendable {
    public static let maximumSteps = 500
    public private(set) var steps: [AgentStep] = []

    public init() {}

    public mutating func apply(_ event: AgentEvent) {
        switch event {
        case .step(let step):
            if let index = steps.lastIndex(where: { $0.id == step.id }) {
                steps[index] = step
            } else {
                steps.append(step)
                if steps.count > Self.maximumSteps { steps.removeFirst() }
            }
        case .finished(let id, let failed):
            guard let index = steps.lastIndex(where: { $0.id == id }) else { return }
            steps[index].status = failed ? .failed : .done
        }
    }

    /// Gọi khi lượt chạy kết thúc, để không còn bước nào quay mãi.
    public mutating func close() {
        for index in steps.indices where steps[index].status == .running { steps[index].status = .stopped }
    }
}
