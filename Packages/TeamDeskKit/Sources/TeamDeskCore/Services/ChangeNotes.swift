import Foundation

/// Lời giải thích cho từng file, do agent viết trong câu trả lời theo mẫu ở `instruction`.
public struct ChangeNotes: Equatable, Sendable {
    static let heading = "File đã sửa"

    public static let instruction = """


        ---
        Nếu có thêm, sửa hoặc xóa file, kết thúc câu trả lời bằng mục dưới đây. Mỗi file một dòng, đường dẫn tính từ thư mục dự án:
        ## \(heading)
        - `đường/dẫn/file`: đã đổi gì và vì sao
        """

    private let notes: [String: String]

    public init(response: String) {
        var notes: [String: String] = [:]
        var inSection = false
        var current: String?
        for line in response.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("#") {
                inSection = line.localizedCaseInsensitiveContains(Self.heading)
                current = nil
            } else if inSection, let match = line.firstMatch(of: /^\s*[-*]\s+\**(?:`([^`]+)`|\[([^\]]+)\]\([^)]*\))\**\s*[:–—-]\s*(.+)$/) {
                let path = Self.normalize(String(match.1 ?? match.2 ?? ""))
                notes[path] = String(match.3)
                current = path
            } else if inSection, let path = current, line.first?.isWhitespace == true {
                notes[path]? += "\n" + line.trimmingCharacters(in: .whitespaces)
            } else {
                current = nil
            }
        }
        self.notes = notes
    }

    /// Agent có thể ghi đường dẫn tuyệt đối hoặc thiếu thư mục đầu, nên khớp theo phần đuôi
    /// nếu chỉ có đúng một file phù hợp.
    public func note(for path: String, among paths: [String]) -> String? {
        if let exact = notes[path] { return exact }
        let candidates = notes.keys.filter { key in
            (path.hasSuffix("/" + key) || key.hasSuffix("/" + path))
                && notes[key] != nil
                && paths.filter { $0 == key || $0.hasSuffix("/" + key) || key.hasSuffix("/" + $0) }.count == 1
        }
        return candidates.count == 1 ? notes[candidates[0]] : nil
    }

    private static func normalize(_ path: String) -> String {
        path.hasPrefix("./") ? String(path.dropFirst(2)) : path
    }
}
