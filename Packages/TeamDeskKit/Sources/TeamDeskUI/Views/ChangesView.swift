import SwiftUI
import TeamDeskCore

struct ChangesView: View {
    let model: WorkflowModel
    @State private var confirmingReset = false
    @State private var restoring: RestoreRequest?
    @State private var blockedRestorePaths: Set<String> = []

    private var review: ChangeReviewModel { model.review }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .confirmationDialog("Đặt lại mốc so sánh?", isPresented: $confirmingReset) {
                Button("Đặt lại mốc", role: .destructive) { Task { await review.resetBaseline() } }
            } message: {
                Text("Danh sách thay đổi hiện tại của chặng này sẽ mất. File trong dự án không bị đụng tới.")
            }
            .confirmationDialog("Khôi phục \(restoring?.changes.count ?? 0) file về mốc?", isPresented: isPresent($restoring), presenting: restoring) { request in
                Button("Khôi phục", role: .destructive) { Task { await model.restore(request) } }
                Button("Hủy", role: .cancel) {}
            } message: { request in
                Text(request.summary)
            }
            .task(id: review.changeSet) {
                guard let context = model.activeReviewContext, let changes = review.changeSet?.changes else { blockedRestorePaths = []; return }
                blockedRestorePaths = Set(await review.unrestorablePaths(changes, in: context))
            }
    }

    @ViewBuilder private var content: some View {
        if model.projectFolder == nil {
            ContentUnavailableView("Chưa chọn thư mục dự án", systemImage: "folder.badge.questionmark",
                                   description: Text("Chọn thư mục ở cột bên trái để theo dõi file mà agent sửa."))
        } else if let error = review.errorMessage {
            ContentUnavailableView {
                Label("Không đọc được thay đổi", systemImage: "exclamationmark.triangle")
            } description: { Text(error) } actions: {
                Button("Thử lại") { Task { await review.refresh() } }
            }
        } else if let set = review.changeSet {
            VStack(alignment: .leading, spacing: 10) {
                toolbar(set)
                if !blockedRestorePaths.isEmpty {
                    Label("Không thể khôi phục cả chặng: thiếu nội dung cũ hoặc đường dẫn không an toàn cho \(blockedRestorePaths.count) file.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if set.changes.isEmpty {
                    ContentUnavailableView("Chưa có file nào thay đổi", systemImage: "checkmark.circle",
                                           description: Text("Danh sách tự cập nhật khi bạn quay lại Team Desk."))
                } else {
                    HStack(spacing: 0) {
                        fileList(set.changes).frame(width: 230)
                        Rectangle().fill(Theme.separator).frame(width: 1)
                        VStack(spacing: 0) {
                            explanation(set.changes)
                            DiffView(diff: review.diff)
                        }
                    }
                    .panel()
                }
            }
        } else if review.isLoading {
            ProgressView()
        } else {
            ContentUnavailableView {
                Label("Chặng này chưa có mốc so sánh", systemImage: "flag")
            } description: {
                Text("Mốc được đặt tự động khi bạn bấm “Copy prompt & mở app”. File sửa trước đó không được tính.")
            } actions: {
                Button("Đặt mốc ngay") { Task { await review.resetBaseline() } }
            }
        }
    }

    private func toolbar(_ set: ChangeSet) -> some View {
        HStack {
            Text("\(set.changes.count) file đổi từ \(set.baselineDate.formatted(date: .numeric, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            if review.isLoading { ProgressView().controlSize(.mini) }
            Spacer()
            Button("Mở trong editor", systemImage: "square.and.pencil") { Task { await review.openSelectedInEditor() } }
                .disabled(review.selected == nil || review.selected?.kind == .deleted)
            Button("Hiện trong Finder", systemImage: "folder") { review.revealSelected() }
                .disabled(review.selected == nil)
            Button("Khôi phục file…", systemImage: "arrow.uturn.backward") { restoring = review.selected.flatMap { model.restoreRequest(for: [$0]) } }
                .disabled(model.activeRun != nil || review.selected == nil || blockedRestorePaths.contains(review.selected?.path ?? ""))
            Button("Khôi phục chặng…", systemImage: "arrow.uturn.backward") { restoring = model.restoreRequest(for: set.changes) }
                .disabled(model.activeRun != nil || set.changes.isEmpty || !blockedRestorePaths.isEmpty)
            Menu("Thêm", systemImage: "ellipsis") {
                Button("Làm mới") { Task { await review.refresh() } }
                Button("Đặt lại mốc…") { confirmingReset = true }
            }
            .labelStyle(.iconOnly).fixedSize()
        }
        .controlSize(.small)
    }

    /// Lời giải thích lấy từ câu trả lời của agent, nên chỉ là lời của agent; diff mới là thay đổi thật.
    @ViewBuilder private func explanation(_ changes: [FileChange]) -> some View {
        let stage = model.activeStage
        if let selected = review.selected, !stage.response.isEmpty {
            let note = ChangeNotes(response: stage.response).note(for: selected.path, among: changes.map(\.path))
            VStack(alignment: .leading, spacing: 4) {
                Label("Giải thích của \(model.activeAgentName)", systemImage: "text.bubble")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
                Text(note ?? "Agent không ghi giải thích cho file này.")
                    .font(.callout).foregroundStyle(note == nil ? .secondary : .primary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Theme.success.opacity(0.07))
            Rectangle().fill(Theme.separator).frame(height: 1)
        }
    }

    private func fileList(_ changes: [FileChange]) -> some View {
        List(selection: Binding(
            get: { review.selected?.path },
            set: { path in Task { await review.select(changes.first { $0.path == path }) } }
        )) {
            ForEach(changes) { change in
                HStack(spacing: 8) {
                    Image(systemName: change.kind.symbol).foregroundStyle(change.kind.color)
                        .accessibilityLabel(change.kind.label)
                    VStack(alignment: .leading, spacing: 1) {
                        Text((change.path as NSString).lastPathComponent).lineLimit(1)
                        let folder = (change.path as NSString).deletingLastPathComponent
                        if !folder.isEmpty {
                            Text(folder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                .tag(change.path)
                .help("\(change.kind.label): \(change.path)")
            }
        }
        .scrollContentBackground(.hidden)
    }
}

private struct DiffView: View {
    let diff: FileDiff?

    var body: some View {
        Group {
            switch diff {
            case .lines(let lines):
                ScrollView {
                    DiffLines(lines: lines)
                }
            case .unavailable(let reason):
                Text(reason).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            case nil:
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DiffLines: View {
    let lines: [DiffLine]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(lines) { row($0) }
        }
    }

    private func row(_ line: DiffLine) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(line.oldNumber.map(String.init) ?? "").frame(width: 34, alignment: .trailing).foregroundStyle(.tertiary)
            Text(line.newNumber.map(String.init) ?? "").frame(width: 34, alignment: .trailing).foregroundStyle(.tertiary)
            Text(line.kind.marker).frame(width: 10)
            Text(line.text).textSelection(.enabled).foregroundStyle(line.kind == .gap ? .secondary : .primary)
            Spacer(minLength: 0)
        }
        .font(.system(.caption, design: .monospaced))
        .padding(.vertical, 1).padding(.trailing, 8)
        .background(line.kind.background)
    }
}

private extension DiffLine.Kind {
    var marker: String {
        switch self {
        case .added: "+"
        case .removed: "−"
        case .gap: "⋯"
        case .context: ""
        }
    }

    var background: Color {
        switch self {
        case .added: Theme.success.opacity(0.15)
        case .removed: Theme.error.opacity(0.15)
        case .gap: .secondary.opacity(0.08)
        case .context: .clear
        }
    }
}

private extension FileChange.Kind {
    var symbol: String {
        switch self {
        case .added: "plus.square"
        case .modified: "pencil.circle"
        case .deleted: "minus.square"
        }
    }

    var color: Color {
        switch self {
        case .added: Theme.success
        case .modified: Theme.warning
        case .deleted: Theme.error
        }
    }

    var label: String {
        switch self {
        case .added: "Thêm mới"
        case .modified: "Đã sửa"
        case .deleted: "Đã xóa"
        }
    }
}
