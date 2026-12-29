import Foundation
import Observation
import TeamDeskCore

public struct AgentRun: Equatable, Sendable {
    public let stageID: String
    public let agentName: String
    public let startedAt: Date
}

public struct PendingPermission: Equatable, Sendable {
    public let stageID: String
    public let agentName: String
    public let request: PermissionRequest
}

/// Việc khôi phục đang chờ xác nhận. Giữ cố định danh sách file và chặng lúc bấm nút,
/// vì danh sách trên màn hình có thể tự làm mới trong lúc hộp xác nhận đang mở.
struct RestoreRequest: Equatable {
    let changes: [FileChange]
    let context: ReviewContext

    var summary: String {
        func section(_ title: String, _ files: [FileChange]) -> String? {
            guard !files.isEmpty else { return nil }
            let more = files.count > 8 ? "\n… và \(files.count - 8) file khác" : ""
            return title + "\n" + files.prefix(8).map { "• \($0.path)" }.joined(separator: "\n") + more
        }
        return [
            section("Ghi lại nội dung tại mốc, mất mọi thay đổi sau đó:", changes.filter { $0.kind != .added }),
            section("Chuyển vào Thùng rác vì được thêm sau mốc:", changes.filter { $0.kind == .added }),
        ].compactMap { $0 }.joined(separator: "\n\n")
    }
}

/// File dùng chung và máy này cùng sửa một chỗ, chờ người dùng chọn.
public struct SyncConflict: Equatable, Sendable {
    let remote: SharedWorkflow
    let root: URL
    /// Tên các mục xung đột lúc phát hiện, để hiện trong hộp hỏi.
    public let items: [String]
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
    /// Câu hỏi quyền đang chờ người dùng trả lời.
    public private(set) var pendingPermission: PendingPermission?
    /// Tiến trình lần chạy gần nhất của từng chặng. Không lưu xuống đĩa.
    private(set) var logs: [String: AgentLog] = [:]
    /// Xung đột với file dùng chung; trong lúc chờ thì không đồng bộ.
    public private(set) var syncConflict: SyncConflict?
    /// Lý do không đồng bộ được ở lần gần nhất.
    public private(set) var syncProblem: String?
    /// Lần gần nhất nhận thay đổi từ máy khác.
    public private(set) var lastSyncReceived: Date?

    public let catalog: AgentCatalog
    public let review: ChangeReviewModel
    public let templates: TemplateLibraryModel

