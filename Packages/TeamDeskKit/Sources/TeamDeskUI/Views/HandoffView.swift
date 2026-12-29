import SwiftUI
import TeamDeskCore

struct HandoffView: View {
    let model: WorkflowModel
    let changeCount: Int
    let runRequested: () -> Void
    let showChanges: () -> Void
    /// Chặng vừa copy; đổi `copyCount` sẽ khởi động lại đồng hồ 2 giây.
    @State private var copiedStageID: String?
    @State private var copyCount = 0
    @State private var editing = false
    @State private var showsLog = false
    @State private var pendingAction: PendingPromptAction?

    private enum PendingPromptAction { case copy }

    private var stage: HandoffStage { model.activeStage }
    private var questions: [DecisionQuestion] { stage.questions }
    private var log: AgentLog? { model.logs[stage.id] }
    private var isRunning: Bool { model.activeRun?.stageID == stage.id }
    private var copied: Bool { copiedStageID == stage.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let pending = model.pendingPermission, pending.stageID == stage.id {
                PermissionCard(pending: pending, decide: model.decidePermission)
            } else {
                promptSection
            }
            AutomationBar(model: model, runRequested: runRequested).padding(.top, 10)

            HStack {
                if log == nil {
                    SectionLabel("KẾT QUẢ BÀN GIAO")
                } else {
                    Picker("Hiển thị", selection: $showsLog) {
                        Text("Kết quả").tag(false)
                        Text("Tiến trình").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                }
                Spacer()
                if changeCount > 0, !isRunning {
                    Button("Review \(changeCount) file thay đổi", systemImage: "doc.text.magnifyingglass", action: showChanges)
                        .controlSize(.small)
                } else {
                    Text("Tự lưu trên máy này").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 14).padding(.bottom, 8)
            if stage.progress.pendingResponse != nil { PendingResponseBar(model: model) }
            if !questions.isEmpty, !isRunning {
                DecisionCard(model: model, questions: questions).id(stage.id).padding(.bottom, 8)
            }
            if showsLog, let log {
                AgentLogView(log: log, isRunning: isRunning).frame(maxHeight: .infinity)
            } else {
                responseEditor
            }
        }
        // Đang chạy thì xem tiến trình, xong thì về kết quả.
        .onChange(of: isRunning, initial: true) { showsLog = isRunning }
        .onChange(of: stage.id) { showsLog = isRunning }
        .sheet(isPresented: $editing) { WorkflowEditorView(model: model) }
        .task(id: copyCount) {
            guard copyCount > 0 else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { copiedStageID = nil }
        }
    }

    @ViewBuilder private var promptSection: some View {
        HStack {
            Label("Prompt cho \(model.activeAgentName)", systemImage: "text.alignleft").font(.headline)
            Spacer()
            Button("Sửa prompt", systemImage: "pencil") { editing = true }
            Button {
                request(.copy)
            } label: {
                Label(copied ? "Đã copy" : "Copy prompt & mở app", systemImage: copied ? "checkmark" : "arrow.up.forward.app")
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brandFill)
            .disabled(model.isHandingOff)
        }
        Text(model.projectFolder == nil
            ? "Nút này chép prompt rồi mở app đã chọn. Trong app đó, dán prompt và gửi; sau đó dán câu trả lời vào khung bên dưới."
            : "Nút này chép prompt rồi mở app đã chọn. Dán và gửi trong app đó; câu trả lời sẽ tự hiện bên dưới khi agent ghi xong file kết quả.")
            .font(.caption).foregroundStyle(.secondary).padding(.top, 5).padding(.bottom, 10)
        if let feedback = stage.progress.feedback {
            HStack {
                Label("Prompt đã kèm góp ý từ “\(feedback.sourceTitle)”", systemImage: "arrow.uturn.left")
                Spacer()
                Button("Bỏ góp ý") { model.discardFeedback() }
                    .disabled(model.activeRun != nil)
            }
            .font(.callout).controlSize(.small)
            .padding(8)
            .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .padding(.bottom, 8)
        }
        if let previous = model.state.unusedPreviousStage {
            HStack {
                Label("Prompt chưa có kết quả và lựa chọn từ “\(previous.title)”", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                Spacer()
                Button("Chèn vào prompt") { model.insertPreviousResult() }
                    .help("Thêm biến {{\(previous.id)}} vào prompt mẫu. Prompt sẽ tự đổi theo kết quả và lựa chọn mới nhất của chặng đó.")
            }
            .font(.callout).controlSize(.small)
            .padding(8)
            .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            .padding(.bottom, 8)
        }
        if !model.missingPromptStages.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("Chưa có kết quả từ:")
                ForEach(model.missingPromptStages) { missing in
                    Button(missing.title) { model.select(missing.id) }.buttonStyle(.link).font(.caption)
                }
            }
            .font(.caption).foregroundStyle(Theme.warning).padding(.bottom, 7)
        }
        ScrollView {
            Text(model.activePrompt)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
        }
        // Nhường chỗ cho khung chọn phương án khi cửa sổ thấp.
        .frame(minHeight: questions.isEmpty ? 170 : 40, maxHeight: questions.isEmpty ? 170 : 100)
        .panel()
    }

    private func request(_ action: PendingPromptAction) {
        pendingAction = action
        performPendingAction()
    }

    private func performPendingAction() {
        let action = pendingAction
        pendingAction = nil
        switch action {
        case .copy: copiedStageID = stage.id; copyCount += 1; Task { await model.handOffActiveStage() }
        case nil: break
        }
    }

    private var responseEditor: some View {
        let stageID = stage.id
        return TextEditor(text: Binding(
            get: { model.state.stages.first { $0.id == stageID }?.response ?? "" },
            set: { model.setResponse($0, for: stageID) }
        ))
        // Mỗi chặng một editor riêng, để Cmd+Z không kéo chữ của chặng khác sang.
        .id(stageID)
        .font(.system(.body, design: .rounded))
        .scrollContentBackground(.hidden)
        .padding(8)
        .overlay(alignment: .topLeading) {
            if stage.response.isEmpty {
                Text("Dán câu trả lời của \(model.activeAgentName) vào đây…")
                    .foregroundStyle(.tertiary).padding(.leading, 13).padding(.top, 8).allowsHitTesting(false)
            }
        }
        .panel()
        .frame(maxHeight: .infinity)
    }
}
