import SwiftUI
import TeamDeskCore

/// Cho người dùng chọn phương án cho các câu hỏi trong câu trả lời, mỗi lúc một câu.
struct DecisionCard: View {
    let model: WorkflowModel
    let questions: [DecisionQuestion]
    /// Cho chính chặng này làm tiếp theo lựa chọn.
    let followUp: () -> Void
    @State private var page = 0
    /// Thu gọn để đọc câu trả lời khi cửa sổ thấp.
    @State private var isExpanded = true
    @FocusState private var isTyping: Bool

    /// Câu trả lời có thể vừa được sửa và còn ít câu hỏi hơn.
    private var index: Int { min(page, questions.count - 1) }
    private var question: DecisionQuestion { questions[index] }
    private var answer: String? { model.activeStage.decision(for: question) }
    private var customAnswer: String? { question.options.contains { $0.text == answer } ? nil : answer }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Cần bạn chọn", systemImage: "questionmark.bubble.fill").font(.headline)
                let missing = model.activeStage.unansweredQuestions.count
                Text(missing == 0 ? "Đã chọn đủ" : "Còn \(missing) câu").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if isExpanded, questions.count > 1 {
                    Button("Câu trước", systemImage: "chevron.left") { page = index - 1 }.disabled(index == 0)
                    Text("\(index + 1)/\(questions.count)").font(.caption).monospacedDigit()
                    Button("Câu sau", systemImage: "chevron.right") { page = index + 1 }.disabled(index == questions.count - 1)
                }
                Button(isExpanded ? "Thu gọn" : "Mở ra", systemImage: isExpanded ? "chevron.up" : "chevron.down") { isExpanded.toggle() }
            }
            .labelStyle(.titleAndIcon).controlSize(.small)
            if isExpanded { choices }
            HStack(alignment: .firstTextBaseline) {
                Text(destination).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(model.runsActiveStageInApp ? "Làm tiếp theo lựa chọn" : "Copy prompt làm tiếp", systemImage: "arrow.forward.circle", action: followUp)
                    .controlSize(.small)
                    .disabled(!model.canFollowUpOnDecisions)
                    .help("Giao lại cho \(model.activeAgentName) ở chính chặng này, kèm câu trả lời trước và lựa chọn của bạn.")
            }
        }
        .padding(12)
        .background(Theme.brand.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.brand.opacity(0.35), lineWidth: 1))
    }

    /// Nói rõ lựa chọn đi đâu, vì chỉ chọn thôi thì chưa agent nào làm gì.
    private var destination: String {
        guard let next = model.state.nextStage else { return "Đã lưu lựa chọn. Đây là chặng cuối." }
        return model.state.sendsResult(of: model.activeStage, to: next)
            ? "Lựa chọn được gửi kèm sang “\(next.title)”."
            : "“\(next.title)” chưa nhận lựa chọn này vì prompt ở đó không lấy kết quả chặng này."
    }

    private var choices: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 7) {
                Text(question.title).font(.callout.weight(.semibold)).textSelection(.enabled)
                ForEach(question.options, id: \.text) { option in
                    choice(isSelected: answer == option.text) {
                        model.decide(option.text, for: question)
                    } label: {
                        Text(option.text) + Text(option.isRecommended ? "  (agent khuyên)" : "").foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 6) {
                    choice(isSelected: customAnswer != nil) { isTyping = true } label: { Text("Khác:") }
                    TextField("Gõ ý của bạn…", text: Binding(
                        get: { customAnswer ?? "" },
                        // Ô trống báo thay đổi khi được chọn thì không được xóa phương án đã chọn.
                        set: { if !$0.isEmpty || customAnswer != nil { model.decide($0, for: question) } }
                    ))
                    .textFieldStyle(.roundedBorder).focused($isTyping).id(question.id)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 190)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func choice(isSelected: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle").foregroundStyle(isSelected ? Theme.brand : .secondary)
                label().multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
