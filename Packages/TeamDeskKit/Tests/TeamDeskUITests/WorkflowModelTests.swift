import Foundation
import TeamDeskCore
import Testing
@testable import TeamDeskUI

private struct Failure: LocalizedError {
    var errorDescription: String? { "hỏng" }
}

@MainActor private final class Fakes: WorkflowStoring, TemplateStoring, AgentLaunching, ClipboardWriting, FileOpening {
    var saved: [WorkflowState] = []
    var templates: [WorkflowTemplate] = []
    var templateSaveFails = false
    var stored: Result<WorkflowState?, Failure> = .success(nil)
    var launched: [String] = []
    var launchFails = false
    var copied: [String] = []
    var revealed: [URL] = []

    func load() throws -> WorkflowState? { try stored.get() }
    func save(_ state: WorkflowState) throws { saved.append(state) }
    func loadTemplates() throws -> [WorkflowTemplate] { templates }
    func saveTemplates(_ templates: [WorkflowTemplate]) throws {
        if templateSaveFails { throw Failure() }
        self.templates = templates
    }
    func launch(_ agent: Agent) async throws {
        if launchFails { throw Failure() }
        launched.append(agent.id)
    }
    func copy(_ text: String) { copied.append(text) }
    func openFolder(_ url: URL) {}
    func revealInFinder(_ url: URL) { revealed.append(url) }
    func openInEditor(_ url: URL) async throws {}
}

private actor FakeTracker: ChangeTracking {
    var captures: [String] = []
    private var stored: Set<String> = []
    func captureBaseline(stageID: String, root: URL) {
        captures.append(stageID)
        stored.insert(stageID)
    }
    func hasBaseline(stageID: String, root: URL) -> Bool { stored.contains(stageID) }
    func changes(stageID: String, root: URL) -> ChangeSet? {
        guard stored.contains(stageID) else { return nil }
        return ChangeSet(baselineDate: .distantPast, changes: [.init(path: "\(stageID).txt", kind: .modified)])
    }
    func diff(for change: FileChange, stageID: String, root: URL) -> FileDiff { .unavailable(change.path) }
    var restored: [String] = []
    var pruned: [[String]] = []
    func restore(_ changes: [FileChange], stageID: String, root: URL) -> [String] {
        restored += changes.map { "\(stageID):\($0.path)" }
        return changes.map(\.path).filter { $0 == "hỏng.txt" }
    }
    func unrestorablePaths(_ changes: [FileChange], stageID: String, root: URL) -> [String] { [] }
    func pruneSnapshots(keeping stageIDs: [String], root: URL?, olderThan: Date?) {
        pruned.append(stageIDs)
        stored.formIntersection(stageIDs)
    }
    func snapshotStorageSize() -> Int64 { 0 }
}

private actor FakeInbox: ResultReceiving {
    var result: ReceivedResult?
    func put(_ text: String, at date: Date) { result = ReceivedResult(text: text, modified: date) }
    func result(stageID: String, root: URL, after date: Date) -> ReceivedResult? {
        result.flatMap { $0.modified > date ? $0 : nil }
    }
}

private actor FakeSync: SharedWorkflowSyncing {
    var file: SharedWorkflow?
    var writes = 0
    var unreadable = false
    func put(_ workflow: SharedWorkflow?) { file = workflow }
    func breakFile() { unreadable = true }
    func read(root: URL) throws -> SharedWorkflow? {
        if unreadable { throw Failure() }
        return file
    }
    func write(_ workflow: SharedWorkflow, root: URL) {
        file = workflow
        writes += 1
    }
}

private struct FakeRunner: AgentRunning {
    var answer: @Sendable (String, AgentAccess) async throws -> String = { prompt, _ in prompt }
    var asks: [PermissionRequest] = []
    var decided: @Sendable (PermissionDecision) -> Void = { _ in }
    func supports(_ agent: Agent) -> Bool { agent.id != "antigravity" }
    func run(_ agent: Agent, prompt: String, in root: URL, access: AgentAccess, onEvent: @escaping @Sendable (AgentEvent) -> Void, onPermission: @escaping @Sendable (PermissionRequest) async -> PermissionDecision) async throws -> String {
        for request in asks { decided(await onPermission(request)) }
        onEvent(.step(.init(id: "1", kind: .read, detail: "a.swift", status: .running)))
        onEvent(.finished(id: "1", failed: false))
        onEvent(.step(.init(id: "2", kind: .command, detail: "ls", status: .running)))
        return try await answer(prompt, access)
    }
}

