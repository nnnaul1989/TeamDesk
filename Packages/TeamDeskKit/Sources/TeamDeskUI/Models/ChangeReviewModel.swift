import Foundation
import Observation
import TeamDeskCore

public struct ReviewContext: Hashable, Sendable {
    public let stageID: String
    public let root: URL

    public init(stageID: String, root: URL) {
        self.stageID = stageID
        self.root = root
    }
}

/// Danh sách file đã đổi trong một chặng và diff của file đang chọn.
@MainActor
@Observable
public final class ChangeReviewModel {
    public private(set) var changeSet: ChangeSet?
    public private(set) var selected: FileChange?
    public private(set) var diff: FileDiff?
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    @ObservationIgnored private var context: ReviewContext?
    /// Tăng mỗi lần tải để bỏ kết quả của lần tải cũ về muộn.
    @ObservationIgnored private var loadID = 0
    @ObservationIgnored private var diffID = 0
    @ObservationIgnored private let tracker: any ChangeTracking
    @ObservationIgnored private let files: any FileOpening

    init(tracker: any ChangeTracking, files: any FileOpening) {
        self.tracker = tracker
        self.files = files
    }

    public func load(_ newContext: ReviewContext?) async {
        if newContext != context {
            context = newContext
            changeSet = nil
            selected = nil
            diff = nil
        }
        errorMessage = nil
        loadID += 1
        let id = loadID
        guard let newContext else {
            isLoading = false
            return
        }
        isLoading = true
        do {
            let result = try await tracker.changes(stageID: newContext.stageID, root: newContext.root)
            guard id == loadID else { return }
            changeSet = result
            isLoading = false
            await select(result?.changes.first { $0.path == selected?.path } ?? result?.changes.first)
        } catch {
            guard id == loadID else { return }
            changeSet = nil
            selected = nil
            diff = nil
            isLoading = false
            errorMessage = error.localizedDescription
        }
    }

    public func refresh() async { await load(context) }

    public func select(_ change: FileChange?) async {
        if change != selected { diff = nil }
        selected = change
        diffID += 1
        let id = diffID
        guard let change, let context else {
            diff = nil
            return
        }
        let result: FileDiff
        do {
            result = try await tracker.diff(for: change, stageID: context.stageID, root: context.root)
        } catch {
            result = .unavailable(error.localizedDescription)
        }
        if id == diffID { diff = result }
    }

    /// Giữ nguyên mốc đã có, để copy lại prompt không làm mất danh sách thay đổi.
    func ensureBaseline(_ target: ReviewContext) async throws {
        if await tracker.hasBaseline(stageID: target.stageID, root: target.root) { return }
        try await tracker.captureBaseline(stageID: target.stageID, root: target.root)
        if target == context { await refresh() }
    }

    public func resetBaseline() async {
        guard let target = context else { return }
        do {
            try await tracker.captureBaseline(stageID: target.stageID, root: target.root)
            if target == context { await refresh() }
        } catch {
            if target == context { errorMessage = error.localizedDescription }
        }
    }

    func restore(_ changes: [FileChange], in target: ReviewContext) async -> [String] {
        let failures = await tracker.restore(changes, stageID: target.stageID, root: target.root)
        if target == context { await refresh() }
        return failures
    }

    func unrestorablePaths(_ changes: [FileChange], in target: ReviewContext) async -> [String] {
        await tracker.unrestorablePaths(changes, stageID: target.stageID, root: target.root)
    }

    func pruneSnapshots(keeping stageIDs: [String] = [], root: URL? = nil, olderThan: Date? = nil) async throws {
        try await tracker.pruneSnapshots(keeping: stageIDs, root: root, olderThan: olderThan)
        await refresh()
    }

    func snapshotStorageSize() async -> Int64 { await tracker.snapshotStorageSize() }

    // MARK: - Mở file đang chọn

    public func revealSelected() {
        guard let selected, let context else { return }
        let url = context.root.appending(path: selected.path)
        // File đã xóa thì mở thư mục dự án.
        if selected.kind == .deleted { files.openFolder(context.root) } else { files.revealInFinder(url) }
    }

    public func openSelectedInEditor() async {
        guard let selected, selected.kind != .deleted, let context else { return }
        do {
            try await files.openInEditor(context.root.appending(path: selected.path))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
