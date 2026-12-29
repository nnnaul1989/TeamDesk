import AppKit
import SwiftUI
import TeamDeskCore

struct StageDetailView: View {
    enum Tab { case handoff, changes }

    let model: WorkflowModel
    @State private var tab: Tab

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
                Spacer()
                Button(model.activeStage.isDone ? "Mở lại chặng" : "Hoàn tất chặng") { model.toggleActiveStageDone() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brandFill)
            }
        }
        .padding(28)
        .task(id: model.activeReviewContext) { await model.review.load(model.activeReviewContext) }
        // Quay lại từ app của agent thì cập nhật ngay.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.review.refresh() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
