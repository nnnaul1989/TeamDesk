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
| Đổi cách dùng chung giữa các máy | Viết `SharedWorkflowSyncing` mới, đổi một dòng trong `TeamDeskApp.swift` |

Chặng, prompt và mẫu riêng sửa ngay trong app: menu **…** cạnh "Luồng công việc", hoặc nút **Sửa prompt**.

Biến trong prompt: `{{id}}` là kết quả của chặng, `{{id.agent}}` là tên app phụ trách chặng đó. Đừng dán kết quả vào prompt mẫu: chữ dán không đổi theo kết quả hay lựa chọn mới. Prompt không lấy kết quả chặng nào thì app tự kèm kết quả và lựa chọn mới nhất của chặng liền trước (bấm **Không kèm** để tắt). Prompt có biến của chặng khác nhưng thiếu chặng liền trước thì app chỉ cảnh báo và có nút **Chèn vào prompt**.

**Chọn phương án:** app dặn agent ghi câu hỏi cần bạn quyết định vào mục `## Cần bạn chọn` (mẫu trong `DecisionQuestion`). Câu hỏi đúng mẫu hiện thành khung chọn phía trên kết quả. Lựa chọn được kèm vào `{{id}}`, nút **Copy kết quả** và góp ý gửi về chặng trước; câu chưa chọn được ghi rõ là chưa quyết định. Chọn xong chưa agent nào chạy: bấm **Làm tiếp theo lựa chọn** để chính chặng đó làm tiếp (app không chạy được agent thì copy prompt), hoặc sang chặng sau. Làm tiếp sẽ mở lại các chặng sau đã xong nhưng giữ kết quả của chúng.

**Vòng sửa lại:** khi chặng kiểm tra thấy lỗi, bấm **Gửi góp ý về chặng…**. App chuyển tới chặng đó và thêm góp ý cùng câu trả lời lần trước vào cuối prompt; bạn xem lại rồi mới chạy. Góp ý được bỏ khi có kết quả mới, khi hoàn tất chặng hoặc khi bấm **Bỏ góp ý**. Nếu prompt đã có sẵn biến của chặng góp ý (ví dụ `{{final}}`) thì app không thêm lần nữa.

## Nhận kết quả tự động

Cả hai cách đều cần chọn thư mục dự án. Kết quả tự về không ghi đè chữ bạn đã gõ; app sẽ hỏi trước.

**Qua file (mọi agent).** Khi copy prompt, app thêm yêu cầu ghi câu trả lời vào `handoff/teamdesk/<id>.md`. App kiểm tra 2 giây một lần và chỉ nhận file ghi sau lúc giao việc, đã ngừng thay đổi. Thư mục này không hiện trong tab File thay đổi.

**Chạy trong app (Claude, Codex).** App gọi lệnh `claude` và `codex` đã đăng nhập sẵn trên máy, mỗi lúc một agent.

| | Mặc định | Khi bật "Tự cho phép sửa file" |
|---|---|---|
| Sửa file trong dự án | Hỏi trước | Không hỏi |
| Lệnh cần thêm quyền | Hỏi trước | Hỏi trước |

Lệnh nào cần thêm quyền do CLI quyết định. Claude hỏi trước các lệnh có thể thay đổi máy. Codex tự chạy những lệnh sandbox cho phép và hỏi khi cần vượt sandbox; sandbox này cho ghi vào thư mục tạm của máy.

Khi được hỏi, bạn chọn **Từ chối**, **Cho phép**, hoặc cho phép luôn các việc tương tự trong lượt chạy đó (`PermissionMemory`). Agent đứng chờ tới khi bạn trả lời. File ngoài dự án luôn phải hỏi từng lần.

`ClaudeSession` và `CodexSession` dịch giao thức của từng CLI. Hai chỗ dễ hỏng khi CLI cập nhật: `codex app-server` còn được ghi là thử nghiệm, và tùy chọn `--permission-prompt-tool stdio` của Claude không có trong `claude --help`.

Trong lúc chạy, mục **Tiến trình** hiện từng bước (đọc, tìm, sửa file, chạy lệnh, lời nhắn). Tiến trình không được lưu khi thoát app. Codex chạy bằng phiên tạm nên lượt chạy không hiện trong app Codex.

