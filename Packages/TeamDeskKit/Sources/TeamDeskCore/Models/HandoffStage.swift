import Foundation

public struct HandoffStage: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var detail: String
    public var agentID: String
    /// Có thể chứa `{{id}}` và `{{id.agent}}`; xem `PromptRenderer`.
    public var promptTemplate: String
    /// Tự cho phép sửa file khi chạy từ Team Desk. Trống nghĩa là hỏi từng lần.
    private var allowsEditing: Bool?
    /// Người dùng đã tắt việc tự kèm kết quả chặng liền trước. Trống nghĩa là vẫn kèm.
    private var omitsPrevious: Bool?
    public private(set) var progress: Progress

    /// Góp ý từ một chặng sau, chờ đưa vào lần chạy kế tiếp của chặng này.
    public struct Feedback: Codable, Equatable, Sendable {
        public let sourceID: String
        public let sourceTitle: String
        public let text: String
    }

    /// Phần sinh ra khi chạy luồng, tách khỏi nội dung mà người dùng soạn.
    /// Các trường thêm sau bản 1.1 đều tùy chọn để đọc được dữ liệu cũ.
    public struct Progress: Equatable, Sendable {
        public internal(set) var response = ""
        public internal(set) var isDone = false
        /// `true` khi câu trả lời được nhận tự động và chưa ai sửa tay.
        var isResponseAutomatic = false
        /// Kết quả mới về nhưng khung đang có chữ người dùng nhập.
        public internal(set) var pendingResponse: String?
        /// Đang chờ file kết quả ghi sau thời điểm này.
        public internal(set) var awaitingFileSince: Date?
        public internal(set) var feedback: Feedback?
        /// Lựa chọn của người dùng theo nội dung câu hỏi. Không xóa khi câu trả lời đổi:
        /// câu nào không còn được hỏi thì bị bỏ qua, câu được hỏi lại thì giữ lựa chọn cũ.
        var decisions: [String: String] = [:]
    }

    public init(
        id: String, title: String, detail: String, agentID: String,
        promptTemplate: String, response: String = "", isDone: Bool = false
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.agentID = agentID
        self.promptTemplate = promptTemplate
        progress = Progress(response: response, isDone: isDone)
    }

    public var allowsEditsWithoutAsking: Bool {
        get { allowsEditing ?? false }
        set { allowsEditing = newValue }
    }

    /// Không tự kèm kết quả chặng liền trước vào prompt, xem `WorkflowState.attachedPreviousStage`.
    public var omitsPreviousResult: Bool {
        get { omitsPrevious ?? false }
        set { omitsPrevious = newValue ? true : nil }
    }

    public var response: String { progress.response }
    public var isDone: Bool {
        get { progress.isDone }
        set {
            progress.isDone = newValue
            if newValue { progress.feedback = nil }
        }
    }

    // MARK: - Câu trả lời

    /// Người dùng gõ hoặc dán.
    public mutating func enterResponse(_ text: String) {
        guard text != progress.response else { return }
        progress.response = text
        progress.isResponseAutomatic = false
    }

    /// Kết quả tự về. Không ghi đè chữ người dùng đã nhập mà để chờ họ quyết định.
    public mutating func receiveResponse(_ text: String) {
        progress.feedback = nil // Agent đã trả lời góp ý này.
        if progress.response.isEmpty || progress.isResponseAutomatic {
            progress.response = text
            progress.isResponseAutomatic = true
            progress.pendingResponse = nil
        } else if text != progress.response {
            progress.pendingResponse = text
        }
    }

    public mutating func resolvePendingResponse(accept: Bool) {
        if accept, let text = progress.pendingResponse {
            progress.response = text
            progress.isResponseAutomatic = true
        }
        progress.pendingResponse = nil
    }

    mutating func receiveFeedback(from source: HandoffStage) {
        progress.feedback = Feedback(sourceID: source.id, sourceTitle: source.title, text: source.handoffText)
    }

    /// Làm tiếp chính chặng này theo lựa chọn của người dùng. Lưu như một góp ý từ chính nó
    /// để được bỏ đúng lúc như góp ý: có kết quả mới, hoàn tất chặng hoặc người dùng bỏ.
    mutating func followUpOnDecisions() {
        progress.feedback = Feedback(sourceID: id, sourceTitle: title, text: decisionSummary)
    }

    public var isFollowingUpOnDecisions: Bool { progress.feedback?.sourceID == id }

    public mutating func discardFeedback() { progress.feedback = nil }

    /// Chặng đã xong và có câu trả lời thì không nhận thêm, vì chặng sau có thể đã dùng câu trả lời đó.
    public var isAwaitingFile: Bool {
        progress.awaitingFileSince != nil && (!isDone || response.isEmpty)
    }

    public mutating func awaitFile(since date: Date?) {
        progress.awaitingFileSince = date
    }

    // MARK: - Lựa chọn của người dùng

    public var questions: [DecisionQuestion] { DecisionQuestion.parse(response) }
    public var unansweredQuestions: [DecisionQuestion] { questions.filter { decision(for: $0) == nil } }

    public func decision(for question: DecisionQuestion) -> String? {
        progress.decisions[question.id].flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
    }

    public mutating func decide(_ answer: String, for question: DecisionQuestion) {
        progress.decisions[question.id] = answer
    }

    /// Câu trả lời kèm lựa chọn của người dùng, để giao cho chặng khác.
    public var handoffText: String {
        let summary = decisionSummary
        return summary.isEmpty ? response : response + "\n\n## Quyết định của người dùng\n" + summary
    }

    var decisionSummary: String {
        questions
            .map { "- \($0.title) → \(decision(for: $0) ?? "Chưa quyết định. Đừng tự chọn thay người dùng.")" }
            .joined(separator: "\n")
    }

    /// Biến lấy `handoffText` của chặng này trong prompt, xem `PromptRenderer`.
    var resultVariable: String { "{{\(id)}}" }

    // MARK: - Tiến độ

    /// Cùng nội dung nhưng chưa có kết quả.
    var blank: HandoffStage {
        var copy = self
        copy.progress = Progress()
        return copy
    }

    func withProgress(of other: HandoffStage) -> HandoffStage {
        var copy = self
        copy.progress = other.progress
        return copy
    }

    // MARK: - Dùng chung giữa các máy

    /// Bỏ những gì chỉ có nghĩa trên máy này, xem `SharedWorkflow`.
    var sharedCopy: HandoffStage {
        var copy = self
        // Quyền sửa file do người dùng máy nào thì máy đó tự bật; file dùng chung không được cấp thay.
        copy.allowsEditing = nil
        copy.progress.awaitingFileSince = nil
        copy.progress.pendingResponse = nil
        return copy
    }

    /// Bản từ máy khác, giữ lại phần riêng của máy này.
    func keepingLocalFields(of local: HandoffStage) -> HandoffStage {
        var copy = self
        copy.allowsEditing = local.allowsEditing
        copy.progress.awaitingFileSince = local.progress.awaitingFileSince
        // Kết quả đang chờ duyệt không còn ý nghĩa nếu bên kia đã có đúng câu trả lời đó.
        copy.progress.pendingResponse = local.progress.pendingResponse == response ? nil : local.progress.pendingResponse
        return copy
    }
}

