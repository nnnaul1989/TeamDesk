import Foundation
import Observation
import TeamDeskCore

/// Các mẫu người dùng đã lưu, xếp theo tên. Tên không trùng nhau (không phân biệt hoa thường).
@MainActor
@Observable
public final class TemplateLibraryModel {
    public private(set) var templates: [WorkflowTemplate] = []
    @ObservationIgnored private(set) var loadProblem: String?
    @ObservationIgnored private let store: any TemplateStoring

    init(store: any TemplateStoring) {
        self.store = store
        do {
            templates = try store.loadTemplates()
        } catch {
            loadProblem = error.localizedDescription
        }
    }

    func existing(named name: String) -> WorkflowTemplate? {
        templates.first { $0.name.localizedCaseInsensitiveCompare(Self.clean(name)) == .orderedSame }
    }

    /// Ghi đè mẫu cùng tên nếu có. Giao diện phải báo trước cho người dùng.
    func save(name: String, stages: [HandoffStage]) throws {
        let name = Self.clean(name)
        guard !name.isEmpty else { return }
        let old = existing(named: name)
        let template = WorkflowTemplate(id: old?.id ?? UUID(), name: name, stages: stages)
        try commit(templates.filter { $0.id != template.id } + [template])
    }

    func delete(_ template: WorkflowTemplate) throws {
        try commit(templates.filter { $0.id != template.id })
    }

    /// Chỉ đổi danh sách trên màn hình khi đã lưu được.
    private func commit(_ updated: [WorkflowTemplate]) throws {
        let sorted = updated.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        try store.saveTemplates(sorted)
        templates = sorted
    }

    private static func clean(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
