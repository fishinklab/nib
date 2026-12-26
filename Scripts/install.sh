#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/build-app.sh
Scripts/install-host.sh
printf '1. 打开 %s/Nib.app\n' "${NIB_APP_DIR:-$HOME/Applications}"
echo '2. 在 chrome://extensions 开启开发者模式，点「加载已解压的扩展程序」，选择上面的扩展目录。'
echo '3. 按需允许辅助功能、录屏、麦克风和语音识别权限。'
