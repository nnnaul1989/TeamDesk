/// Điền biến vào prompt mẫu:
/// - `{{id}}`: kết quả bàn giao của chặng `id`, kèm lựa chọn của người dùng
/// - `{{id.agent}}`: tên app đang phụ trách chặng đó
///
/// Thay trong một lượt, nên `{{...}}` nằm trong câu trả lời của agent được giữ nguyên văn.
public struct PromptRenderer: Sendable {
    public static let missingResponse = "(Chưa có bàn giao ở chặng trước)"
    /// Tính mới mỗi lần vì `Regex` không `Sendable`.
    private static var variable: Regex<(Substring, Substring, Substring?)> { /\{\{([A-Za-z0-9_\-]+)(\.agent)?\}\}/ }
    private let catalog: AgentCatalog

    public init(catalog: AgentCatalog) {
        self.catalog = catalog
    }

    /// Các biến trong prompt không khớp chặng nào, ví dụ vì chặng đó đã bị xóa.
    public static func unknownVariables(in template: String, stages: [HandoffStage]) -> [String] {
        var seen = Set<String>()
        return template.matches(of: variable)
            .filter { match in !stages.contains { $0.id == match.1 } }
            .map { String($0.0) }
            .filter { seen.insert($0).inserted }
    }

    /// Các chặng có biến kết quả trong prompt nhưng hiện chưa có câu trả lời.
    public static func missingResponses(in template: String, stages: [HandoffStage]) -> [HandoffStage] {
        var seen = Set<String>()
        return template.matches(of: variable)
            .filter { $0.2 == nil }
            .compactMap { match -> HandoffStage? in
                let id = String(match.1)
                guard seen.insert(id).inserted,
                      let source = stages.first(where: { $0.id == id }), source.response.isEmpty else { return nil }
                return source
            }
    }

    public func render(_ stage: HandoffStage, in state: WorkflowState) -> String {
        stage.promptTemplate.replacing(Self.variable) { match in
            guard let source = state.stages.first(where: { $0.id == match.1 }) else { return String(match.0) }
            if match.2 != nil { return catalog.name(for: source.agentID) }
            return source.response.isEmpty ? Self.missingResponse : source.handoffText
        } + feedbackSection(for: stage)
    }

    /// Kèm cả câu trả lời trước, vì mỗi lần chạy agent không nhớ lần trước.
    private func feedbackSection(for stage: HandoffStage) -> String {
        guard let feedback = stage.progress.feedback,
              // Prompt đã tự chèn kết quả của chặng góp ý thì không lặp lại.
              !stage.promptTemplate.contains("{{\(feedback.sourceID)}}") else { return "" }
        let previous = stage.response.isEmpty ? "" : "\n\n# Câu trả lời lần trước của bạn\n\(stage.handoffText)"
        return """


        # Đây là lần làm lại theo góp ý
        Việc ở trên đã được làm một lần. Chỉ sửa những điểm được góp ý dưới đây, không làm lại từ đầu. \
        Góp ý nào không đúng thì nêu lý do thay vì làm theo.

        ## Góp ý từ chặng “\(feedback.sourceTitle)”
        \(feedback.text)
        """ + previous
    }
}
