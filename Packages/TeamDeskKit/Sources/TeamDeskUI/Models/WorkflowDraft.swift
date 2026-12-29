import Foundation
import TeamDeskCore

/// Bản nháp trong màn hình sửa luồng; chỉ áp dụng khi người dùng bấm Lưu.
struct WorkflowDraft: Equatable {
    private(set) var stages: [HandoffStage]
    var selectedID: String

    init(state: WorkflowState) {
        stages = state.stages
        selectedID = state.activeStageID
    }

    private var index: Int { stages.firstIndex { $0.id == selectedID } ?? 0 }

    var selected: HandoffStage {
        get { stages[index] }
        set { stages[index] = newValue }
    }

    /// Các chặng đứng trước, có thể lấy kết quả làm đầu vào.
    var sources: [HandoffStage] { Array(stages[..<index]) }
    var canDelete: Bool { stages.count > 1 }
    var unknownVariables: [String] { PromptRenderer.unknownVariables(in: selected.promptTemplate, stages: stages) }

    var problem: String? {
        stages.contains { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ? "Mỗi chặng cần có tên." : nil
    }

    func canMove(by offset: Int) -> Bool { stages.indices.contains(index + offset) }

    mutating func move(by offset: Int) {
        guard canMove(by: offset) else { return }
        stages.swapAt(index, index + offset)
    }

    /// Thêm ngay sau chặng đang chọn.
    mutating func add() {
        let stage = HandoffStage.new(agentID: selected.agentID, avoiding: stages)
        stages.insert(stage, at: index + 1)
        selectedID = stage.id
    }

    mutating func deleteSelected() {
        guard canDelete else { return }
        let removed = index
        stages.remove(at: removed)
        selectedID = stages[min(removed, stages.count - 1)].id
    }
}
