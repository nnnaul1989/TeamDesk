import AppKit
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
        .background(Theme.background)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(Theme.circuit)
                    Text("Team Desk").fontWeight(.semibold)
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await model.checkResultFiles()
                await model.syncSharedWorkflow()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onChange(of: model.pendingPermission) { _, pending in
            // Nảy icon ở Dock khi bạn đang ở app khác.
            if pending != nil { NSApp.requestUserAttention(.criticalRequest) }
        }
        .alert("Máy khác cũng đã sửa luồng này", isPresented: Binding(
            get: { model.syncConflict != nil },
            set: { _ in }
        ), presenting: model.syncConflict) { _ in
            // Nút mặc định khi nhấn Return: không được làm mất chữ vừa gõ ở máy này.
            Button("Giữ bản của máy này") { model.resolveSyncConflict(takeRemote: false) }
                .keyboardShortcut(.defaultAction)
            Button("Dùng bản trong thư mục") { model.resolveSyncConflict(takeRemote: true) }
            Button("Tắt dùng chung", role: .cancel) { model.stopSharingAfterConflict() }
        } message: { conflict in
            Text("Chỗ bị sửa ở cả hai bên:\n" + conflict.items.map { "• \($0)" }.joined(separator: "\n")
                + "\n\nNhững thay đổi không đụng nhau đã được gộp. Bản không được chọn sẽ bị thay ở những chỗ trên.")
        }
        .alert("Team Desk", isPresented: Binding(
            get: { model.notice != nil },
            set: { if !$0 { model.notice = nil } }
        ), presenting: model.notice) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }
}
