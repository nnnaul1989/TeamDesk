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
    func captureBaseline(stageID: String, root: URL) { captures.append(stageID) }
    func hasBaseline(stageID: String, root: URL) -> Bool { captures.contains(stageID) }
    func changes(stageID: String, root: URL) -> ChangeSet? {
        guard captures.contains(stageID) else { return nil }
        return ChangeSet(baselineDate: .distantPast, changes: [.init(path: "\(stageID).txt", kind: .modified)])
    }
    func diff(for change: FileChange, stageID: String, root: URL) -> FileDiff { .unavailable(change.path) }
}

private actor FakeInbox: ResultReceiving {
    var result: ReceivedResult?
    func put(_ text: String, at date: Date) { result = ReceivedResult(text: text, modified: date) }
    func result(stageID: String, root: URL, after date: Date) -> ReceivedResult? {
        result.flatMap { $0.modified > date ? $0 : nil }
    }
}

private struct FakeRunner: AgentRunning {
    var answer: @Sendable (String, AgentAccess) async throws -> String = { prompt, _ in prompt }
    func supports(_ agent: Agent) -> Bool { agent.id != "antigravity" }
    func run(_ agent: Agent, prompt: String, in root: URL, access: AgentAccess, onEvent: @escaping @Sendable (AgentEvent) -> Void) async throws -> String {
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
    private let folder = URL(filePath: "/tmp/du-an", directoryHint: .isDirectory)

    private func makeModel(delay: Duration = .seconds(60), runner: FakeRunner = FakeRunner()) -> WorkflowModel {
        WorkflowModel(store: fakes, templateStore: fakes, launcher: fakes, clipboard: fakes, files: fakes, tracker: tracker, inbox: inbox, runner: runner, saveDelay: delay)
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
        let model = makeModel(runner: FakeRunner { _, access in access == .editFiles ? "sửa" : "đọc" })
        #expect(!model.canRunActiveAgent)
        model.setProjectFolder(folder)
        model.select("build")
        let first = model.runActiveStage()
        #expect(model.runActiveStage() == nil) // Mỗi lúc một agent.
        model.select("review")
        await first?.value
        #expect(model.state.stages[2].response == "đọc")
        #expect(model.activeStage.response.isEmpty)
        #expect(model.activeRun == nil)
        #expect(await tracker.captures == ["build"])

        model.select("build")
        model.setCanEditFiles(true, for: "build")
        await model.runActiveStage()?.value
        #expect(model.activeStage.response == "sửa")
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
}
