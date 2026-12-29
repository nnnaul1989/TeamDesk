import AppKit
import SwiftUI
import TeamDeskCore

struct StageDetailView: View {
    enum Tab { case handoff, changes }

    let model: WorkflowModel
    @State private var tab: Tab
    @State private var confirmingUnanswered = false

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
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            switch tab {
            case .handoff: HandoffView(model: model, changeCount: changeCount) { tab = .changes }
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
        }
        .padding(28)
        .confirmationDialog("Còn \(model.activeStage.unansweredQuestions.count) câu chưa chọn", isPresented: $confirmingUnanswered) {
            Button("Vẫn hoàn tất") { model.toggleActiveStageDone() }
            Button("Để mình chọn", role: .cancel) { tab = .handoff }
        } message: {
            Text("Chặng sau sẽ được báo là bạn chưa quyết định các câu này.")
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
            .background(Color.green.opacity(0.08), in: Capsule())
        }
    }
}