    @ObservationIgnored private let store: any WorkflowStoring
    @ObservationIgnored private let launcher: any AgentLaunching
    @ObservationIgnored private let clipboard: any ClipboardWriting
    @ObservationIgnored private let files: any FileOpening
    @ObservationIgnored private let inbox: any ResultReceiving
    @ObservationIgnored private let runner: any AgentRunning
    @ObservationIgnored private let sync: any SharedWorkflowSyncing
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var permissionReply: CheckedContinuation<PermissionDecision, Never>?
    @ObservationIgnored private var permissionMemory = PermissionMemory()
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
        sync: any SharedWorkflowSyncing,
        saveDelay: Duration = .milliseconds(400)
    ) {
        self.catalog = catalog
        self.store = store
        self.launcher = launcher
        self.clipboard = clipboard
        self.files = files
        self.inbox = inbox
        self.runner = runner
        self.sync = sync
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
    /// Các mục mà app đọc được từ câu trả lời.
    private static let answerFormat = DecisionQuestion.instruction + ChangeNotes.instruction
    /// Prompt để dán vào app của agent, kèm yêu cầu ghi file kết quả khi đã có thư mục dự án.
    public var activePrompt: String {
        renderer.render(state.activeStage, in: state)
            + (projectFolder.map { Self.answerFormat + ResultFile.instruction(stageID: state.activeStageID, root: $0) } ?? "")
    }
    public var canRunActiveAgent: Bool { catalog.agent(id: activeStage.agentID).map(runner.supports) ?? false }
    public var activeAgentName: String { catalog.name(for: state.activeStage.agentID) }
    public var missingPromptStages: [HandoffStage] { PromptRenderer.missingResponses(in: state.activeStage.promptTemplate, stages: state.stages) }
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
        Task { await pruneSnapshotsOutsideCurrentRun(olderThan: nil) }
    }

    /// Xóa mọi mốc, kể cả của chặng hiện tại. Agent đang chạy thì không dọn, vì mốc của nó đang được dùng.
    func pruneAllSnapshots() async {
        guard activeRun == nil else { return }
        do {
            try await review.pruneSnapshots()
        } catch {
            notice = "Không dọn được snapshot. \(error.localizedDescription)"
        }
    }

    public func pruneOldSnapshotsOnLaunch() async {
        await pruneSnapshotsOutsideCurrentRun(olderThan: .now.addingTimeInterval(-7 * 24 * 60 * 60))
    }

    private func pruneSnapshotsOutsideCurrentRun(olderThan: Date?) async {
        try? await review.pruneSnapshots(keeping: state.stages.map { state.trackingID(for: $0.id) }, root: projectFolder, olderThan: olderThan)
    }

    func restoreRequest(for changes: [FileChange]) -> RestoreRequest? {
        guard !changes.isEmpty else { return nil }
        return activeReviewContext.map { RestoreRequest(changes: changes, context: $0) }
    }

    func restore(_ request: RestoreRequest) async {
        guard activeRun == nil, request.context == activeReviewContext else {
            notice = "Chưa khôi phục: agent đang chạy hoặc bạn đã chuyển sang chặng khác."
            return
        }
        let failures = await review.restore(request.changes, in: request.context)
        let restored = "Đã khôi phục \(request.changes.count - failures.count) file về mốc."
        notice = failures.isEmpty ? restored : restored + "\n\nKhông khôi phục được: \(failures.joined(separator: ", "))"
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
    /// Chọn chặng theo thứ tự đang hiển thị, dùng chỉ số bắt đầu từ 1.
    public func selectStage(at position: Int) {
        guard position > 0, state.stages.indices.contains(position - 1) else { return }
        select(state.stages[position - 1].id)
    }
    public func toggleActiveStageDone() { state.toggleActiveStageDone() }
    public func assign(_ agentID: String, to stageID: String) { state.updateStage(stageID) { $0.agentID = agentID } }
    public func setResponse(_ text: String, for stageID: String) { state.updateStage(stageID) { $0.enterResponse(text) } }
    func setAllowsEdits(_ allowed: Bool, for stageID: String) { state.updateStage(stageID) { $0.allowsEditsWithoutAsking = allowed } }
    /// Không gửi khi agent đang chạy: câu trả lời có thể sắp đổi.
    var canSendFeedback: Bool { activeRun == nil && !activeStage.response.isEmpty && !state.feedbackTargets.isEmpty }
    func sendFeedback(to stageID: String) {
        guard canSendFeedback else { return }
        state.sendFeedback(to: stageID)
    }
    func decide(_ answer: String, for question: DecisionQuestion) { state.updateStage(state.activeStageID) { $0.decide(answer, for: question) } }
    /// Đã chọn đủ và không có agent nào đang chạy.
    var canFollowUpOnDecisions: Bool {
        activeRun == nil && !isHandingOff && !activeStage.questions.isEmpty && activeStage.unansweredQuestions.isEmpty
    }
    /// Agent chạy được ngay trong app; nếu không thì phải copy prompt sang app của agent.
    var runsActiveStageInApp: Bool { canRunActiveAgent && projectFolder != nil }
    /// Chỉ chuẩn bị prompt; nơi gọi quyết định chạy hay copy.
    func followUpOnDecisions() {
        guard canFollowUpOnDecisions else { return }
        state.followUpOnDecisions()
    }
    func setOmitsPreviousResult(_ omits: Bool) { state.updateStage(state.activeStageID) { $0.omitsPreviousResult = omits } }
    func insertPreviousResult() { state.insertPreviousResult() }
    func discardFeedback() { state.updateStage(state.activeStageID) { $0.discardFeedback() } }
    func resolvePendingResponse(accept: Bool) {
        state.updateStage(state.activeStageID) { $0.resolvePendingResponse(accept: accept) }
    }

    public func setProjectFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard path != state.projectPath else { return }
        state.projectPath = path
        // Thư mục mới có thể là dự án khác, nên phải bật lại dùng chung.
        state.sharing = nil
        syncConflict = nil
        syncProblem = nil
        // File kết quả đang chờ nằm ở thư mục cũ.
        for stage in state.stages { state.updateStage(stage.id) { $0.awaitFile(since: nil) } }
    }

    public func openProjectFolder() {
        if let projectFolder { files.openFolder(projectFolder) }
    }

    public func copyActiveResponse() { clipboard.copy(activeStage.handoffText) }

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

    // MARK: - Dùng chung với máy khác

    public var isSharing: Bool { state.sharing != nil }

    /// Bật thì đồng bộ ngay; nếu thư mục đã có luồng khác thì hỏi trước khi ghi đè.
    func setSharing(_ enabled: Bool) {
        guard projectFolder != nil, enabled != isSharing else { return }
        state.sharing = enabled ? SharingState() : nil
        syncConflict = nil
        syncProblem = nil
        lastSyncReceived = nil
        if enabled { Task { await syncSharedWorkflow() } }
    }

    /// Gọi lặp lại từ giao diện: nhận thay đổi từ file, gộp, rồi ghi phần của máy này.
    func syncSharedWorkflow() async {
        guard let root = projectFolder, isSharing, syncConflict == nil, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let remote: SharedWorkflow?
        do {
            remote = try await sync.read(root: root)
        } catch {
            reportSyncProblem(error.localizedDescription)
            return
        }
        // Người dùng có thể đã đổi thư mục hoặc tắt dùng chung trong lúc đọc.
        guard root == projectFolder, let base = state.sharing.map(\.base), syncConflict == nil else { return }

        if let remote, remote != base {
            let merge = SharedMerge(local: state.shared, base: base, remote: remote)
            guard !merge.hasConflicts else {
                syncConflict = SyncConflict(remote: remote, root: root, items: merge.conflicts)
                return
            }
            if merge.takingRemote != state.shared { lastSyncReceived = .now }
            apply(merge.takingRemote, syncedWith: remote)
        }

        let local = state.shared
        guard local != state.sharing?.base || remote == nil else {
            syncProblem = nil
            return
        }
        do {
            try await sync.write(local, root: root)
            if root == projectFolder, isSharing { state.sharing?.base = local }
            syncProblem = nil
        } catch {
            reportSyncProblem("Không ghi được \(SharedWorkflow.relativePath). \(error.localizedDescription)")
        }
    }

    /// Gộp lại với trạng thái hiện tại, vì kết quả có thể đã về trong lúc hộp hỏi đang mở.
    func resolveSyncConflict(takeRemote: Bool) {
        guard let conflict = syncConflict else { return }
        syncConflict = nil
        guard conflict.root == projectFolder, let base = state.sharing.map(\.base) else { return }
        let merge = SharedMerge(local: state.shared, base: base, remote: conflict.remote)
        let merged = takeRemote ? merge.takingRemote : merge.keepingLocal
        if merged != state.shared { lastSyncReceived = .now }
        apply(merged, syncedWith: conflict.remote)
        Task { await syncSharedWorkflow() }
    }

    /// Tắt dùng chung thay vì chọn bên nào thắng.
    func stopSharingAfterConflict() {
        syncConflict = nil
        setSharing(false)
    }

    private func apply(_ merged: SharedWorkflow, syncedWith remote: SharedWorkflow) {
        if merged.runID != state.runID {
            // Máy khác bắt đầu lượt mới: kết quả của lượt đang chạy ở đây không còn chỗ dùng.
            cancelRun()
            logs = [:]
        }
        if merged != state.shared { attempt { try state.adopt(merged) } }
        state.sharing?.base = remote
        if let run = activeRun, !state.stages.contains(where: { $0.id == run.stageID }) { cancelRun() }
    }

    private func reportSyncProblem(_ problem: String) {
        // Chỉ bật hộp thông báo khi lỗi mới xuất hiện, không lặp lại mỗi lần kiểm tra.
        if syncProblem != problem { notice = problem }
        syncProblem = problem
    }

    // MARK: - Chạy agent trong Team Desk

    @discardableResult
    func runActiveStage() -> Task<Void, Never>? {
        let stage = activeStage
        guard activeRun == nil, let root = projectFolder, let agent = catalog.agent(id: stage.agentID), runner.supports(agent) else { return nil }
        let access: AgentAccess = stage.allowsEditsWithoutAsking ? .autoEdit : .ask
        let prompt = renderer.render(stage, in: state) + Self.answerFormat
        let context = activeReviewContext
        let runID = state.runID
        let run = AgentRun(stageID: stage.id, agentName: agent.name, startedAt: .now)
        activeRun = run
        permissionMemory = PermissionMemory()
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
                let answer = try await runner.run(agent, prompt: prompt, in: root, access: access) {
                    sink.yield($0)
                } onPermission: { [weak self] request in
                    await self?.askPermission(request, for: run) ?? .deny
                }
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
    public func cancelRun() {
        runTask?.cancel()
        decidePermission(.deny) // Để agent không đứng chờ câu trả lời.
    }

    private func askPermission(_ request: PermissionRequest, for run: AgentRun) async -> PermissionDecision {
        if Task.isCancelled { return .deny }
        if permissionMemory.allows(request) { return .allow }
        return await withCheckedContinuation { continuation in
            permissionReply = continuation
            pendingPermission = PendingPermission(stageID: run.stageID, agentName: run.agentName, request: request)
        }
    }

    func decidePermission(_ decision: PermissionDecision) {
        guard let reply = permissionReply, let pending = pendingPermission else { return }
        if decision == .allowSimilar { permissionMemory.remember(pending.request) }
        permissionReply = nil
        pendingPermission = nil
        reply.resume(returning: decision)
    }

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