Hướng dẫn chung cho agent nằm ở `AGENTS.md`; `CLAUDE.md` chỉ trỏ tới file đó.

## Dùng chung với máy khác

Bật trong menu **…** → **Dùng chung với máy khác qua thư mục dự án** (cần chọn thư mục trước). App ghi chặng, prompt, câu trả lời, trạng thái xong và lựa chọn vào `handoff/teamdesk/workflow.json`, rồi 2 giây một lần đọc lại file đó. Các máy trao đổi file này bằng Git (tự commit, push, pull) hoặc thư mục đồng bộ. Mỗi máy tự chạy agent của mình; không máy nào gọi agent trên máy khác.

- Không dùng chung: ô **Tự cho phép sửa file** (mỗi máy tự bật; nhận lượt mới từ máy khác thì ô này tắt), chặng đang chọn, đường dẫn dự án, việc đang chờ file kết quả, kết quả đang chờ duyệt, tiến trình chạy.
- Gộp ba chiều theo từng chặng, so với lần đồng bộ gần nhất (`SharedMerge`). Hai máy sửa hai chặng khác nhau thì tự gộp. File không có thời điểm hay tên máy, nên Git cũng thường tự gộp được.
- Cùng sửa một chặng, một bên xóa chặng bên kia đã sửa, hoặc lần đầu bật mà thư mục đã có luồng khác: app hỏi dùng bản trong thư mục, giữ bản của máy này, hay tắt dùng chung. Trong lúc chờ thì không ghi file.
- Máy khác bắt đầu lượt mới mà máy này chưa sửa gì thì nhận lượt mới và dừng agent đang chạy ở máy này.
- File không đọc được (ví dụ còn dấu xung đột Git): app báo một lần, tạm ngừng và không ghi đè.
- Đổi thư mục dự án thì tắt dùng chung.

Chưa xử lý: hai máy ghi gần như cùng lúc qua thư mục đồng bộ thì bản ghi sau có thể làm mất thay đổi của bản trước. Không có khóa để báo một chặng đang chạy ở máy khác.

## Giải thích thay đổi

App yêu cầu agent kết thúc câu trả lời bằng mục `## File đã sửa`, mỗi file một dòng. `ChangeNotes` đọc mục này và hiện lời giải thích phía trên diff. Đó là lời của agent; diff mới là thay đổi thật.

## Theo dõi file

Lần đầu bấm **Copy prompt & mở app** ở mỗi chặng, app chụp lại thư mục dự án làm mốc rồi so sánh với hiện tại. Không cần git. Nếu nhiều chặng cùng sửa file, mốc của chặng trước cũng hiện cả thay đổi về sau.

- Bản chụp nằm trong `~/Library/Application Support/Team Desk/Snapshots`.
- Bỏ qua `.git`, `node_modules`, `build`, `dist`… (danh sách trong `SnapshotChangeTracker`) và symlink.
- File như `.env`, `.pem`, `.key` chỉ báo có đổi, không lưu và không hiện nội dung.
- Không hiện diff cho file trên 1 MB hoặc không phải văn bản. Tối đa 20.000 file.

**Khôi phục về mốc** (từng file hoặc cả chặng) luôn hỏi trước và liệt kê tên file. File thêm sau mốc được chuyển vào Thùng rác; file bị sửa hay xóa được ghi lại nội dung cũ, nên mất thay đổi sau mốc. Không khôi phục được file mà mốc không lưu nội dung (quá lớn, không phải văn bản, có thể chứa bí mật); khi đó chỉ khôi phục được từng file còn lại.

**Dọn snapshot:** mỗi lần mở app, mốc quá 7 ngày ngoài lượt hiện tại bị xóa. Bắt đầu lượt mới xóa mốc của các lượt trước. Menu **…** có mục dọn toàn bộ.

## Build và test

```bash
./build.sh
```

Lệnh này chạy test, build rồi thay `outputs/Team Desk.app`. Cần thoát Team Desk trước. Chỉ chạy test:

```bash
swift test --package-path Packages/TeamDeskKit
```
