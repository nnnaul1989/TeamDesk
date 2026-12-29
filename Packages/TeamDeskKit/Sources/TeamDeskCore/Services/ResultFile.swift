import Foundation

/// Quy ước về file mà agent ghi câu trả lời để Team Desk tự nhận.
public enum ResultFile {
    /// Thư mục riêng, tránh đụng các file bàn giao người dùng tự viết trong `handoff/`.
    public static let directory = "handoff/teamdesk"

    public static func relativePath(stageID: String) -> String {
        let safe = stageID.map { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") ? $0 : "_" }
        return "\(directory)/\(String(safe)).md"
    }

    /// Đoạn thêm vào cuối prompt khi giao việc qua app của agent.
    public static func instruction(stageID: String, root: URL) -> String {
        """


        ---
        Khi làm xong, ghi toàn bộ câu trả lời cuối cùng vào file dưới đây (tạo thư mục nếu chưa có, ghi đè nếu file đã tồn tại). \
        Được phép tạo file này kể cả khi yêu cầu ở trên nói không sửa code hay không tạo file:
        \(root.appending(path: relativePath(stageID: stageID)).path)
        """
    }
}
