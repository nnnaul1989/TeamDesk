/// Điền biến vào prompt mẫu:
/// - `{{id}}`: kết quả bàn giao của chặng `id`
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

    public func render(_ stage: HandoffStage, in state: WorkflowState) -> String {
        stage.promptTemplate.replacing(Self.variable) { match in
            guard let source = state.stages.first(where: { $0.id == match.1 }) else { return String(match.0) }
            if match.2 != nil { return catalog.name(for: source.agentID) }
            return source.response.isEmpty ? Self.missingResponse : source.response
        }
    }
}
