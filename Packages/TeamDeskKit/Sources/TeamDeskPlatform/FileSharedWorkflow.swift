import Foundation
import TeamDeskCore

/// Luồng dùng chung nằm trong `handoff/teamdesk/workflow.json` của thư mục dự án.
/// JSON được xếp khóa và xuống dòng cố định để Git so sánh và tự gộp theo từng dòng.
public actor FileSharedWorkflow: SharedWorkflowSyncing {
    public enum FileError: LocalizedError {
        case notRegularFile
        case tooLarge
        case unreadable(String)

        public var errorDescription: String? {
            switch self {
            case .notRegularFile: "\(SharedWorkflow.relativePath) không phải file thường."
            case .tooLarge: "\(SharedWorkflow.relativePath) lớn hơn 5 MB."
            case .unreadable(let reason):
                "Không đọc được \(SharedWorkflow.relativePath), có thể do còn xung đột Git chưa giải quyết. Team Desk tạm ngừng đồng bộ và không ghi đè file này. \(reason)"
            }
        }
    }

    private let maximumBytes = 5_000_000

    public init() {}

    public func read(root: URL) throws -> SharedWorkflow? {
        let url = root.appending(path: SharedWorkflow.relativePath)
        // attributesOfItem không đi theo symlink, nên chỉ nhận file thật.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw FileError.notRegularFile }
        guard let size = attributes[.size] as? Int, size <= maximumBytes else { throw FileError.tooLarge }
        do {
            return try JSONDecoder().decode(SharedWorkflow.self, from: Data(contentsOf: url))
        } catch let error as SharedWorkflow.FormatError {
            throw error
        } catch {
            throw FileError.unreadable(error.localizedDescription)
        }
    }

    public func write(_ workflow: SharedWorkflow, root: URL) throws {
        let url = root.appending(path: SharedWorkflow.relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(workflow)
        data.append(0x0A) // Dòng cuối có xuống dòng cho Git.
        // Ghi qua file tạm để máy khác không đọc phải file ghi dở.
        try data.write(to: url, options: .atomic)
    }
}
