import Foundation

/// Bộ chặng dùng lại được cho nhiều dự án. Không chứa câu trả lời hay trạng thái hoàn tất.
public struct WorkflowTemplate: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let stages: [HandoffStage]

    public init(id: UUID = UUID(), name: String, stages: [HandoffStage]) {
        self.id = id
        self.name = name
        self.stages = stages.map(\.blank)
    }
}

extension HandoffStage {
    /// Chặng trống mới. Id có phần ngẫu nhiên để không trùng với chặng từng bị xóa.
    public static func new(agentID: String, avoiding existing: [HandoffStage]) -> HandoffStage {
        var id: String
        repeat {
            id = "chang-" + String((0..<4).map { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement()! })
        } while existing.contains { $0.id == id }
        return HandoffStage(id: id, title: "Chặng mới", detail: "", agentID: agentID, promptTemplate: "")
    }
}
