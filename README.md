# Team Desk (mac-app)

```
App/TeamDeskApp.swift        Điểm khởi động; nơi duy nhất chọn implementation
Packages/TeamDeskKit/
  TeamDeskCore/              Không phụ thuộc UI hay AppKit
    Models/                  Agent, chặng, trạng thái và luật chuyển chặng, luồng mẫu
    Ports/Ports.swift        Các interface
    Services/                Điền prompt, tính diff
  TeamDeskPlatform/          Implementation: UserDefaults, NSWorkspace, clipboard, theo dõi file, chạy CLI
  TeamDeskUI/                Models (trạng thái màn hình) và Views
  Tests/
```

`UI → Core ← Platform`. UI và Platform không import nhau, nên trình biên dịch sẽ báo lỗi nếu đi sai chiều.

## Muốn đổi gì thì sửa ở đâu

| Việc | Chỗ sửa |
|---|---|
| Thêm agent | Một dòng trong `AgentCatalog.standard` |
| Cho agent chạy ngay trong app | Thêm một `Tool` trong `CommandLineAgentRunner` |
| Sửa mẫu có sẵn | `DefaultWorkflow.swift` (chỉ áp dụng khi chưa có dữ liệu đã lưu hoặc khi dùng lại mẫu này) |
| Lưu bằng file/SQLite thay UserDefaults | Viết `WorkflowStoring` mới, đổi một dòng trong `TeamDeskApp.swift` |
| Dùng git thay cho snapshot | Viết `ChangeTracking` mới, đổi một dòng trong `TeamDeskApp.swift` |

Chặng, prompt và mẫu riêng sửa ngay trong app: menu **…** cạnh "Luồng công việc", hoặc nút **Sửa prompt**.

Biến trong prompt: `{{id}}` là kết quả của chặng, `{{id.agent}}` là tên app phụ trách chặng đó.

## Nhận kết quả tự động

Cả hai cách đều cần chọn thư mục dự án. Kết quả tự về không ghi đè chữ bạn đã gõ; app sẽ hỏi trước.

**Qua file (mọi agent).** Khi copy prompt, app thêm yêu cầu ghi câu trả lời vào `handoff/teamdesk/<id>.md`. App kiểm tra 2 giây một lần và chỉ nhận file ghi sau lúc giao việc, đã ngừng thay đổi. Thư mục này không hiện trong tab File thay đổi.

**Chạy trong app (Claude, Codex).** App gọi lệnh `claude` và `codex` đã đăng nhập sẵn trên máy, mỗi lúc một agent.

| | Mặc định | Khi bật "Cho sửa file" |
|---|---|---|
| Claude | Chỉ đọc và tìm kiếm | Sửa file trong dự án, không chạy được lệnh (kể cả test) |
| Codex | Sandbox chỉ đọc | Sửa file và chạy lệnh trong sandbox của dự án |

Trong lúc chạy, mục **Tiến trình** hiện từng bước (đọc, tìm, sửa file, chạy lệnh, lời nhắn). Phần đọc sự kiện nằm trong `AgentEventParser`; tiến trình không được lưu khi thoát app.

Hướng dẫn chung cho agent nằm ở `AGENTS.md`; `CLAUDE.md` chỉ trỏ tới file đó.

## Giải thích thay đổi

App yêu cầu agent kết thúc câu trả lời bằng mục `## File đã sửa`, mỗi file một dòng. `ChangeNotes` đọc mục này và hiện lời giải thích phía trên diff. Đó là lời của agent; diff mới là thay đổi thật.

## Theo dõi file

Lần đầu bấm **Copy prompt & mở app** ở mỗi chặng, app chụp lại thư mục dự án làm mốc rồi so sánh với hiện tại. Không cần git. Nếu nhiều chặng cùng sửa file, mốc của chặng trước cũng hiện cả thay đổi về sau.

- Bản chụp nằm trong `~/Library/Application Support/Team Desk/Snapshots`.
- Bỏ qua `.git`, `node_modules`, `build`, `dist`… (danh sách trong `SnapshotChangeTracker`) và symlink.
- File như `.env`, `.pem`, `.key` chỉ báo có đổi, không lưu và không hiện nội dung.
- Không hiện diff cho file trên 1 MB hoặc không phải văn bản. Tối đa 20.000 file.

## Build và test

```bash
./build.sh
```

Lệnh này chạy test, build rồi thay `outputs/Team Desk.app`. Cần thoát Team Desk trước. Chỉ chạy test:

```bash
swift test --package-path Packages/TeamDeskKit
```
