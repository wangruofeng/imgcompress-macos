#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# 不修改用户的全局 xcode-select。允许外部覆盖 DEVELOPER_DIR。
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode-26.3-RC.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode-26.3-RC.app/Contents/Developer
fi
export CLANG_MODULE_CACHE_PATH="$PWD/.build/clang-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/swift-cache"
export PKG_CONFIG_PATH="$PWD/.build/native/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
if [[ ! -f .build/native/lib/libwebp.a ]]; then
  echo '请先运行 scripts/bootstrap-webp.sh 构建锁定版本的静态编码器。' >&2
  exit 1
fi
mkdir -p .build/package-cache
exec xcrun swift "$@" --cache-path "$PWD/.build/package-cache"
