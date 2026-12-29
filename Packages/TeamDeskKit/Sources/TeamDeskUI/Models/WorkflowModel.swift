import Foundation
import Observation
import TeamDeskCore

public struct AgentRun: Equatable, Sendable {
    public let stageID: String
    public let agentName: String
    public let startedAt: Date
}

/// Nối luật trong `WorkflowState` với giao diện và các dịch vụ hệ thống.
@MainActor
@Observable
public final class WorkflowModel {
    public private(set) var state: WorkflowState {
        didSet { if state != oldValue { scheduleSave() } }
    }
    /// Lỗi cần báo cho người dùng.
    public var notice: String?
    public private(set) var isHandingOff = false
    /// Mỗi lúc chỉ chạy một agent, để hai agent không cùng sửa một thư mục.
    public private(set) var activeRun: AgentRun?
    /// Tiến trình lần chạy gần nhất của từng chặng. Không lưu xuống đĩa.
    private(set) var logs: [String: AgentLog] = [:]

    public let catalog: AgentCatalog
    public let review: ChangeReviewModel
    public let templates: TemplateLibraryModel

    @ObservationIgnored private let store: any WorkflowStoring
    @ObservationIgnored private let launcher: any AgentLaunching
    @ObservationIgnored private let clipboard: any ClipboardWriting
    @ObservationIgnored private let files: any FileOpening
    @ObservationIgnored private let inbox: any ResultReceiving
    @ObservationIgnored private let runner: any AgentRunning
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private let renderer: PromptRenderer
    @ObservationIgnored private let saveDelay: Duration
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    public init(
        catalog: AgentCatalog = .standard,
        store: any WorkflowStoring,
        templateStore: any TemplateStoring,
        launcher: any AgentLaunching,
        clipboard: any ClipboardWriting,
        files: any FileOpening,
        tracker: any ChangeTracking,
        inbox: any ResultReceiving,
        runner: any AgentRunning,
        saveDelay: Duration = .milliseconds(400)
    ) {
        self.catalog = catalog
        self.store = store
        self.launcher = launcher
        self.clipboard = clipboard
        self.files = files
        self.inbox = inbox
        self.runner = runner
        self.saveDelay = saveDelay
        renderer = PromptRenderer(catalog: catalog)
        review = ChangeReviewModel(tracker: tracker, files: files)
        templates = TemplateLibraryModel(store: templateStore)
        do {
            state = try store.load() ?? .standard
        } catch {
            state = .standard
            notice = error.localizedDescription
        }
        if let problem = templates.loadProblem {
            notice = [notice, problem].compactMap { $0 }.joined(separator: "\n\n")
        }
    }

    // MARK: - Đọc

    public var activeStage: HandoffStage { state.activeStage }
    /// Prompt để dán vào app của agent, kèm yêu cầu ghi file kết quả khi đã có thư mục dự án.
    public var activePrompt: String {
        renderer.render(state.activeStage, in: state)
            + (projectFolder.map { ChangeNotes.instruction + ResultFile.instruction(stageID: state.activeStageID, root: $0) } ?? "")
    }
    public var canRunActiveAgent: Bool { catalog.agent(id: activeStage.agentID).map(runner.supports) ?? false }
    public var activeAgentName: String { catalog.name(for: state.activeStage.agentID) }
    public var projectFolder: URL? { state.projectPath.map { URL(filePath: $0, directoryHint: .isDirectory) } }

    /// Ngữ cảnh theo dõi file của chặng đang chọn; `nil` khi chưa chọn thư mục.
    var activeReviewContext: ReviewContext? {
        projectFolder.map { ReviewContext(stageID: state.trackingID(for: state.activeStageID), root: $0) }
    }

    // MARK: - Sửa luồng và mẫu

    func applyEdits(_ stages: [HandoffStage]) {
        attempt { try state.replaceStages(stages) }
        if let run = activeRun, !state.stages.contains(where: { $0.id == run.stageID }) { cancelRun() }
    }

    /// Xóa câu trả lời và trạng thái hiện tại, giữ thư mục dự án.
    func start(from template: WorkflowTemplate) {
        cancelRun()
        logs = [:]
        attempt { try state.start(from: template) }
    }

    func saveAsTemplate(named name: String) {
        attempt { try templates.save(name: name, stages: state.stages) }
    }

    func deleteTemplate(_ template: WorkflowTemplate) {
        attempt { try templates.delete(template) }
    }

    private func attempt(_ action: () throws -> Void) {
        do { try action() } catch { notice = "Không thực hiện được: \(error.localizedDescription)" }
    }

    // MARK: - Thao tác

    public func select(_ stageID: String) { state.select(stageID) }
    public func toggleActiveStageDone() { state.toggleActiveStageDone() }
    public func assign(_ agentID: String, to stageID: String) { state.updateStage(stageID) { $0.agentID = agentID } }
    public func setResponse(_ text: String, for stageID: String) { state.updateStage(stageID) { $0.enterResponse(text) } }
    func setCanEditFiles(_ allowed: Bool, for stageID: String) { state.updateStage(stageID) { $0.canEditFiles = allowed } }
    func resolvePendingResponse(accept: Bool) {
        state.updateStage(state.activeStageID) { $0.resolvePendingResponse(accept: accept) }
    }

