import Foundation
import TeamDeskCore
import Testing
@testable import TeamDeskPlatform

@MainActor @Suite struct UserDefaultsWorkflowStoreTests {
    let defaults: UserDefaults

    init() {
        let suite = "teamdesk.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.setVolatileDomain([:], forName: suite)
    }

    private func withStore(_ body: (UserDefaultsWorkflowStore) throws -> Void) rethrows {
        defer {
            for key in [UserDefaultsWorkflowStore.stateKey, UserDefaultsWorkflowStore.unreadableKey,
                        UserDefaultsWorkflowStore.legacyStagesKey, UserDefaultsWorkflowStore.legacyActiveKey] {
                defaults.removeObject(forKey: key)
            }
        }
        try body(UserDefaultsWorkflowStore(defaults: defaults))
    }

    @Test func roundTrips() throws {
        try withStore { store in
            #expect(try store.load() == nil)
            var state = WorkflowState.standard
            state.select("build")
            state.projectPath = "/tmp/x"
            try store.save(state)
            #expect(try store.load() == state)
        }
    }

    @Test func readsStagesSavedBeforeAutomation() throws {
        try withStore { store in
            let saved = #"{"activeStageID":"a","stages":[{"id":"a","title":"T","detail":"","agentID":"claude","promptTemplate":"P","response":"R","isDone":true}]}"#
            defaults.set(Data(saved.utf8), forKey: UserDefaultsWorkflowStore.stateKey)
            let stage = try #require(try store.load()?.activeStage)
            #expect(stage.response == "R")
            #expect(stage.isDone)
            #expect(!stage.allowsEditsWithoutAsking)
        }
    }

    @Test func migratesVersion1() throws {
        try withStore { store in
            let legacy = #"[{"id":"analyze","title":"T","detail":"D","agent":"Claude","response":"R","done":true,"prompt":"P"},{"id":"build","title":"T","detail":"D","agent":"Codex","response":"","done":false,"prompt":"Phân tích Antigravity:\n{{analyze}}"}]"#
            defaults.set(Data(legacy.utf8), forKey: UserDefaultsWorkflowStore.legacyStagesKey)
            defaults.set("build", forKey: UserDefaultsWorkflowStore.legacyActiveKey)
            let state = try #require(try store.load())
            #expect(state.activeStageID == "build")
            #expect(state.stages[0].agentID == "claude")
            #expect(state.stages[0].response == "R")
            #expect(state.stages[0].isDone)
            #expect(state.stages[1].promptTemplate == "Phân tích từ {{analyze.agent}}:\n{{analyze}}")
        }
    }

    @Test func keepsUnreadableData() throws {
        try withStore { store in
            let broken = Data("hỏng".utf8)
            defaults.set(broken, forKey: UserDefaultsWorkflowStore.stateKey)
            #expect(throws: UserDefaultsWorkflowStore.StoreError.self) { try store.load() }
            try store.save(.standard)
            #expect(defaults.data(forKey: UserDefaultsWorkflowStore.unreadableKey) == broken)
        }
    }
}

@MainActor @Suite struct UserDefaultsTemplateStoreTests {
    @Test func roundTripsAndKeepsUnreadableData() throws {
        let suite = "teamdesk.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsTemplateStore(defaults: defaults)
        #expect(try store.loadTemplates().isEmpty)
        try store.saveTemplates([.standard])
        #expect(try store.loadTemplates() == [.standard])

        let broken = Data("hỏng".utf8)
        defaults.set(broken, forKey: UserDefaultsTemplateStore.key)
        #expect(throws: UserDefaultsTemplateStore.StoreError.self) { try store.loadTemplates() }
        #expect(defaults.data(forKey: UserDefaultsTemplateStore.unreadableKey) == broken)
    }
}

