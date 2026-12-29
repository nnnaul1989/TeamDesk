import AppKit
import SwiftUI
import TeamDeskCore

struct StageDetailView: View {
    enum Tab { case handoff, changes }

    let model: WorkflowModel
    @State private var tab: Tab
    @State private var confirmingUnanswered = false
    @State private var confirmingMissing = false

    init(model: WorkflowModel, tab: Tab = .handoff) {
        self.model = model
        _tab = State(initialValue: tab)
    }

    private var changeCount: Int { model.review.changeSet?.changes.count ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            Picker("Nội dung", selection: $tab) {
                Text("Bàn giao").tag(Tab.handoff)
                Text(changeCount == 0 ? "File thay đổi" : "File thay đổi (\(changeCount))").tag(Tab.changes)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()

            if let pending = model.pendingPermission, tab != .handoff || pending.stageID != model.activeStage.id {
                HStack {
                    Label("\(pending.agentName) đang chờ bạn cho phép", systemImage: "hand.raised.fill")
                    Spacer()
                    Button("Xem") {
                        model.select(pending.stageID)
                        tab = .handoff
                    }
                }
                .padding(10)
                .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            switch tab {
            case .handoff: HandoffView(model: model, changeCount: changeCount, runRequested: requestRun) { tab = .changes }
            case .changes: ChangesView(model: model)
            }

            HStack {
                Button("Copy kết quả", systemImage: "doc.on.doc") { model.copyActiveResponse() }
                    .disabled(model.activeStage.response.isEmpty)
                feedbackMenu
                Spacer()
                Button(model.activeStage.isDone ? "Mở lại chặng" : "Hoàn tất chặng") {
                    if !model.activeStage.isDone, !model.activeStage.unansweredQuestions.isEmpty { confirmingUnanswered = true }
                    else { model.toggleActiveStageDone() }
                }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brandFill)
            }
            // Nút ẩn chỉ để nhận Cmd+Return; đặt ở nền để không chiếm chỗ trong hàng nút.
            .background {
                Button("Chạy agent", systemImage: "play.fill", action: requestRun)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!canRun)
                    .hidden()
            }
        }
        .padding(28)
        .confirmationDialog("Còn \(model.activeStage.unansweredQuestions.count) câu chưa chọn", isPresented: $confirmingUnanswered) {
            Button("Vẫn hoàn tất") { model.toggleActiveStageDone() }
            Button("Để mình chọn", role: .cancel) { tab = .handoff }
        } message: {
            Text("Chặng sau sẽ được báo là bạn chưa quyết định các câu này.")
        }
        .confirmationDialog("Prompt còn thiếu kết quả", isPresented: $confirmingMissing, titleVisibility: .visible) {
            Button("Vẫn chạy") { model.runActiveStage() }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Các chặng chưa có kết quả: \(model.missingPromptStages.map(\.title).joined(separator: ", ")).")
        }
        .task(id: model.activeReviewContext) { await model.review.load(model.activeReviewContext) }
        // Quay lại từ app của agent thì cập nhật ngay.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.review.refresh() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Bấm thẳng thì gửi về chặng liền trước; mũi tên để chọn chặng khác.
    @ViewBuilder private var feedbackMenu: some View {
        let targets = model.state.feedbackTargets
        if let nearest = targets.first {
            Menu("Gửi góp ý về chặng \(targets.count)", systemImage: "arrow.uturn.left") {
                ForEach(Array(targets.enumerated()), id: \.element.id) { offset, target in
                    Button("Chặng \(targets.count - offset): \(target.title)") { sendFeedback(to: target.id) }
                }
            } primaryAction: {
                sendFeedback(to: nearest.id)
            }
            .fixedSize()
            .disabled(!model.canSendFeedback)
            .help("Đưa kết quả này vào prompt của chặng trước để làm lại. Chưa chạy ngay.")
        }
    }

    private func sendFeedback(to stageID: String) {
        model.sendFeedback(to: stageID)
        tab = .handoff
    }

    private var canRun: Bool {
        model.canRunActiveAgent && model.projectFolder != nil && model.activeRun == nil && model.pendingPermission == nil
    }

    private func requestRun() {
        guard canRun else { return }
        if model.missingPromptStages.isEmpty { model.runActiveStage() }
        else { confirmingMissing = true }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 7) {
                SectionLabel("BÀN GIAO HIỆN TẠI")
                Text(model.activeStage.title).font(.largeTitle.weight(.semibold)).tracking(-0.7)
                Text(model.activeStage.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: model.catalog.agent(id: model.activeStage.agentID)?.symbolName ?? "questionmark")
                    .foregroundStyle(Theme.brand)
                Text(model.activeAgentName).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.brand.opacity(0.10), in: Capsule())
        }
    }
}
