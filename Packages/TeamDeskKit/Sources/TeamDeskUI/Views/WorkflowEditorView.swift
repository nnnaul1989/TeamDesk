import AppKit
import SwiftUI
import TeamDeskCore

struct WorkflowEditorView: View {
    let model: WorkflowModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkflowDraft
    @State private var confirmingDelete = false

    init(model: WorkflowModel) {
        self.model = model
        _draft = State(initialValue: WorkflowDraft(state: model.state))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                stageList.frame(width: 230)
                Rectangle().fill(Theme.separator).frame(width: 1)
                stageForm
            }
            Rectangle().fill(Theme.separator).frame(height: 1)
            footer
        }
        .frame(width: 820, height: 580)
        .confirmationDialog("Xóa chặng “\(draft.selected.title)”?", isPresented: $confirmingDelete) {
            Button("Xóa chặng", role: .destructive) { draft.deleteSelected() }
        } message: {
            Text("Chặng này đã có câu trả lời. Câu trả lời sẽ mất khi bạn bấm Lưu.")
        }
    }

    private var stageList: some View {
        VStack(spacing: 0) {
            List(selection: Binding(
                get: { draft.selectedID },
                set: { if let id = $0 { draft.selectedID = id } }
            )) {
                ForEach(Array(draft.stages.enumerated()), id: \.element.id) { index, stage in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(index + 1). \(stage.title)").lineLimit(1)
                        Text(model.catalog.name(for: stage.agentID)).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(stage.id)
                }
            }
            HStack {
                Button("Thêm chặng", systemImage: "plus") { draft.add() }
                Button("Xóa chặng", systemImage: "minus") {
                    if draft.selected.response.isEmpty { draft.deleteSelected() } else { confirmingDelete = true }
                }
                .disabled(!draft.canDelete)
                Spacer()
                Button("Chuyển lên", systemImage: "arrow.up") { draft.move(by: -1) }.disabled(!draft.canMove(by: -1))
                Button("Chuyển xuống", systemImage: "arrow.down") { draft.move(by: 1) }.disabled(!draft.canMove(by: 1))
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).padding(10)
        }
    }

    private var stageForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Tên chặng", text: $draft.selected.title).font(.title3)
            TextField("Mô tả ngắn", text: $draft.selected.detail)
            Picker("App phụ trách", selection: $draft.selected.agentID) {
                ForEach(model.catalog.agents) { Text($0.name).tag($0.id) }
            }
            .fixedSize()
            HStack {
                SectionLabel("PROMPT")
                Spacer()
                Menu("Chèn biến") {
                    ForEach(draft.sources) { stage in
                        Button("Kết quả của “\(stage.title)”") { insert("{{\(stage.id)}}") }
                        Button("Tên app của “\(stage.title)”") { insert("{{\(stage.id).agent}}") }
                    }
                }
                .fixedSize().controlSize(.small)
                .disabled(draft.sources.isEmpty)
                .help("Lấy kết quả hoặc tên app của chặng đứng trước")
            }
            TextEditor(text: $draft.selected.promptTemplate)
                .id(draft.selectedID)
                .font(.system(.callout, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .panel()
            if !draft.unknownVariables.isEmpty {
                Label("Không có chặng nào khớp \(draft.unknownVariables.joined(separator: ", ")). Phần này sẽ giữ nguyên trong prompt.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(Theme.warning)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if let problem = draft.problem { Text(problem).font(.caption).foregroundStyle(Theme.error) }
            Spacer()
            Button("Hủy", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Lưu") {
                model.applyEdits(draft.stages)
                dismiss()
            }
            .keyboardShortcut("s")
            .buttonStyle(.borderedProminent).tint(Theme.brandFill)
            .disabled(draft.problem != nil)
        }
        .padding(14)
    }

    /// Chèn tại con trỏ nếu đang gõ trong khung prompt, không thì thêm vào cuối.
    /// `TextEditor` chỉ cho biết vị trí con trỏ từ macOS 15, nên phải hỏi AppKit.
    private func insert(_ token: String) {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, !editor.isFieldEditor, editor.isEditable {
            editor.insertText(token, replacementRange: editor.selectedRange())
        } else {
            draft.selected.promptTemplate += token
        }
    }
}
