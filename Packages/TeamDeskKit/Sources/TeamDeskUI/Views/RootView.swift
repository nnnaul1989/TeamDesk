import SwiftUI
import TeamDeskCore

public struct RootView: View {
    @Bindable private var model: WorkflowModel

    public init(model: WorkflowModel) {
        self.model = model
    }

    public var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model)
            Rectangle().fill(Theme.separator).frame(width: 1)
            StageDetailView(model: model)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(.green)
                    Text("Team Desk").fontWeight(.semibold)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await model.checkResultFiles()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .alert("Team Desk", isPresented: Binding(
            get: { model.notice != nil },
            set: { if !$0 { model.notice = nil } }
        ), presenting: model.notice) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }
}