@MainActor @Suite struct WorkflowModelTests {
    private let fakes = Fakes()
    private let tracker = FakeTracker()
    private let inbox = FakeInbox()
    private let sync = FakeSync()
    private let folder = URL(filePath: "/tmp/du-an", directoryHint: .isDirectory)

    private func makeModel(delay: Duration = .seconds(60), runner: FakeRunner = FakeRunner()) -> WorkflowModel {
        WorkflowModel(store: fakes, templateStore: fakes, launcher: fakes, clipboard: fakes, files: fakes, tracker: tracker, inbox: inbox, runner: runner, sync: sync, saveDelay: delay)
    }

    @Test func typingIsSavedOnce() async throws {
        let model = makeModel(delay: .milliseconds(50))
        for text in ["a", "ab", "abc"] { model.setResponse(text, for: "analyze") }
        #expect(fakes.saved.isEmpty)
        try await Task.sleep(for: .milliseconds(400))
        #expect(fakes.saved.map { $0.stages[0].response } == ["abc"])
    }

    @Test func saveNowFlushesPendingEdit() {
        let model = makeModel()
        model.setResponse("cuối", for: "analyze")
        model.saveNow()
        #expect(fakes.saved.last?.stages[0].response == "cuối")
    }

    @Test func selectsStageByOneBasedPositionAndIgnoresOutOfRange() {
        let model = makeModel()
        model.selectStage(at: 2)
        #expect(model.state.activeStageID == model.state.stages[1].id)
        model.selectStage(at: 0)
        model.selectStage(at: model.state.stages.count + 1)
        #expect(model.state.activeStageID == model.state.stages[1].id)
    }

    @Test func insertedPreviousResultIsCopiedWithThePrompt() async {
        let model = makeModel()
        model.setResponse("phân tích mới", for: "analyze")
        model.select("review")
        var stages = model.state.stages
        stages[1].promptTemplate = "chữ dán cố định {{build}}"
        model.applyEdits(stages)
        #expect(model.state.unusedPreviousStage?.id == "analyze")
        model.insertPreviousResult()
        #expect(model.state.unusedPreviousStage == nil)
        await model.handOffActiveStage()
        #expect(fakes.copied.last?.contains("chữ dán cố định") == true)
        #expect(fakes.copied.last?.contains("phân tích mới") == true)
    }

    @Test func handoffCopiesLaunchesAndKeepsFirstBaseline() async {
        let model = makeModel()
        model.setProjectFolder(folder)
        await model.handOffActiveStage()
        await model.handOffActiveStage()
        #expect(fakes.copied == [model.activePrompt, model.activePrompt])
        #expect(fakes.launched == ["antigravity", "antigravity"])
        #expect(await tracker.captures == ["analyze"])
        #expect(model.notice == nil)
    }

    @Test func launchFailureIsReported() async {
        fakes.launchFails = true
        let model = makeModel()
        await model.handOffActiveStage()
        #expect(model.notice?.contains("hỏng") == true)
        #expect(fakes.copied.count == 1)
    }

    @Test func loadFailureIsReportedAndUsesStandard() {
        fakes.stored = .failure(Failure())
        let model = makeModel()
        #expect(model.notice == "hỏng")
        #expect(model.state == .standard)
    }

    @Test func reviewFollowsStage() async {
        await tracker.captureBaseline(stageID: "analyze", root: folder)
        let review = makeModel().review
        await review.load(.init(stageID: "analyze", root: folder))
        #expect(review.selected?.path == "analyze.txt")
        #expect(review.diff == .unavailable("analyze.txt"))
        review.revealSelected()
        #expect(fakes.revealed.map(\.path) == ["/tmp/du-an/analyze.txt"])
        await review.load(.init(stageID: "review", root: folder))
        #expect(review.changeSet == nil)
        #expect(review.selected == nil)
        await review.resetBaseline()
        #expect(review.selected?.path == "review.txt")
    }

    @Test func templateKeepsPromptsButNotResults() async {
        let model = makeModel()
        model.setProjectFolder(folder)
        await model.handOffActiveStage()
        model.setResponse("cũ", for: "analyze")
        model.toggleActiveStageDone()
        model.saveAsTemplate(named: "  Dự án A ")
        #expect(fakes.templates.map(\.name) == ["Dự án A"])

        model.start(from: fakes.templates[0])
        #expect(model.state.stages == WorkflowState.standard.stages)
        #expect(model.projectFolder?.path == folder.path)
        // Lượt mới phải có mốc theo dõi file riêng.
        await model.handOffActiveStage()
        let captures = await tracker.captures
        #expect(captures.count == 2)
        #expect(Set(captures).count == 2)
    }

