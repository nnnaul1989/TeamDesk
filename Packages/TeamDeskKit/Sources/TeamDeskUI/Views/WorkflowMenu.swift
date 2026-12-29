import SwiftUI
import TeamDeskCore

/// Menu sửa luồng và quản lý mẫu.
struct WorkflowMenu: View {
    let model: WorkflowModel
    @State private var editing = false
    @State private var naming = false
    @State private var applying: WorkflowTemplate?
    @State private var deleting: WorkflowTemplate?
    @State private var confirmingSnapshotCleanup = false
    @State private var snapshotBytes: Int64 = 0

    private var templates: [WorkflowTemplate] { model.templates.templates }

    var body: some View {
        Menu("Luồng và mẫu", systemImage: "ellipsis.circle") {
            Button("Sửa chặng và prompt…") { editing = true }
            Divider()
            Button("Lưu thành mẫu…") { naming = true }
            Menu("Dùng mẫu") {
                Button(WorkflowTemplate.standard.name) { applying = .standard }
                if !templates.isEmpty { Divider() }
                ForEach(templates) { template in
                    Button(template.name) { applying = template }
                }
            }
            Menu("Xóa mẫu") {
                ForEach(templates) { template in
                    Button(template.name) { deleting = template }
                }
            }
            .disabled(templates.isEmpty)
            Divider()
            Toggle("Dùng chung với máy khác qua thư mục dự án", isOn: Binding(
                get: { model.isSharing },
                set: { model.setSharing($0) }
            ))
            .disabled(model.projectFolder == nil)
            Divider()
            Button("Dọn bộ nhớ snapshot…") {
                Task { snapshotBytes = await model.review.snapshotStorageSize(); confirmingSnapshotCleanup = true }
            }
            .disabled(model.activeRun != nil)
        }
        .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Sửa luồng và quản lý mẫu")
        .sheet(isPresented: $editing) { WorkflowEditorView(model: model) }
        .sheet(isPresented: $naming) { SaveTemplateView(model: model) }
        .confirmationDialog("Dọn bộ nhớ snapshot?", isPresented: $confirmingSnapshotCleanup) {
            Button("Dọn snapshot", role: .destructive) { Task { await model.pruneAllSnapshots() } }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Sẽ xóa toàn bộ snapshot và giải phóng khoảng \(ByteCountFormatter.string(fromByteCount: snapshotBytes, countStyle: .file)). Danh sách file thay đổi hiện tại sẽ không còn.")
        }
        .confirmationDialog("Bắt đầu lại với mẫu “\(applying?.name ?? "")”?", isPresented: isPresent($applying), presenting: applying) { template in
            Button("Dùng mẫu", role: .destructive) { model.start(from: template) }
        } message: { _ in
            Text("Các chặng, prompt và câu trả lời hiện tại sẽ bị thay. Thư mục dự án giữ nguyên.")
        }
        .confirmationDialog("Xóa mẫu “\(deleting?.name ?? "")”?", isPresented: isPresent($deleting), presenting: deleting) { template in
            Button("Xóa mẫu", role: .destructive) { model.deleteTemplate(template) }
        } message: { _ in
            Text("Không hoàn tác được. Luồng đang dùng không bị ảnh hưởng.")
        }
    }
}

private struct SaveTemplateView: View {
    let model: WorkflowModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    private var existing: WorkflowTemplate? { model.templates.existing(named: name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lưu thành mẫu").font(.headline)
            TextField("Tên mẫu", text: $name)
            Text(existing.map { "Đã có mẫu “\($0.name)”. Lưu sẽ ghi đè mẫu này." }
                ?? "Mẫu gồm các chặng, agent và prompt; không gồm câu trả lời.")
                .font(.caption).foregroundStyle(existing == nil ? Color.secondary : Theme.warning)
            HStack {
                Spacer()
                Button("Hủy", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Lưu" : "Ghi đè") {
                    model.saveAsTemplate(named: name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}