@Suite final class SnapshotChangeTrackerTests {
    let base = FileManager.default.temporaryDirectory.appending(path: "teamdesk-\(UUID().uuidString)")
    var root: URL { base.appending(path: "project") }
    var storage: URL { base.appending(path: "snapshots") }

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func write(_ path: String, _ text: String) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func reportsAddedModifiedDeletedAcrossRelaunch() async throws {
        try write("sửa.txt", "một\nhai\n")
        try write("xóa.txt", "x")
        try write("giữ.txt", "y")
        try write("node_modules/lib.js", "1")
        try await SnapshotChangeTracker(storage: storage).captureBaseline(stageID: "build", root: root)

        try write("sửa.txt", "một\nba\n")
        try write("src/mới.txt", "z")
        try write("giữ.txt", "y") // Ghi lại y nguyên: mtime đổi, nội dung không.
        try write("node_modules/lib.js", "22")
        try FileManager.default.removeItem(at: root.appending(path: "xóa.txt"))

        let tracker = SnapshotChangeTracker(storage: storage)
        let set = try #require(try await tracker.changes(stageID: "build", root: root))
        #expect(Set(set.changes) == [
            FileChange(path: "sửa.txt", kind: .modified),
            FileChange(path: "src/mới.txt", kind: .added),
            FileChange(path: "xóa.txt", kind: .deleted),
        ])
        guard case .lines(let lines) = try await tracker.diff(for: .init(path: "sửa.txt", kind: .modified), stageID: "build", root: root) else {
            Issue.record("Cần có diff")
            return
        }
        #expect(lines.map(\.kind) == [.context, .removed, .added])
        #expect(try await tracker.changes(stageID: "review", root: root) == nil)
    }

    @Test func neverStoresSecrets() async throws {
        try write(".env", "TOKEN=sieu-bi-mat")
        let tracker = SnapshotChangeTracker(storage: storage)
        try await tracker.captureBaseline(stageID: "s", root: root)
        let files = try FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil)
        #expect(files.count == 1)
        #expect(try Data(contentsOf: files[0]).range(of: Data("sieu-bi-mat".utf8)) == nil)

        try write(".env", "TOKEN=doi-roi-nhe")
        #expect(try await tracker.changes(stageID: "s", root: root)?.changes == [.init(path: ".env", kind: .modified)])
        guard case .unavailable = try await tracker.diff(for: .init(path: ".env", kind: .modified), stageID: "s", root: root) else {
            Issue.record("Không được hiện nội dung .env")
            return
        }
    }

    @Test func missingFolderIsAnErrorNotMassDeletion() async throws {
        try write("a", "1")
        let tracker = SnapshotChangeTracker(storage: storage)
        try await tracker.captureBaseline(stageID: "s", root: root)
        try FileManager.default.removeItem(at: root)
        await #expect(throws: SnapshotChangeTracker.TrackerError.self) { try await tracker.changes(stageID: "s", root: root) }
    }

    @Test func enforcesFileLimit() async throws {
        try write("a", "1")
        try write("b", "1")
        var limits = SnapshotChangeTracker.Limits()
        limits.files = 1
        let tracker = SnapshotChangeTracker(storage: storage, limits: limits)
        await #expect(throws: SnapshotChangeTracker.TrackerError.self) { try await tracker.captureBaseline(stageID: "s", root: root) }
    }

    /// Thay Thùng rác thật để test không để lại file trên máy.
    private var moveToTestTrash: @Sendable (URL) throws -> Void {
        let trash = base.appending(path: "trash")
        return { url in
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: url, to: trash.appending(path: url.lastPathComponent))
        }
    }

    @Test func restoresAddedModifiedAndDeletedFiles() async throws {
        try write("modified.txt", "old")
        try write("deleted/child.txt", "gone")
        let tracker = SnapshotChangeTracker(storage: storage, moveToTrash: moveToTestTrash)
        try await tracker.captureBaseline(stageID: "run/stage", root: root)
        try write("modified.txt", "new")
        try write("added.txt", "added")
        try FileManager.default.removeItem(at: root.appending(path: "deleted"))
        let changes = try #require(try await tracker.changes(stageID: "run/stage", root: root)).changes
        #expect(await tracker.restore(changes, stageID: "run/stage", root: root).isEmpty)
        #expect(try String(contentsOf: root.appending(path: "modified.txt"), encoding: .utf8) == "old")
        #expect(try String(contentsOf: root.appending(path: "deleted/child.txt"), encoding: .utf8) == "gone")
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "added.txt").path))
        #expect(try String(contentsOf: base.appending(path: "trash/added.txt"), encoding: .utf8) == "added")
        #expect(try await tracker.changes(stageID: "run/stage", root: root)?.changes.isEmpty == true)
    }

    @Test func staleListNeverRemovesFilesFromTheBaseline() async throws {
        try write("cũ.txt", "của tôi")
        let tracker = SnapshotChangeTracker(storage: storage, moveToTrash: moveToTestTrash)
        try await tracker.captureBaseline(stageID: "s", root: root)
        let stale = [FileChange(path: "cũ.txt", kind: .added)]
        #expect(await tracker.unrestorablePaths(stale, stageID: "s", root: root) == ["cũ.txt"])
        #expect(await tracker.restore(stale, stageID: "s", root: root) == ["cũ.txt"])
        #expect(try String(contentsOf: root.appending(path: "cũ.txt"), encoding: .utf8) == "của tôi")
    }

    @Test func restoringKeepsExecutablePermission() async throws {
        try write("build.sh", "a")
        let script = root.appending(path: "build.sh")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try await SnapshotChangeTracker(storage: storage).captureBaseline(stageID: "s", root: root)
        try FileManager.default.removeItem(at: script)
        // Tracker mới để đọc mốc từ ổ đĩa.
        #expect(await SnapshotChangeTracker(storage: storage).restore([.init(path: "build.sh", kind: .deleted)], stageID: "s", root: root).isEmpty)
        #expect(try FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? Int == 0o755)
    }

    @Test func readsBaselineSavedBeforePermissions() async throws {
        try write("a.txt", "cũ")
        try await SnapshotChangeTracker(storage: storage).captureBaseline(stageID: "s", root: root)
        let file = try #require(try FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil).first)
        var plist = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        var files = try #require(plist["files"] as? [String: [String: Any]])
        files["a.txt"]?["permissions"] = nil
        plist["files"] = files
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: file)
        try write("a.txt", "mới")
        #expect(await SnapshotChangeTracker(storage: storage).restore([.init(path: "a.txt", kind: .modified)], stageID: "s", root: root).isEmpty)
        #expect(try String(contentsOf: root.appending(path: "a.txt"), encoding: .utf8) == "cũ")
    }

    @Test func refusesMissingOldContentAndSymlinkEscape() async throws {
        try write(".env", "old secret")
        try write("changed.txt", "old")
        let tracker = SnapshotChangeTracker(storage: storage)
        try await tracker.captureBaseline(stageID: "s", root: root)
        try write(".env", "new secret")
        try write("changed.txt", "new")
        let outside = base.appending(path: "outside.txt")
        try Data("outside".utf8).write(to: outside)
        try FileManager.default.createSymbolicLink(at: root.appending(path: "escape"), withDestinationURL: outside)
        let failures = await tracker.restore([
            .init(path: ".env", kind: .modified), .init(path: "escape", kind: .deleted),
        ], stageID: "s", root: root)
        #expect(Set(failures) == [".env", "escape"])
        #expect(try String(contentsOf: outside, encoding: .utf8) == "outside")
        #expect(try String(contentsOf: root.appending(path: ".env"), encoding: .utf8) == "new secret")
    }

    @Test func cleanupKeepsCurrentStagesAndForgetsTheRest() async throws {
        let tracker = SnapshotChangeTracker(storage: storage)
        try await tracker.captureBaseline(stageID: "mới/build", root: root)
        try await tracker.captureBaseline(stageID: "cũ/build", root: root) // Đang nằm trong bộ nhớ đệm.
        try await tracker.pruneSnapshots(keeping: ["mới/build"], root: root, olderThan: nil)
        #expect(await tracker.hasBaseline(stageID: "mới/build", root: root))
        #expect(try await tracker.changes(stageID: "cũ/build", root: root) == nil)
        try await tracker.pruneSnapshots(keeping: [], root: nil, olderThan: nil)
        #expect(try await tracker.changes(stageID: "mới/build", root: root) == nil)
    }

    @Test func launchCleanupRemovesOnlyOldSnapshotsOutsideTheRun() async throws {
        let tracker = SnapshotChangeTracker(storage: storage)
        // "build" không có mã lượt, giống luồng được lưu từ bản cũ.
        for id in ["build", "cũ/build"] { try await tracker.captureBaseline(stageID: id, root: root) }
        for file in try FileManager.default.contentsOfDirectory(at: storage, includingPropertiesForKeys: nil) {
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-8 * 86_400)], ofItemAtPath: file.path)
        }
        try await tracker.captureBaseline(stageID: "gần đây/build", root: root)
        try await tracker.pruneSnapshots(keeping: ["build"], root: root, olderThan: .now.addingTimeInterval(-7 * 86_400))
        #expect(await tracker.hasBaseline(stageID: "build", root: root))
        #expect(await tracker.hasBaseline(stageID: "gần đây/build", root: root))
        #expect(await tracker.hasBaseline(stageID: "cũ/build", root: root) == false)
    }
}

@Suite final class FileSharedWorkflowTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "teamdesk-shared-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: root) }

    private var url: URL { root.appending(path: SharedWorkflow.relativePath) }

    @Test func roundTripsWithStableFormatting() async throws {
        let store = FileSharedWorkflow()
        #expect(try await store.read(root: root) == nil)
        let workflow = SharedWorkflow(runID: "r1", stages: WorkflowState.standard.stages)
        try await store.write(workflow, root: root)
        #expect(try await store.read(root: root) == workflow)
        let first = try Data(contentsOf: url)
        try await store.write(workflow, root: root)
        #expect(try Data(contentsOf: url) == first)
        #expect(String(decoding: first, as: UTF8.self).hasSuffix("}\n"))
    }

    @Test func gitConflictMarkersAreAnErrorNotEmpty() async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("<<<<<<< HEAD\n{}\n=======\n{}\n>>>>>>> main\n".utf8).write(to: url)
        await #expect(throws: FileSharedWorkflow.FileError.self) { try await FileSharedWorkflow().read(root: self.root) }
    }
}
