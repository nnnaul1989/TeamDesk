import Foundation

/// Phần luồng dùng chung giữa các máy qua thư mục dự án (Git hoặc thư mục đồng bộ).
/// Mỗi máy tự chạy agent; file này chỉ mang chặng, prompt và kết quả.
///
/// Không gồm những gì riêng của từng máy: quyền tự sửa file, chặng đang chọn, đường dẫn dự án,
/// thời điểm chờ file kết quả và kết quả đang chờ người dùng duyệt.
/// Không có thời điểm hay tên máy để hai máy sửa hai chặng khác nhau thì Git vẫn tự gộp được.
public struct SharedWorkflow: Equatable, Sendable {
    /// Tăng khi đổi cấu trúc file theo cách bản cũ không đọc được.
    public static let currentVersion = 1
    public static let relativePath = "\(ResultFile.directory)/workflow.json"

    public enum FormatError: LocalizedError {
        case newerVersion(Int)
        public var errorDescription: String? {
            switch self {
            case .newerVersion(let version):
                "File luồng dùng chung do bản Team Desk mới hơn tạo (định dạng \(version)). Hãy cập nhật app."
            }
        }
    }

    public let runID: String?
    public let stages: [HandoffStage]

    public init(runID: String?, stages: [HandoffStage]) {
        self.runID = runID
        self.stages = stages.map(\.sharedCopy)
    }
}

extension SharedWorkflow: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, runID, stages
    }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let version = try values.decodeIfPresent(Int.self, forKey: .version) ?? 1
        guard version <= Self.currentVersion else { throw FormatError.newerVersion(version) }
        self.init(
            runID: try values.decodeIfPresent(String.self, forKey: .runID),
            stages: try values.decode([HandoffStage].self, forKey: .stages)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(Self.currentVersion, forKey: .version)
        try values.encodeIfPresent(runID, forKey: .runID)
        try values.encode(stages, forKey: .stages)
    }
}

/// Trạng thái dùng chung của máy này, lưu cùng `WorkflowState`.
public struct SharingState: Codable, Equatable, Sendable {
    /// Nội dung file ở lần đồng bộ gần nhất, làm gốc để biết bên nào đã đổi gì.
    /// `nil` khi chưa đồng bộ lần nào với thư mục hiện tại.
    public var base: SharedWorkflow?

    public init(base: SharedWorkflow? = nil) {
        self.base = base
    }
}

/// Gộp ba chiều giữa máy này, file trong thư mục dự án và lần đồng bộ gần nhất.
/// Bên nào đổi thì lấy bên đó; cả hai cùng đổi một chặng thành khác nhau là xung đột.
public struct SharedMerge: Equatable, Sendable {
    /// Tên các mục xung đột, để hỏi người dùng. Rỗng nghĩa là gộp được tự động.
    public let conflicts: [String]
    /// Kết quả khi xung đột thì giữ bản của máy này.
    public let keepingLocal: SharedWorkflow
    /// Kết quả khi xung đột thì lấy bản trong thư mục.
    public let takingRemote: SharedWorkflow

    public init(local: SharedWorkflow, base: SharedWorkflow?, remote: SharedWorkflow) {
        func whole(_ conflict: String?) -> SharedMerge.Parts {
            Parts(conflicts: conflict.map { [$0] } ?? [], keepingLocal: local, takingRemote: remote)
        }
        let parts: Parts
        if local == remote {
            parts = whole(nil)
        } else if let base, base.runID == local.runID, base.runID == remote.runID {
            parts = Self.mergeStages(local: local, base: base, remote: remote)
        } else if let base, local == base {
            parts = Parts(conflicts: [], keepingLocal: remote, takingRemote: remote)
        } else if let base, remote == base {
            parts = Parts(conflicts: [], keepingLocal: local, takingRemote: local)
        } else if base == nil {
            parts = whole("Luồng trong thư mục khác với luồng trên máy này")
        } else {
            parts = whole("Hai bên đang ở hai lượt chạy khác nhau")
        }
        conflicts = parts.conflicts
        keepingLocal = parts.keepingLocal
        takingRemote = parts.takingRemote
    }

    public var hasConflicts: Bool { !conflicts.isEmpty }

    private struct Parts {
        let conflicts: [String]
        let keepingLocal: SharedWorkflow
        let takingRemote: SharedWorkflow
    }

    private static func mergeStages(local: SharedWorkflow, base: SharedWorkflow, remote: SharedWorkflow) -> Parts {
        var conflicts: [String] = []
        let order = (local: local.stages.map(\.id), base: base.stages.map(\.id), remote: remote.stages.map(\.id))
        // Thêm hay xóa chặng do từng chặng quyết định bên dưới; ở đây chỉ so thứ tự các chặng có ở cả ba bản.
        let common = Set(order.local).intersection(order.base).intersection(order.remote)
        let relative = (local: order.local.filter(common.contains), base: order.base.filter(common.contains), remote: order.remote.filter(common.contains))
        let orderConflict = relative.local != relative.remote && relative.local != relative.base && relative.remote != relative.base
        if orderConflict { conflicts.append("Danh sách chặng") }

        func stage(_ id: String, in workflow: SharedWorkflow) -> HandoffStage? { workflow.stages.first { $0.id == id } }

        /// `nil` là xóa. Trả về hai kết quả theo hai cách giải xung đột.
        var resolved: [String: (local: HandoffStage?, remote: HandoffStage?)] = [:]
        for id in order.local + order.remote + order.base where resolved[id] == nil {
            let l = stage(id, in: local), b = stage(id, in: base), r = stage(id, in: remote)
            if l == r || r == b {
                resolved[id] = (l, l)
            } else if l == b {
                resolved[id] = (r, r)
            } else {
                conflicts.append("Chặng “\((l ?? r ?? b)?.title ?? id)”")
                resolved[id] = (l, r)
            }
        }

        func build(order ids: [String], preferRemote: Bool) -> [HandoffStage] {
            // Chặng thêm ở bên kia được nối vào cuối; chặng bị xóa thì bỏ.
            let all = ids + (order.local + order.remote).filter { !ids.contains($0) }
            var seen = Set<String>()
            return all.compactMap { id in
                guard seen.insert(id).inserted, let pair = resolved[id] else { return nil }
                return preferRemote ? pair.remote : pair.local
            }
        }
        let mergedOrder = relative.local == relative.base ? order.remote : order.local
        let localOrder = orderConflict ? order.local : mergedOrder
        let remoteOrder = orderConflict ? order.remote : mergedOrder
        return Parts(
            conflicts: conflicts,
            keepingLocal: SharedWorkflow(runID: local.runID, stages: build(order: localOrder, preferRemote: false)),
            takingRemote: SharedWorkflow(runID: local.runID, stages: build(order: remoteOrder, preferRemote: true))
        )
    }
}
