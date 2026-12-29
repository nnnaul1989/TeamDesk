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
            #expect(!stage.canEditFiles)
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
}