    @Test func sameNameOverwritesAndDeleteRemoves() {
        let model = makeModel()
        model.saveAsTemplate(named: "Mẫu")
        model.state.stages.first.map { model.assign("codex", to: $0.id) }
        model.saveAsTemplate(named: "mẫu")
        #expect(fakes.templates.count == 1)
        #expect(fakes.templates[0].stages[0].agentID == "codex")
        model.deleteTemplate(fakes.templates[0])
        #expect(fakes.templates.isEmpty)
    }

    @Test func failedTemplateSaveIsReported() {
        fakes.templateSaveFails = true
        let model = makeModel()
        model.saveAsTemplate(named: "Mẫu")
        #expect(model.notice?.contains("hỏng") == true)
        #expect(model.templates.templates.isEmpty)
    }

    @Test func draftEditsApplyOnlyWhenSaved() {
        let model = makeModel()
        model.setResponse("giữ", for: "analyze")
        var draft = WorkflowDraft(state: model.state)
        draft.selected.title = "Tên mới"
        draft.add()
        let added = draft.selectedID
        draft.selected.promptTemplate = "{{analyze}}"
        draft.move(by: 1)
        #expect(draft.stages.map(\.id) == ["analyze", "review", added, "build", "final"])
        #expect(model.state.stages.count == 4)

        model.applyEdits(draft.stages)
        #expect(model.state.stages[0].title == "Tên mới")
        #expect(model.state.stages[0].response == "giữ")
        model.select(added)
        #expect(model.activePrompt == "giữ")
    }

    @Test func draftReportsMissingSourcesAndKeepsOneStage() {
        var draft = WorkflowDraft(state: .standard)
        draft.deleteSelected()
        #expect(draft.selectedID == "review")
        #expect(draft.unknownVariables == ["{{analyze}}"])
        for _ in 0..<5 { draft.deleteSelected() }
        #expect(draft.stages.count == 1)
        draft.selected.title = " "
        #expect(draft.problem != nil)
    }

    // MARK: - Kết quả tự động

    @Test func fileResultFillsStageAndFollowsUpdates() async {
        let model = makeModel()
        #expect(!model.activePrompt.contains(ResultFile.directory))
        model.setProjectFolder(folder)
        #expect(model.activePrompt.hasSuffix("/tmp/du-an/handoff/teamdesk/analyze.md"))
        await inbox.put("lượt cũ", at: .now)
        await model.handOffActiveStage()
        await model.checkResultFiles()
        #expect(model.activeStage.response.isEmpty)

        await inbox.put("bản 1", at: .now.addingTimeInterval(1))
        await model.checkResultFiles()
        #expect(model.activeStage.response == "bản 1")
        await inbox.put("bản 2", at: .now.addingTimeInterval(2))
        await model.checkResultFiles()
        #expect(model.activeStage.response == "bản 2")
    }

    @Test func handingOffOrRunningAgainReopensStage() async {
        let model = makeModel()
        model.setProjectFolder(folder)
        model.toggleActiveStageDone()
        model.select("analyze")
        await model.handOffActiveStage()
        #expect(!model.activeStage.isDone)

        model.select("review")
        model.toggleActiveStageDone()
        model.select("review")
        await model.runActiveStage()?.value
        #expect(!model.activeStage.isDone)
    }

    @Test func finishedStageAcceptsFileOnlyWhileEmpty() async {
        let model = makeModel()
        model.setProjectFolder(folder)
        await model.handOffActiveStage()
        model.toggleActiveStageDone()
        await inbox.put("về muộn", at: .now.addingTimeInterval(1))
        await model.checkResultFiles()
        #expect(model.state.stages[0].response == "về muộn")
        await inbox.put("ghi lại sau khi xong", at: .now.addingTimeInterval(2))
        await model.checkResultFiles()
        #expect(model.state.stages[0].response == "về muộn")
    }

    @Test func automaticResultNeverOverwritesTypedText() async {
        let model = makeModel()
        model.setProjectFolder(folder)
        await model.handOffActiveStage()
        model.setResponse("tự gõ", for: "analyze")
        await inbox.put("từ file", at: .now.addingTimeInterval(1))
        await model.checkResultFiles()
        #expect(model.activeStage.response == "tự gõ")
        #expect(model.activeStage.progress.pendingResponse == "từ file")
        model.resolvePendingResponse(accept: true)
        #expect(model.activeStage.response == "từ file")
        #expect(model.activeStage.progress.pendingResponse == nil)
    }