    public func setProjectFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard path != state.projectPath else { return }
        state.projectPath = path
        // File kết quả đang chờ nằm ở thư mục cũ.
        for stage in state.stages { state.updateStage(stage.id) { $0.awaitFile(since: nil) } }
    }

    public func openProjectFolder() {
        if let projectFolder { files.openFolder(projectFolder) }
    }

    public func copyActiveResponse() { clipboard.copy(activeStage.response) }

    /// Copy prompt, đặt mốc theo dõi file nếu chặng chưa có, rồi mở app của agent.
    public func handOffActiveStage() async {
        guard !isHandingOff else { return }
        isHandingOff = true
        defer { isHandingOff = false }

        let stage = activeStage
        clipboard.copy(activePrompt)
        state.updateStage(stage.id) {
            $0.isDone = false // Giao lại việc nghĩa là làm lại chặng này.
            if projectFolder != nil { $0.awaitFile(since: .now) }
        }
        var problems = [await baselineProblem(activeReviewContext)].compactMap { $0 }
        do {
            if let agent = catalog.agent(id: stage.agentID) { try await launcher.launch(agent) }
        } catch {
            problems.append("\(error.localizedDescription) Prompt đã được copy, bạn có thể dán thủ công.")
        }
        if !problems.isEmpty { notice = problems.joined(separator: "\n\n") }
    }

    private func baselineProblem(_ context: ReviewContext?) async -> String? {
        guard let context else { return nil }
        do {
            try await review.ensureBaseline(context)
            return nil
        } catch {
            return "Chưa đặt được mốc theo dõi file. \(error.localizedDescription)"
        }
    }

    // MARK: - Nhận kết quả từ file

    /// Gọi lặp lại từ giao diện. Không đụng ổ đĩa khi không có chặng nào đang chờ.
    func checkResultFiles() async {
        guard let root = projectFolder else { return }
        let runID = state.runID
        var received = false
        for stage in state.stages where stage.isAwaitingFile {
            guard let since = stage.progress.awaitingFileSince,
                  let result = await inbox.result(stageID: stage.id, root: root, after: since),
                  root == projectFolder, runID == state.runID else { continue }
            state.updateStage(stage.id) {
                // Bỏ qua nếu vừa giao lại việc trong lúc đọc file.
                guard $0.progress.awaitingFileSince == since else { return }
                $0.receiveResponse(result.text)
                // Tiếp tục theo dõi: agent có thể ghi lại sau khi được hỏi thêm.
                $0.awaitFile(since: result.modified)
                received = true
            }
        }
        if received { await review.refresh() }
    }

    // MARK: - Chạy agent trong Team Desk

    @discardableResult
    func runActiveStage() -> Task<Void, Never>? {
        let stage = activeStage
        guard activeRun == nil, let root = projectFolder, let agent = catalog.agent(id: stage.agentID), runner.supports(agent) else { return nil }
        let access: AgentAccess = stage.canEditFiles ? .editFiles : .readOnly
        let prompt = renderer.render(stage, in: state) + (access == .editFiles ? ChangeNotes.instruction : "")
        let context = activeReviewContext
        let runID = state.runID
        let run = AgentRun(stageID: stage.id, agentName: agent.name, startedAt: .now)
        activeRun = run
        logs[stage.id] = AgentLog()
        state.updateStage(stage.id) {
            $0.isDone = false
            $0.awaitFile(since: nil)
        }

        let task = Task { [runner] in
            var problems = [await baselineProblem(context)].compactMap { $0 }
            // Qua AsyncStream để các bước hiện đúng thứ tự.
            let (events, sink) = AsyncStream.makeStream(of: AgentEvent.self)
            let logging = Task { for await event in events { logs[stage.id]?.apply(event) } }
            do {
                let answer = try await runner.run(agent, prompt: prompt, in: root, access: access) { sink.yield($0) }
                if runID == state.runID { state.updateStage(stage.id) { $0.receiveResponse(answer) } }
            } catch {
                // Người dùng tự dừng thì không cần báo lỗi.
                if !Task.isCancelled { problems.append("\(agent.name) chưa chạy xong. \(error.localizedDescription)") }
            }
            sink.finish()
            await logging.value
            logs[stage.id]?.close()
            if activeRun == run {
                activeRun = nil
                runTask = nil
            }
            if !problems.isEmpty { notice = problems.joined(separator: "\n\n") }
            await review.refresh()
        }
        runTask = task
        return task
    }

    /// `activeRun` chỉ về `nil` khi agent đã dừng hẳn.
    public func cancelRun() { runTask?.cancel() }

    // MARK: - Lưu

    /// Gộp các lần gõ phím liên tiếp thành một lần ghi.
    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            if !Task.isCancelled { self?.saveNow() }
        }
    }

    /// Gọi trước khi app thoát để không mất những ký tự cuối.
    public func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try store.save(state)
        } catch {
            notice = "Không lưu được: \(error.localizedDescription)"
        }
    }
}
