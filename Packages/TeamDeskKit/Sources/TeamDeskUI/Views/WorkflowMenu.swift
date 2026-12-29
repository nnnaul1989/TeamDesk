import SwiftUI
import TeamDeskCore

/// Menu sửa luồng và quản lý mẫu.
struct WorkflowMenu: View {
    let model: WorkflowModel
    @State private var editing = false
    @State private var naming = false
    @State private var applying: WorkflowTemplate?
    @State private var deleting: WorkflowTemplate?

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
        }
        .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Sửa luồng và quản lý mẫu")
        .sheet(isPresented: $editing) { WorkflowEditorView(model: model) }
        .sheet(isPresented: $naming) { SaveTemplateView(model: model) }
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

    private func isPresent(_ item: Binding<WorkflowTemplate?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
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
                .font(.caption).foregroundStyle(existing == nil ? Color.secondary : Color.orange)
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
