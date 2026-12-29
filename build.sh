#!/bin/zsh
# Chạy test, build bản Release và cài vào outputs/Team Desk.app
set -euo pipefail
PROJECT_DIR="${0:A:h}"
APP_DIR="$PROJECT_DIR/outputs/Team Desk.app"

# Kể cả bản ở thư mục khác: hai bản cùng chạy sẽ ghi đè dữ liệu của nhau.
if pgrep -qf "/Team Desk\.app/Contents/MacOS/"; then
  echo "Team Desk đang chạy. Hãy thoát app (Cmd+Q) rồi chạy lại." >&2
  exit 1
fi

swift test --package-path "$PROJECT_DIR/Packages/TeamDeskKit"
xcodebuild -project "$PROJECT_DIR/TeamDesk.xcodeproj" -scheme TeamDesk \
  -configuration Release -destination "platform=macOS,arch=$(uname -m)" \
  -derivedDataPath "$PROJECT_DIR/.derived-data" -quiet build

# Chép xong bản mới rồi mới thay bản cũ.
mkdir -p "${APP_DIR:h}"
rm -rf "$APP_DIR.new"
ditto "$PROJECT_DIR/.derived-data/Build/Products/Release/Team Desk.app" "$APP_DIR.new"
rm -rf "$APP_DIR"
mv "$APP_DIR.new" "$APP_DIR"
echo "Built $APP_DIR"
