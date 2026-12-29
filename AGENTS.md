# Team Desk

App macOS (SwiftUI, macOS 14+, Swift 6) điều phối công việc giữa Antigravity, Claude và Codex. Đọc `README.md` để biết cấu trúc và chỗ cần sửa cho từng loại thay đổi.

## Quy tắc code

- Chiều phụ thuộc: `TeamDeskUI → TeamDeskCore ← TeamDeskPlatform`. UI và Platform không import nhau.
- Core không import AppKit hay SwiftUI. Việc đụng tới hệ thống đi qua interface trong `Ports.swift`; implementation được chọn trong `App/TeamDeskApp.swift`.
- Không thêm thư viện ngoài khi chưa được đồng ý.
- Chữ trên giao diện và comment viết bằng tiếng Việt.
- Thay đổi trường được lưu (`WorkflowState`, `HandoffStage`, `WorkflowTemplate`) phải đọc được dữ liệu cũ, kèm test.
- Không ghi đè hay xóa nội dung người dùng đã nhập mà không hỏi.

## Kiểm tra

Thêm test cho hành vi mới, rồi chạy:

```bash
swift test --package-path Packages/TeamDeskKit
```

Trong sandbox của Codex, thêm `--disable-sandbox`. Nếu không chạy được test thì nói rõ, đừng coi như đã qua.

## Không tự làm

- Không chạy `build.sh` khi người dùng chưa yêu cầu: lệnh này thay app đang dùng.
- Không sửa `outputs/`, `.derived-data/`, `.module-cache/`, `.build/`.
- Không sửa file của chặng khác trong `handoff/`.
- Chỉ sửa trong phạm vi được giao. Thấy vấn đề khác thì ghi lại trong câu trả lời.

## Khi trả lời

Viết tiếng Việt, ngắn gọn. Nêu cách kiểm tra và những gì chưa làm được.
