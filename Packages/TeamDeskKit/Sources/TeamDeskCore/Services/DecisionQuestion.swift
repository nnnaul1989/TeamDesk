import Foundation

/// Câu hỏi agent để lại cho người dùng, viết trong câu trả lời theo mẫu ở `instruction`.
public struct DecisionQuestion: Identifiable, Equatable, Sendable {
    public struct Option: Equatable, Sendable {
        public let text: String
        public let isRecommended: Bool
    }

    public let title: String
    public let options: [Option]
    public var id: String { title }

    static let heading = "Cần bạn chọn"
    private static let recommendation = "(khuyên dùng)"

    public static let instruction = """


    ---
    Khi có nhiều hướng đi mà việc chọn hướng nào tùy vào ý muốn hoặc hoàn cảnh của người dùng, đừng chỉ nêu trong lời văn: \
    thêm mục dưới đây vào câu trả lời, theo đúng mẫu, để người dùng bấm chọn. \
    Chi tiết kỹ thuật tự quyết được thì không hỏi. \
    Tối đa 3 câu hỏi, mỗi câu 2 đến 4 phương án, mỗi phương án một dòng và hiểu được mà không cần đọc phần khác. \
    Không hỏi lại điều người dùng đã quyết định. Không có gì cần hỏi thì bỏ hẳn mục này, không cần nhắc tới.
    ## \(heading)
    ### Câu hỏi?
    - [ ] Phương án một \(recommendation)
    - [ ] Phương án hai
    """

    /// Bỏ qua câu hỏi sai mẫu; người dùng vẫn đọc được chúng trong câu trả lời.
    public static func parse(_ response: String) -> [DecisionQuestion] {
        var questions: [DecisionQuestion] = []
        var sectionLevel: Int?
        var title: String?
        var options: [Option] = []
        var isInCode = false

        func finishQuestion() {
            if let title, options.count >= 2, !questions.contains(where: { $0.title == title }) {
                questions.append(DecisionQuestion(title: title, options: options))
            }
            title = nil
            options = []
        }

        for rawLine in response.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { isInCode.toggle(); continue }
            if isInCode { continue } // Mẫu được trích dẫn, không phải câu hỏi thật.
            if let match = line.wholeMatch(of: /(#+)\s+(.+)/) {
                finishQuestion()
                let level = match.1.count
                if let current = sectionLevel, level > current {
                    title = plain(match.2)
                } else {
                    sectionLevel = match.2.localizedCaseInsensitiveContains(heading) ? level : nil
                }
            } else if title != nil, let match = line.wholeMatch(of: /[-*]\s+\[[ xX]?\]\s*(.+)/) {
                let text = plain(match.1)
                let isRecommended = text.localizedCaseInsensitiveContains(recommendation)
                let clean = text.replacingOccurrences(of: recommendation, with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty, !options.contains(where: { $0.text == clean }) {
                    options.append(Option(text: clean, isRecommended: isRecommended))
                }
            }
        }
        finishQuestion()
        return questions
    }

    private static func plain(_ text: Substring) -> String {
        text.replacing("**", with: "").trimmingCharacters(in: .whitespaces)
    }
}
