import Foundation

/// Toàn bộ trạng thái được lưu, cùng luật chuyển chặng. Thuần giá trị, không đụng UI hay ổ đĩa.
///
/// Luôn đúng: có ít nhất một chặng, id không trùng, `activeStageID` trỏ tới chặng có thật.
public struct WorkflowState: Equatable, Sendable {
    public enum ValidationError: Error {
        case noStages
        case duplicateStageIDs
    }

    public private(set) var stages: [HandoffStage]
    public private(set) var activeStageID: String
    public var projectPath: String?
    /// Đổi mỗi lần bắt đầu lại từ mẫu. `nil` với dữ liệu lưu trước khi có mẫu.
    public private(set) var runID: String?

    public init(stages: [HandoffStage], activeStageID: String? = nil, projectPath: String? = nil, runID: String? = nil) throws {
        guard let first = stages.first else { throw ValidationError.noStages }
        guard Set(stages.map(\.id)).count == stages.count else { throw ValidationError.duplicateStageIDs }
        self.stages = stages
        self.activeStageID = stages.first { $0.id == activeStageID }?.id ?? first.id
        self.projectPath = projectPath
        self.runID = runID
    }

    public var activeStage: HandoffStage { stages.first { $0.id == activeStageID } ?? stages[0] }
    public var completedCount: Int { stages.count(where: \.isDone) }

    public mutating func select(_ id: String) {
        guard stages.contains(where: { $0.id == id }) else { return }
        activeStageID = id
    }

    public mutating func updateStage(_ id: String, _ change: (inout HandoffStage) -> Void) {
        guard let index = stages.firstIndex(where: { $0.id == id }) else { return }
        change(&stages[index])
    }

    /// Thay các chặng sau khi sửa, giữ chặng đang chọn nếu còn.
    /// Tiến độ lấy từ hiện tại chứ không từ bản nháp, vì kết quả có thể về trong lúc đang sửa.
    public mutating func replaceStages(_ stages: [HandoffStage]) throws {
        let stages = stages.map { edited in
            self.stages.first { $0.id == edited.id }.map(edited.withProgress) ?? edited
        }
        self = try WorkflowState(stages: stages, activeStageID: activeStageID, projectPath: projectPath, runID: runID)
    }

    /// Bắt đầu lại từ mẫu, giữ thư mục dự án.
    public mutating func start(from template: WorkflowTemplate) throws {
        self = try WorkflowState(stages: template.stages.map(\.blank), projectPath: projectPath, runID: UUID().uuidString)
    }

    /// Khóa của mốc theo dõi file, riêng cho từng lượt chạy để lượt mới không dùng nhầm mốc cũ.
    public func trackingID(for stageID: String) -> String {
        runID.map { "\($0)/\(stageID)" } ?? stageID
    }

    /// Các chặng đứng trước chặng đang chọn, gần nhất trước.
    public var feedbackTargets: [HandoffStage] { stages.prefix { $0.id != activeStageID }.reversed() }

    /// Gửi câu trả lời của chặng đang chọn về một chặng trước để làm lại, rồi chuyển tới chặng đó.
    /// Các chặng từ đó tới chặng đang chọn được mở lại, vì kết quả của chúng sẽ cũ đi.
    public mutating func sendFeedback(to targetID: String) {
        guard let source = stages.firstIndex(where: { $0.id == activeStageID }),
              let target = stages[..<source].firstIndex(where: { $0.id == targetID }),
              !stages[source].response.isEmpty else { return }
        for index in target...source { stages[index].isDone = false }
        stages[target].receiveFeedback(from: stages[source])
        activeStageID = targetID
    }

    /// Hoàn tất chặng hiện tại rồi chuyển tới chặng chưa xong kế tiếp (hết thì vòng về đầu),
    /// hoặc mở lại nếu chặng đã xong.
    public mutating func toggleActiveStageDone() {
        guard let index = stages.firstIndex(where: { $0.id == activeStageID }) else { return }
        stages[index].isDone.toggle()
        guard stages[index].isDone else { return }
        let upcoming = stages[(index + 1)...] + stages[..<index]
        if let next = upcoming.first(where: { !$0.isDone }) { activeStageID = next.id }
    }
}

extension WorkflowState: Codable {
    private enum CodingKeys: String, CodingKey {
        case stages, activeStageID, projectPath, runID
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            stages: values.decode([HandoffStage].self, forKey: .stages),
            activeStageID: values.decodeIfPresent(String.self, forKey: .activeStageID),
            projectPath: values.decodeIfPresent(String.self, forKey: .projectPath),
            runID: values.decodeIfPresent(String.self, forKey: .runID)
        )
    }
}
