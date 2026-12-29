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
                            index: index + 1, selected: stage.id == model.state.activeStageID,
                            shortcut: index < 9 ? KeyEquivalent(Character(String(index + 1))) : nil
                        ) { model.select(stage.id) }
                        agentPicker(for: stage)
                    }
                }
            }
            storageStatus
        }
        .padding(22)
        .frame(width: 300, alignment: .topLeading)
        .background(Theme.sidebar)
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): model.setProjectFolder(url)
            case .failure(let error): model.notice = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var storageStatus: some View {
        if !model.isSharing {
            Label("Lưu cục bộ trên máy Mac", systemImage: "lock.shield")
                .font(.caption).foregroundStyle(.secondary)
        } else if let problem = model.syncProblem {
            Label("Tạm ngừng dùng chung", systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(Theme.warning).help(problem)
        } else {
            Label {
                Text("Dùng chung qua thư mục dự án"
                    + (model.lastSyncReceived.map { " · nhận lúc \($0.formatted(date: .omitted, time: .shortened))" } ?? ""))
            } icon: { Image(systemName: "arrow.triangle.2.circlepath") }
                .font(.caption).foregroundStyle(.secondary)
                .help(SharedWorkflow.relativePath + ". Đẩy và kéo bằng Git hoặc để thư mục đồng bộ tự lo; mỗi máy tự chạy agent.")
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
    let shortcut: KeyEquivalent?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(stage.isDone ? Theme.success.opacity(0.16) : Theme.panelFill)
                    if stage.isDone {
                        Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Theme.success)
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
                if selected { Circle().fill(Theme.brand).frame(width: 7, height: 7) }
            }
            .padding(.horizontal, 9).padding(.vertical, 8)
            .background(selected ? Theme.brand.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .applyStageShortcut(shortcut)
        .accessibilityValue(stage.isDone ? "Đã xong" : "Chưa xong")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension View {
    @ViewBuilder func applyStageShortcut(_ key: KeyEquivalent?) -> some View {
        if let key { keyboardShortcut(key, modifiers: .command) }
        else { self }
    }
}
