import SwiftUI
import TeamDeskCore

struct SidebarView: View {
    let model: WorkflowModel
    @State private var choosingFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            project
            HStack {
                SectionLabel("LUỒNG CÔNG VIỆC")
                Spacer()
                Text("\(model.state.completedCount) / \(model.state.stages.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                WorkflowMenu(model: model)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(model.state.stages.enumerated()), id: \.element.id) { index, stage in
                        StageRow(
                            stage: stage, agentName: model.catalog.name(for: stage.agentID),
                            index: index + 1, selected: stage.id == model.state.activeStageID
                        ) { model.select(stage.id) }
                        agentPicker(for: stage)
                    }
                }
            }
            Label("Lưu cục bộ trên máy Mac", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(22)
        .frame(width: 300, alignment: .topLeading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): model.setProjectFolder(url)
            case .failure(let error): model.notice = error.localizedDescription
            }
        }
    }

    private var project: some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionLabel("DỰ ÁN")
            Text(model.projectFolder?.lastPathComponent ?? "Todo mini")
                .font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                .help(model.projectFolder?.path ?? "")
            HStack {
                Button(model.projectFolder == nil ? "Chọn thư mục…" : "Đổi…") { choosingFolder = true }
                if model.projectFolder != nil {
                    Button("Mở thư mục", systemImage: "folder") { model.openProjectFolder() }
                }
            }
            .controlSize(.small)
        }
    }

    private func agentPicker(for stage: HandoffStage) -> some View {
        Picker("App phụ trách", selection: Binding(
            get: { stage.agentID },
            set: { model.assign($0, to: stage.id) }
        )) {
            ForEach(model.catalog.agents) { Text($0.name).tag($0.id) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .padding(.leading, 43)
        .padding(.top, -7)
    }
}

private struct StageRow: View {
    let stage: HandoffStage
    let agentName: String
    let index: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(stage.isDone ? Color.green.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
                    if stage.isDone {
                        Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.green)
                    } else {
                        Text("\(index)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 31, height: 31)
                VStack(alignment: .leading, spacing: 3) {
                    Text(stage.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    Text(agentName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if selected { Circle().fill(Color.green).frame(width: 7, height: 7) }
            }
            .padding(.horizontal, 9).padding(.vertical, 8)
            .background(selected ? Color.green.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 11))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .accessibilityValue(stage.isDone ? "Đã xong" : "Chưa xong")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
