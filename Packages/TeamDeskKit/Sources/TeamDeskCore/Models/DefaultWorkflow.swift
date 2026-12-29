extension WorkflowTemplate {
    /// Mẫu có sẵn, không xóa được.
    public static let standard = WorkflowTemplate(name: "Todo mini (có sẵn)", stages: WorkflowState.standard.stages)
}

extension WorkflowState {
    /// Luồng mẫu Todo mini.
    public static let standard = try! WorkflowState(stages: [
        .init(id: "analyze", title: "Phân tích yêu cầu", detail: "Chốt MVP, luồng chính và edge cases", agentID: "antigravity",
              promptTemplate: "Bạn là người phân tích sản phẩm cho Todo mini. Hãy đưa ra mục tiêu MVP, luồng chính, tối đa 5 edge cases và một đề xuất nhỏ. Không sửa code. Trả lời có cấu trúc, ngắn gọn để app tiếp theo dùng làm đầu vào.\n\nBối cảnh: ứng dụng Todo chạy trong một file HTML, hỗ trợ thêm, hoàn tất, lọc và xóa việc; dữ liệu lưu trong localStorage."),
        .init(id: "review", title: "Review sản phẩm", detail: "Ưu tiên thay đổi nhỏ, có tiêu chí chấp nhận", agentID: "claude",
              promptTemplate: "Bạn là reviewer sản phẩm/UI cho Todo mini. Đọc phần phân tích trước đó. Đề xuất tối đa 3 thay đổi nhỏ, xếp theo ưu tiên và nêu tiêu chí chấp nhận cụ thể. Không sửa code.\n\nPhân tích trước đó:\n{{analyze}}"),
        .init(id: "build", title: "Triển khai cải tiến", detail: "Chọn một cải tiến và cập nhật ứng dụng", agentID: "codex",
              promptTemplate: "Bạn là người triển khai Todo mini. Chọn một cải tiến nhỏ từ các bàn giao, sửa code trong phạm vi đó, giữ app không phụ thuộc thư viện và cập nhật hướng dẫn nếu cần. Ghi file đã sửa và cách kiểm tra.\n\nPhân tích từ {{analyze.agent}}:\n{{analyze}}\n\nReview từ {{review.agent}}:\n{{review}}"),
        .init(id: "final", title: "Kiểm tra sau triển khai", detail: "Đối chiếu kết quả với tiêu chí đã bàn giao", agentID: "antigravity",
              promptTemplate: "Review phiên bản Todo mini sau thay đổi. So sánh với yêu cầu và tiêu chí chấp nhận bên dưới. Chỉ ghi vấn đề có thể tái hiện, kèm mức độ và bước tái hiện. Nếu không thấy vấn đề, nêu rõ đã kiểm tra gì. Không sửa code.\n\nPhân tích ban đầu:\n{{analyze}}\n\nTiêu chí review:\n{{review}}\n\nGhi chú triển khai:\n{{build}}")
    ])
}
