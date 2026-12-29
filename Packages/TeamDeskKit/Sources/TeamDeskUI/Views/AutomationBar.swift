import SwiftUI
import TeamDeskCore

/// Trạng thái nhận kết quả tự động và nút chạy agent ngay trong Team Desk.
struct AutomationBar: View {
    let model: WorkflowModel
    let runRequested: () -> Void

    private var stage: HandoffStage { model.activeStage }

    var body: some View {
        HStack(spacing: 12) {
            if let run = model.activeRun, run.stageID == stage.id {
                ProgressView().controlSize(.small)
                Text(model.pendingPermission == nil ? "\(run.agentName) đang chạy" : "\(run.agentName) đang chờ bạn cho phép")
                Text(run.startedAt, style: .timer).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Button("Dừng", systemImage: "stop.fill") { model.cancelRun() }
            } else {
                if model.canRunActiveAgent {
                    Button("Chạy bằng \(model.activeAgentName)", systemImage: "play.fill", action: runRequested)
                        .disabled(model.projectFolder == nil || model.activeRun != nil)
                    Toggle("Tự cho phép sửa file", isOn: Binding(
                        get: { stage.allowsEditsWithoutAsking },
                        set: { model.setAllowsEdits($0, for: stage.id) }
                    ))
                    .help("Tắt: hỏi bạn trước mỗi lần sửa file. Bật: tự sửa file trong thư mục dự án. Lệnh cần quyền thì luôn hỏi.")
                }
                Spacer()
                status.font(.caption).foregroundStyle(.secondary)
            }
        }
        .controlSize(.small)
        .frame(minHeight: 22)
    }

    @ViewBuilder private var status: some View {
        if model.projectFolder == nil {
            Text("Chọn thư mục dự án để nhận kết quả tự động")
        } else if model.activeRun != nil {
            Text("Một chặng khác đang chạy")
        } else if stage.isAwaitingFile {
            Label(stage.response.isEmpty ? "Đang chờ file kết quả" : "Đang theo dõi file kết quả", systemImage: "tray.and.arrow.down")
                .help(ResultFile.relativePath(stageID: stage.id))
        }
    }
}

struct PendingResponseBar: View {
    let model: WorkflowModel

    var body: some View {
        HStack {
            Label("Có kết quả mới. Khung dưới đang giữ nội dung bạn đã nhập.", systemImage: "tray.full")
            Spacer()
            Button("Bỏ qua") { model.resolvePendingResponse(accept: false) }
            Button("Thay bằng kết quả mới") { model.resolvePendingResponse(accept: true) }
        }
        .font(.caption).controlSize(.small)
        .padding(8)
        .background(Theme.warning.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .padding(.bottom, 8)
    }
}