extension HandoffStage {
    private enum CodingKeys: String, CodingKey {
        case id, title, detail, agentID, promptTemplate, allowsEditing, omitsPrevious
        case response, isDone, isResponseAutomatic, pendingResponse, awaitingFileSince, feedback, decisions
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        detail = try values.decode(String.self, forKey: .detail)
        agentID = try values.decode(String.self, forKey: .agentID)
        promptTemplate = try values.decode(String.self, forKey: .promptTemplate)
        allowsEditing = try values.decodeIfPresent(Bool.self, forKey: .allowsEditing)
        omitsPrevious = try values.decodeIfPresent(Bool.self, forKey: .omitsPrevious)
        progress = Progress(
            response: try values.decode(String.self, forKey: .response),
            isDone: try values.decode(Bool.self, forKey: .isDone),
            isResponseAutomatic: try values.decodeIfPresent(Bool.self, forKey: .isResponseAutomatic) ?? false,
            pendingResponse: try values.decodeIfPresent(String.self, forKey: .pendingResponse),
            awaitingFileSince: try values.decodeIfPresent(Date.self, forKey: .awaitingFileSince),
            feedback: try values.decodeIfPresent(Feedback.self, forKey: .feedback),
            decisions: try values.decodeIfPresent([String: String].self, forKey: .decisions) ?? [:]
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(title, forKey: .title)
        try values.encode(detail, forKey: .detail)
        try values.encode(agentID, forKey: .agentID)
        try values.encode(promptTemplate, forKey: .promptTemplate)
        try values.encodeIfPresent(allowsEditing, forKey: .allowsEditing)
        try values.encodeIfPresent(omitsPrevious, forKey: .omitsPrevious)
        try values.encode(progress.response, forKey: .response)
        try values.encode(progress.isDone, forKey: .isDone)
        try values.encode(progress.isResponseAutomatic, forKey: .isResponseAutomatic)
        try values.encodeIfPresent(progress.pendingResponse, forKey: .pendingResponse)
        try values.encodeIfPresent(progress.awaitingFileSince, forKey: .awaitingFileSince)
        try values.encodeIfPresent(progress.feedback, forKey: .feedback)
        if !progress.decisions.isEmpty { try values.encode(progress.decisions, forKey: .decisions) }
    }
}
