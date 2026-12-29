import SwiftUI
import TeamDeskCore

struct AgentLogView: View {
    let log: AgentLog
    let isRunning: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(log.steps) { row($0).id($0.id) }
                    if log.steps.isEmpty {
                        Text(isRunning ? "Đang khởi động…" : "Không có bước nào được ghi lại.").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: log.steps.last?.id) { _, id in
                if let id { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
        .panel()
    }

    private func row(_ step: AgentStep) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                switch step.status {
                case .running: ProgressView().controlSize(.mini)
                case .failed: Image(systemName: "xmark.circle").foregroundStyle(Theme.error).accessibilityLabel("Lỗi")
                case .stopped: Image(systemName: "stop.circle").foregroundStyle(.secondary).accessibilityLabel("Đã dừng")
                case .done: Image(systemName: step.kind.symbol).foregroundStyle(Theme.brand)
                }
            }
            .frame(width: 18)
            if let verb = step.kind.verb {
                Text(verb).foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                Text(step.detail).font(.system(.callout, design: .monospaced)).lineLimit(3).help(step.detail)
            } else {
                Text(step.detail)
            }
        }
        .font(.callout)
        .textSelection(.enabled)
    }
}

private extension AgentStep.Kind {
    var symbol: String {
        switch self {
        case .message: "text.bubble"
        case .read: "doc.text"
        case .search: "magnifyingglass"
        case .edit: "pencil"
        case .command: "terminal"
        case .other: "gearshape"
        }
    }

    var verb: String? {
        switch self {
        case .message: nil
        case .read: "Đọc"
        case .search: "Tìm"
        case .edit: "Sửa"
        case .command: "Chạy"
        case .other: "Dùng"
        }
    }
}