    @Test func runDeliversToItsStageWithChosenAccess() async {
        let model = makeModel(runner: FakeRunner { _, access in access == .autoEdit ? "tự sửa" : "hỏi" })
        #expect(!model.canRunActiveAgent)
        model.setProjectFolder(folder)
        model.select("build")
        let first = model.runActiveStage()
        #expect(model.runActiveStage() == nil) // Mỗi lúc một agent.
        model.select("review")
        await first?.value
        #expect(model.state.stages[2].response == "hỏi")
        #expect(model.activeStage.response.isEmpty)
        #expect(model.activeRun == nil)
        #expect(await tracker.captures == ["build"])

        model.select("build")
        model.setAllowsEdits(true, for: "build")
        await model.runActiveStage()?.value
        #expect(model.activeStage.response == "tự sửa")
        #expect(model.logs["build"]?.steps.map(\.status) == [.done, .stopped])
        #expect(model.review.changeSet == nil) // Chưa mở chặng nào để xem.
    }

    @Test func runFailureIsReportedButCancellingIsNot() async {
        let failing = makeModel(runner: FakeRunner { _, _ in throw Failure() })
        failing.setProjectFolder(folder)
        failing.select("review")
        await failing.runActiveStage()?.value
        #expect(failing.notice?.contains("hỏng") == true)

        let slow = makeModel(runner: FakeRunner { _, _ in try await Task.sleep(for: .seconds(30)); return "" })
        slow.setProjectFolder(folder)
        slow.select("review")
        let task = slow.runActiveStage()
        slow.cancelRun()
        await task?.value
        #expect(slow.notice == nil)
        #expect(slow.activeRun == nil)
    }

    private func waitForPermission(_ model: WorkflowModel, id: String) async throws {
        for _ in 0..<500 where model.pendingPermission?.request.id != id { try await Task.sleep(for: .milliseconds(10)) }
        try #require(model.pendingPermission?.request.id == id)
    }

    @Test func permissionWaitsForUserAndRemembersSimilar() async throws {
        let (decisions, sink) = AsyncStream.makeStream(of: PermissionDecision.self)
        let asks = [
            PermissionRequest(id: "1", kind: .edit, detail: "a"),
            PermissionRequest(id: "2", kind: .edit, detail: "b"), // Đã cho phép mọi lần sửa.
            PermissionRequest(id: "3", kind: .edit, detail: "/ngoài", isOutsideProject: true),
            PermissionRequest(id: "4", kind: .command, detail: "ls"),
        ]
        let model = makeModel(runner: FakeRunner(answer: { _, _ in "xong" }, asks: asks, decided: { sink.yield($0) }))
        model.setProjectFolder(folder)
        model.select("review")
        for _ in 0..<2 { // Lượt chạy sau phải hỏi lại từ đầu.
            let run = model.runActiveStage()
            try await waitForPermission(model, id: "1")
            model.decidePermission(.allowSimilar)
            try await waitForPermission(model, id: "3")
            model.decidePermission(.deny)
            try await waitForPermission(model, id: "4")
            model.decidePermission(.allow)
            await run?.value
            #expect(model.pendingPermission == nil)
        }
        sink.finish()
        var received: [PermissionDecision] = []
        for await decision in decisions { received.append(decision) }
        #expect(received == [.allowSimilar, .allow, .deny, .allow, .allowSimilar, .allow, .deny, .allow])
    }

    @Test(.timeLimit(.minutes(1))) func cancellingAnswersPendingPermission() async throws {
        let model = makeModel(runner: FakeRunner(
            answer: { _, _ in try Task.checkCancellation(); return "" },
            asks: [.init(id: "1", kind: .command, detail: "ls"), .init(id: "2", kind: .command, detail: "pwd")]
        ))
        model.setProjectFolder(folder)
        model.select("review")
        let run = model.runActiveStage()
        try await waitForPermission(model, id: "1")
        model.cancelRun()
        await run?.value
        #expect(model.pendingPermission == nil)
        #expect(model.activeRun == nil)
    }

