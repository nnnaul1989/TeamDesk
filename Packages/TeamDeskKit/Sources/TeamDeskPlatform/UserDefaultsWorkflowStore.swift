import Foundation
import TeamDeskCore

@MainActor
public struct UserDefaultsWorkflowStore: WorkflowStoring {
    nonisolated static let stateKey = "teamdesk.workflow.v2"
    nonisolated static let unreadableKey = "teamdesk.workflow.unreadable"
    nonisolated static let legacyStagesKey = "teamdesk.stages"
    nonisolated static let legacyActiveKey = "teamdesk.active"

    public enum StoreError: LocalizedError {
        case unreadable
        public var errorDescription: String? {
            "Không đọc được dữ liệu đã lưu nên app mở bằng luồng mẫu. Bản cũ vẫn được giữ trong UserDefaults, khóa “\(UserDefaultsWorkflowStore.unreadableKey)”."
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() throws -> WorkflowState? {
        if let data = defaults.data(forKey: Self.stateKey) {
            return try decode(data) { try JSONDecoder().decode(WorkflowState.self, from: $0) }
        }
        return try loadLegacy()
    }

    public func save(_ state: WorkflowState) throws {
        defaults.set(try JSONEncoder().encode(state), forKey: Self.stateKey)
    }

    /// Cất dữ liệu hỏng sang khóa riêng trước khi báo lỗi, để lần lưu sau không ghi đè mất.
    private func decode(_ data: Data, using body: (Data) throws -> WorkflowState) throws -> WorkflowState {
        do {
            return try body(data)
        } catch {
            defaults.set(data, forKey: Self.unreadableKey)
            throw StoreError.unreadable
        }
    }

    // MARK: - Dữ liệu từ bản 1.0

    private struct LegacyStage: Decodable {
        let id, title, detail, agent, response, prompt: String
        let done: Bool

        var upgraded: HandoffStage {
            HandoffStage(
                id: id, title: title, detail: detail, agentID: agent.lowercased(),
                promptTemplate: prompt
                    .replacingOccurrences(of: "Phân tích Antigravity:\n{{analyze}}", with: "Phân tích từ {{analyze.agent}}:\n{{analyze}}")
                    .replacingOccurrences(of: "Review Claude:\n{{review}}", with: "Review từ {{review.agent}}:\n{{review}}"),
                response: response, isDone: done
            )
        }
    }

    private func loadLegacy() throws -> WorkflowState? {
        let activeID = defaults.string(forKey: Self.legacyActiveKey)
        guard let data = defaults.data(forKey: Self.legacyStagesKey) else {
            guard let activeID else { return nil }
            var state = WorkflowState.standard
            state.select(activeID)
            return state
        }
        return try decode(data) {
            try WorkflowState(stages: JSONDecoder().decode([LegacyStage].self, from: $0).map(\.upgraded), activeStageID: activeID)
        }
    }
}
