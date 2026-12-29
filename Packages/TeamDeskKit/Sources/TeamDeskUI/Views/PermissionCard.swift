import SwiftUI
import TeamDeskCore

/// Hỏi người dùng khi agent muốn sửa file hoặc chạy lệnh. Không gán phím Return
/// cho nút nào, để không vô tình cho phép trong lúc đang gõ.
struct PermissionCard: View {
    let pending: PendingPermission
    let decide: (PermissionDecision) -> Void

    private var request: PermissionRequest { pending.request }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("\(pending.agentName) muốn \(request.kind.action)", systemImage: "hand.raised.fill")
                .font(.headline)
            if request.isOutsideProject {
                Label("Nằm ngoài thư mục dự án hoặc không rõ vị trí", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.warning)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(request.detail.isEmpty ? "(Agent không cho biết chi tiết)" : request.detail)
                        .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    if let reason = request.reason, !reason.isEmpty {
                        Text(reason).font(.callout).foregroundStyle(.secondary)
                    }
                    if !request.preview.isEmpty { DiffLines(lines: request.preview) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(maxHeight: 170)
            .panel()
            HStack {
                Button("Từ chối") { decide(.deny) }
                Spacer()
                if PermissionMemory.canRemember(request) {
                    Button(request.kind == .edit ? "Cho phép mọi lần sửa file" : "Luôn cho phép lệnh này") { decide(.allowSimilar) }
                        .help("Chỉ áp dụng cho lượt chạy này")
                }
                Button("Cho phép") { decide(.allow) }.buttonStyle(.borderedProminent).tint(Theme.brandFill)
            }
        }
        .padding(14)
        .background(Theme.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.warning.opacity(0.5), lineWidth: 1))
    }
}

private extension PermissionRequest.Kind {
    var action: String {
        switch self {
        case .edit: "sửa file"
        case .command: "chạy lệnh"
        case .other: "dùng công cụ"
        }
    }
}