    @Test func restoreUsesTheFilesShownInTheDialog() async throws {
        let model = makeModel()
        model.setProjectFolder(folder)
        #expect(model.restoreRequest(for: []) == nil)
        let request = try #require(model.restoreRequest(for: [.init(path: "a.txt", kind: .modified), .init(path: "hỏng.txt", kind: .added)]))
        #expect(request.summary.contains("• a.txt") && request.summary.contains("Thùng rác vì được thêm sau mốc:\n• hỏng.txt"))

        await model.restore(request)
        #expect(await tracker.restored == ["analyze:a.txt", "analyze:hỏng.txt"])
        #expect(model.notice?.contains("Đã khôi phục 1 file") == true && model.notice?.contains("hỏng.txt") == true)

        model.select("build") // Hộp xác nhận của chặng cũ không được áp dụng cho chặng khác.
        await model.restore(request)
        #expect(await tracker.restored.count == 2)
    }

    @Test func nothingIsRestoredOrCleanedWhileAgentRuns() async throws {
        let model = makeModel(runner: FakeRunner(asks: [.init(id: "1", kind: .command, detail: "ls")]))
        model.setProjectFolder(folder)
        model.select("review")
        let request = try #require(model.restoreRequest(for: [.init(path: "a.txt", kind: .modified)]))
        let run = model.runActiveStage()
        try await waitForPermission(model, id: "1")
        await model.restore(request)
        await model.pruneAllSnapshots()
        #expect(await tracker.restored.isEmpty)
        #expect(await tracker.pruned.isEmpty)
        model.decidePermission(.deny)
        await run?.value
    }

    @Test func cleanupKeepsCurrentRunAndRefreshesList() async {
        let model = makeModel()
        model.setProjectFolder(folder)
        await model.handOffActiveStage()
        await model.review.load(model.activeReviewContext)
        await model.pruneOldSnapshotsOnLaunch()
        #expect(await tracker.pruned.last == model.state.stages.map(\.id)) // Luồng cũ không có mã lượt.
        #expect(model.review.changeSet != nil)
        await model.pruneAllSnapshots()
        #expect(model.review.changeSet == nil)
    }

    @Test func feedbackIsSentToAgentOnceAndKeptWhenRunFails() async {
        let model = makeModel(runner: FakeRunner { prompt, _ in
            if prompt.contains("gây lỗi") { throw Failure() }
            return prompt.contains("còn lỗi X") ? "đã sửa X" : "không thấy góp ý"
        })
        model.setProjectFolder(folder)
        model.select("final")
        #expect(!model.canSendFeedback) // Chưa có gì để gửi.
        model.setResponse("gây lỗi", for: "final")
        model.sendFeedback(to: "build")
        await model.runActiveStage()?.value
        #expect(model.activeStage.progress.feedback?.text == "gây lỗi")

        model.select("final")
        model.setResponse("còn lỗi X", for: "final")
        model.sendFeedback(to: "build")
        await model.runActiveStage()?.value
        #expect(model.activeStage.response == "đã sửa X")
        #expect(model.activeStage.progress.feedback == nil)
    }

