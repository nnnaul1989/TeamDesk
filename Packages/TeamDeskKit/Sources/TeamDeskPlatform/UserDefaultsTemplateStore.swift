import Foundation
import TeamDeskCore

@MainActor
public struct UserDefaultsTemplateStore: TemplateStoring {
    nonisolated static let key = "teamdesk.templates.v1"
    nonisolated static let unreadableKey = "teamdesk.templates.unreadable"

    public enum StoreError: LocalizedError {
        case unreadable
        public var errorDescription: String? {
            "Không đọc được các mẫu đã lưu. Bản cũ vẫn được giữ trong UserDefaults, khóa “\(UserDefaultsTemplateStore.unreadableKey)”."
        }
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadTemplates() throws -> [WorkflowTemplate] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        do {
            return try JSONDecoder().decode([WorkflowTemplate].self, from: data)
        } catch {
            // Cất bản hỏng trước, để lần lưu sau không ghi đè mất.
            defaults.set(data, forKey: Self.unreadableKey)
            throw StoreError.unreadable
        }
    }

    public func saveTemplates(_ templates: [WorkflowTemplate]) throws {
        defaults.set(try JSONEncoder().encode(templates), forKey: Self.key)
    }
}
