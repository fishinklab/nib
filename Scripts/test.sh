#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# 本机独立命令行工具未提供可用的 Testing 模块搜索路径。
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
exec swift test "$@"