    @Test func followingUpRunsTheSameStageThenNextStageGetsTheResult() async throws {
        let model = makeModel(runner: FakeRunner { prompt, _ in
            prompt.contains("- X? → B") ? "đã làm B" : "## Cần bạn chọn\n### X?\n- [ ] A\n- [ ] B"
        })
        model.setProjectFolder(folder)
        var stages = model.state.stages
        stages[3].promptTemplate = "chữ dán cũ"
        model.applyEdits(stages)
        model.select("build")
        model.assign("claude", to: "build")
        await model.runActiveStage()?.value
        #expect(!model.canFollowUpOnDecisions) // Chưa chọn.
        model.followUpOnDecisions()
        #expect(model.activeStage.progress.feedback == nil)

        model.decide("B", for: try #require(model.activeStage.questions.first))
        #expect(model.canFollowUpOnDecisions)
        #expect(model.runsActiveStageInApp)
        model.followUpOnDecisions()
        await model.runActiveStage()?.value
        #expect(model.activeStage.response == "đã làm B")
        #expect(model.activeStage.progress.feedback == nil)

        model.select("final")
        await model.handOffActiveStage()
        #expect(fakes.copied.last?.contains("đã làm B") == true)
        #expect(!model.runsActiveStageInApp) // Antigravity thì copy prompt.
    }

    @Test func agentIsToldHowToAskAndChoiceIsCopied() async throws {
        let model = makeModel(runner: FakeRunner { prompt, _ in
            prompt.contains("## Cần bạn chọn") ? "## Cần bạn chọn\n### X?\n- [ ] A\n- [ ] B" : "thiếu mẫu"
        })
        model.setProjectFolder(folder)
        #expect(model.activePrompt.contains("## Cần bạn chọn")) // Cả khi giao việc qua app ngoài.
        model.select("review")
        await model.runActiveStage()?.value
        model.decide("B", for: try #require(model.activeStage.questions.first))
        model.copyActiveResponse()
        #expect(fakes.copied.last?.hasSuffix("X? → B") == true)
    }

    @Test func resultArrivingWhileEditingSurvivesSave() async {
        let model = makeModel()
        model.setProjectFolder(folder)
        await model.handOffActiveStage()
        var draft = WorkflowDraft(state: model.state)
        draft.selected.title = "Tên mới"
        await inbox.put("về lúc đang sửa", at: .now.addingTimeInterval(1))
        await model.checkResultFiles()
        model.applyEdits(draft.stages)
        #expect(model.activeStage.title == "Tên mới")
        #expect(model.activeStage.response == "về lúc đang sửa")
    }

    // MARK: - Dùng chung với máy khác

    private func sharingModel() async -> WorkflowModel {
        let model = makeModel()
        model.setProjectFolder(folder)
        model.setSharing(true)
        await model.syncSharedWorkflow()
        return model
    }

    @Test func sharingNeedsAFolderAndWritesTheWorkflow() async {
        let unset = makeModel()
        unset.setSharing(true)
        #expect(!unset.isSharing)

        let model = await sharingModel()
        #expect(await sync.file == model.state.shared)
        await model.syncSharedWorkflow()
        #expect(await sync.writes == 1) // Không đổi gì thì không ghi lại.
    }

    @Test func receivesChangesFromAnotherMachineAndSendsLocalOnes() async throws {
        let model = await sharingModel()
        var other = model.state
        other.updateStage("review") { $0.enterResponse("từ máy kia") }
        await sync.put(other.shared)
        model.setResponse("máy này", for: "analyze")
        await model.syncSharedWorkflow()

        #expect(model.state.stages.first { $0.id == "review" }?.response == "từ máy kia")
        #expect(model.state.stages.first { $0.id == "analyze" }?.response == "máy này")
        #expect(model.lastSyncReceived != nil)
        #expect(await sync.file == model.state.shared)
    }

    @Test func togglingEditPermissionDoesNotTouchTheSharedFile() async {
        let model = await sharingModel()
        model.setAllowsEdits(true, for: model.activeStage.id)
        await model.syncSharedWorkflow()
        #expect(model.activeStage.allowsEditsWithoutAsking)
        #expect(await sync.writes == 1)
    }

    @Test func conflictWaitsForChoiceAndKeepsUserText() async throws {
        let model = await sharingModel()
        var other = model.state
        other.updateStage("analyze") { $0.enterResponse("máy kia") }
        await sync.put(other.shared)
        model.setResponse("máy này", for: "analyze")
        await model.syncSharedWorkflow()

        #expect(model.syncConflict?.items.count == 1)
        #expect(model.activeStage.response == "máy này")
        await model.syncSharedWorkflow()
        #expect(await sync.file?.stages.first?.response == "máy kia") // Chưa chọn thì không ghi đè.

        model.resolveSyncConflict(takeRemote: false)
        await model.syncSharedWorkflow()
        #expect(model.syncConflict == nil)
        #expect(await sync.file?.stages.first?.response == "máy này")
    }

    @Test func takingRemoteFromNewRunReplacesLocalRun() async throws {
        let model = await sharingModel()
        var other = model.state
        try other.start(from: .standard)
        await sync.put(other.shared)
        await model.syncSharedWorkflow()
        #expect(model.state.runID == other.runID)
    }

    @Test func unreadableFileStopsSyncWithOneNotice() async {
        let model = await sharingModel()
        await sync.breakFile()
        model.setResponse("mới", for: "analyze")
        await model.syncSharedWorkflow()
        #expect(model.syncProblem != nil)
        #expect(model.notice != nil)
        model.notice = nil
        await model.syncSharedWorkflow()
        #expect(model.notice == nil)
        #expect(await sync.writes == 1)
    }

    @Test func changingFolderTurnsSharingOff() async {
        let model = await sharingModel()
        model.setProjectFolder(URL(filePath: "/tmp/du-an-khac", directoryHint: .isDirectory))
        #expect(!model.isSharing)
    }
}
