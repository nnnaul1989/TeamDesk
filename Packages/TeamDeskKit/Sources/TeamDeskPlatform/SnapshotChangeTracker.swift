import CryptoKit
import Foundation
import TeamDeskCore

/// Theo dõi thay đổi bằng cách chụp lại thư mục lúc giao việc, nên không cần dự án dùng git
/// và tách được phần việc của từng chặng.
public actor SnapshotChangeTracker: ChangeTracking {
    public struct Limits: Sendable {
        public var files = 20_000
        public var bytesPerFile = 1_000_000
        public var totalBytes = 100_000_000
        public init() {}
    }

    public enum TrackerError: LocalizedError {
        case unreadableFolder(String)
        case tooManyFiles(Int)
        case unrestorable
        case unsafePath
        public var errorDescription: String? {
            switch self {
            case .unreadableFolder(let path): "Không đọc được thư mục \(path). Kiểm tra thư mục còn tồn tại và app có quyền truy cập."
            case .tooManyFiles(let limit): "Thư mục có hơn \(limit) file. Hãy chọn thư mục con cụ thể hơn."
            case .unrestorable: "Không có nội dung cũ đầy đủ để khôi phục file này."
            case .unsafePath: "Đường dẫn file nằm ngoài thư mục dự án."
            }
        }
    }

    private struct FileRecord: Codable {
        var size: Int
        var modified: Date
        /// `nil` với mốc do bản cũ lưu.
        var permissions: Int?
        /// `nil` khi file quá lớn, nhạy cảm hoặc không phải văn bản.
        var content: Data?
    }

    private struct Baseline: Codable {
        var createdAt: Date
        var files: [String: FileRecord]
    }

    static let ignoredDirectories: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", "Pods", "DerivedData", ".derived-data", ".build", ".module-cache",
        "build", "dist", ".next", ".venv", "venv", "__pycache__", ".gradle",
    ]
    static let ignoredExtensions: Set<String> = ["app", "framework", "xcarchive"]

    private let storage: URL
    private let limits: Limits
    private let moveToTrash: @Sendable (URL) throws -> Void
    private var cache: [URL: Baseline] = [:]

    public init(
        storage: URL = .applicationSupportDirectory.appending(path: "Team Desk/Snapshots"),
        limits: Limits = Limits(),
        moveToTrash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) {
        self.storage = storage
        self.limits = limits
        self.moveToTrash = moveToTrash
    }

    // MARK: - ChangeTracking

    public func captureBaseline(stageID: String, root: URL) throws {
        var files = try scan(root)
        var budget = limits.totalBytes
        for (path, record) in files where record.size <= budget {
            guard let data = readText(path, size: record.size, root: root) else { continue }
            files[path]?.content = data
            budget -= data.count
        }
        let baseline = Baseline(createdAt: .now, files: files)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let location = location(stageID: stageID, root: root)
        try encoder.encode(baseline).write(to: location, options: .atomic)
        cache = [location: baseline]
    }

    public func hasBaseline(stageID: String, root: URL) -> Bool {
        FileManager.default.fileExists(atPath: location(stageID: stageID, root: root).path)
    }

    public func changes(stageID: String, root: URL) throws -> ChangeSet? {
        guard let baseline = try loadBaseline(stageID: stageID, root: root) else { return nil }
        let current = try scan(root)
        var changes: [FileChange] = []
        for (path, record) in current {
            guard let old = baseline.files[path] else {
                changes.append(FileChange(path: path, kind: .added))
                continue
            }
            if old.size == record.size, old.modified == record.modified { continue }
            if let content = old.content, old.size == record.size,
               content == (try? Data(contentsOf: root.appending(path: path))) { continue }
            changes.append(FileChange(path: path, kind: .modified))
        }
        for path in baseline.files.keys where current[path] == nil {
            changes.append(FileChange(path: path, kind: .deleted))
        }
        changes.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return ChangeSet(baselineDate: baseline.createdAt, changes: changes)
    }

    public func diff(for change: FileChange, stageID: String, root: URL) throws -> FileDiff {
        if Self.isSensitive(change.path) {
            return .unavailable("File có thể chứa bí mật nên app không lưu hay hiển thị nội dung.")
        }
        let old = try loadBaseline(stageID: stageID, root: root)?.files[change.path]
        if change.kind != .added, old?.content == nil {
            return .unavailable("Không có nội dung cũ để so sánh: file quá lớn hoặc không phải văn bản.")
        }
        var new = Data()
        if change.kind != .deleted {
            let url = root.appending(path: change.path)
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
            guard let text = readText(change.path, size: size, root: root) else {
                return .unavailable("Không xem trước được: file quá lớn hoặc không phải văn bản.")
            }
            new = text
        }
        let lines = LineDiff.compute(old: old?.content ?? Data(), new: new)
        return lines.isEmpty ? .unavailable("Không có dòng nào khác (file trống hoặc chỉ khác ký tự không hiển thị).") : .lines(lines)
    }

    public func restore(_ changes: [FileChange], stageID: String, root: URL) async -> [String] {
        guard let baseline = try? loadBaseline(stageID: stageID, root: root) else { return changes.map(\.path) }
        var failures: [String] = []
        for change in changes {
            do {
                let target = try safeTarget(change.path, root: root)
                switch change.kind {
                case .added:
                    // Danh sách có thể đã cũ: file có trong mốc thì không phải file mới.
                    guard baseline.files[change.path] == nil else { throw TrackerError.unrestorable }
                    if FileManager.default.fileExists(atPath: target.path) { try moveToTrash(target) }
                case .modified, .deleted:
                    guard let record = baseline.files[change.path], let content = record.content else { throw TrackerError.unrestorable }
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    _ = try safeTarget(change.path, root: root)
                    try content.write(to: target, options: .atomic)
                    if let permissions = record.permissions {
                        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
                    }
                }
            } catch { failures.append(change.path) }
        }
        return failures
    }

    public func unrestorablePaths(_ changes: [FileChange], stageID: String, root: URL) async -> [String] {
        guard let baseline = try? loadBaseline(stageID: stageID, root: root) else { return changes.map(\.path) }
        return changes.compactMap { change in
            let record = baseline.files[change.path]
            let hasSource = change.kind == .added ? record == nil : record?.content != nil
            return hasSource && (try? safeTarget(change.path, root: root)) != nil ? nil : change.path
        }
    }

    public func pruneSnapshots(keeping stageIDs: [String], root: URL?, olderThan: Date?) async throws {
        guard FileManager.default.fileExists(atPath: storage.path) else { return }
        // So theo tên file nên giữ được cả mốc do bản cũ lưu.
        let kept = Set(root.map { root in stageIDs.map { location(stageID: $0, root: root).lastPathComponent } } ?? [])
        cache = [:]
        for url in try FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) {
            let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard url.pathExtension == "plist", values.isRegularFile == true, !kept.contains(url.lastPathComponent) else { continue }
            if let olderThan, values.contentModificationDate ?? .distantPast >= olderThan { continue }
            try FileManager.default.removeItem(at: url)
        }
    }

    public func snapshotStorageSize() async -> Int64 {
        guard let urls = try? FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return 0 }
        return urls.reduce(Int64(0)) { total, url in
            guard url.pathExtension == "plist", let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true else { return total }
            return total + Int64(values.fileSize ?? 0)
        }
    }

    private func safeTarget(_ path: String, root: URL) throws -> URL {
        let rootURL = root.standardizedFileURL.resolvingSymlinksInPath()
        guard !path.hasPrefix("/"), !(path as NSString).pathComponents.contains("..") else { throw TrackerError.unsafePath }
        let target = rootURL.appending(path: path).standardizedFileURL
        let resolved = target.resolvingSymlinksInPath()
        guard resolved.path == rootURL.path || resolved.path.hasPrefix(rootURL.path + "/") else { throw TrackerError.unsafePath }
        return target
    }

    // MARK: - Đọc thư mục

    private func scan(_ root: URL) throws -> [String: FileRecord] {
        // Kiểm tra trước: enumerator im lặng trả về rỗng khi thiếu quyền, sẽ trông như mọi file đã bị xóa.
        guard (try? FileManager.default.contentsOfDirectory(atPath: root.path)) != nil,
              let enumerator = FileManager.default.enumerator(atPath: root.path) else {
            throw TrackerError.unreadableFolder(root.path)
        }
        var files: [String: FileRecord] = [:]
        while let path = enumerator.nextObject() as? String {
            let attributes = enumerator.fileAttributes ?? [:]
            let name = (path as NSString).lastPathComponent
            switch attributes[.type] as? FileAttributeType {
            case .typeDirectory:
                if path == ResultFile.directory || Self.ignoredDirectories.contains(name) || Self.ignoredExtensions.contains((name as NSString).pathExtension) {
                    enumerator.skipDescendants()
                }
            case .typeRegular where name != ".DS_Store":
                guard files.count < limits.files else { throw TrackerError.tooManyFiles(limits.files) }
                files[path] = FileRecord(
                    size: attributes[.size] as? Int ?? 0,
                    modified: attributes[.modificationDate] as? Date ?? .distantPast,
                    permissions: attributes[.posixPermissions] as? Int
                )
            default:
                break // Bỏ qua symlink để không đi ra ngoài thư mục dự án.
            }
        }
        return files
    }

    private func readText(_ path: String, size: Int, root: URL) -> Data? {
        guard size <= limits.bytesPerFile, !Self.isSensitive(path),
              let data = try? Data(contentsOf: root.appending(path: path)),
              !data.contains(0), String(data: data, encoding: .utf8) != nil else { return nil }
        return data
    }

    static func isSensitive(_ path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return name.hasPrefix(".env") || name.hasPrefix("id_rsa") || name.hasPrefix("id_ed25519")
            || ["pem", "key", "p12", "pfx", "keystore", "mobileprovision"].contains((name as NSString).pathExtension)
    }

    // MARK: - Lưu mốc

    private func loadBaseline(stageID: String, root: URL) throws -> Baseline? {
        let location = location(stageID: stageID, root: root)
        if let cached = cache[location] { return cached }
        guard FileManager.default.fileExists(atPath: location.path) else { return nil }
        let baseline = try PropertyListDecoder().decode(Baseline.self, from: Data(contentsOf: location))
        cache = [location: baseline]
        return baseline
    }

    private func location(stageID: String, root: URL) -> URL {
        let digest = SHA256.hash(data: Data("\(root.standardizedFileURL.path)\0\(stageID)".utf8))
        return storage.appending(path: digest.map { String(format: "%02x", $0) }.joined() + ".plist")
    }
}
