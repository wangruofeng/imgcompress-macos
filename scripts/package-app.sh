#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=0.1.0
arch=$(uname -m)
name='ImgCompress Native'
app="$PWD/dist/$name.app"
image="$PWD/dist/ImgCompress-Native-$version-macos-$arch.dmg"
./scripts/bootstrap-webp.sh
./scripts/swift.sh build -c release --product ImgCompressNative --disable-sandbox
mkdir -p dist
if [[ -d "$app" ]]; then rm -rf "$app"; fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Licenses"
cp .build/release/ImgCompressNative "$app/Contents/MacOS/ImgCompressNative"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/Licenses/"
cp licenses/* "$app/Contents/Resources/Licenses/"
APP_PATH="$app" APP_VERSION="$version" python3 - <<'PY'
import os,plistlib
from pathlib import Path
info={
 'CFBundleName':'ImgCompress Native',
 'CFBundleDisplayName':'ImgCompress Native',
 'CFBundleIdentifier':'com.ruofeng.imgcompress-native',
 'CFBundleExecutable':'ImgCompressNative',
 'CFBundlePackageType':'APPL',
 'CFBundleShortVersionString':os.environ['APP_VERSION'],
 'CFBundleVersion':'1',
 'CFBundleIconFile':'AppIcon',
 'CFBundleDevelopmentRegion':'zh_CN',
 'CFBundleLocalizations':['zh_CN'],
 'LSMinimumSystemVersion':'14.0',
 'LSApplicationCategoryType':'public.app-category.graphics-design',
 'LSMultipleInstancesProhibited':True,
 'NSHighResolutionCapable':True,
 'NSPrincipalClass':'NSApplication',
 'CFBundleDocumentTypes':[{'CFBundleTypeName':'图片','CFBundleTypeRole':'Viewer',
   'LSHandlerRank':'Alternate','LSItemContentTypes':['public.jpeg','public.png','org.webmproject.webp']}]
}
with (Path(os.environ['APP_PATH'])/'Contents/Info.plist').open('wb') as f: plistlib.dump(info,f)
PY
plutil -lint "$app/Contents/Info.plist"
# 可用 Developer ID 时由调用方显式指定；默认本地 ad-hoc 签名，不宣称公证。
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" --options runtime --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
stage=$(mktemp -d /tmp/imgcompress-dmg.XXXXXX)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/$name.app"
ln -s /Applications "$stage/Applications"
cat > "$stage/安装说明.txt" <<'TXT'
将 ImgCompress Native.app 拖到 Applications，即可安装。

要求：macOS 14 或更新版本，Apple Silicon（M 系列）芯片。
支持静态 JPEG、PNG、WebP。本版本暂不支持动画、AVIF、SVG。

本安装包使用本地 ad-hoc 签名，未经过 Apple 公证。
若系统阻止首次打开，可在「系统设置 → 隐私与安全性」中确认来源后选择「仍要打开」。
无需安装 Xcode、Homebrew 或其他运行依赖。
TXT
hdiutil create -ov -format UDZO -volname 'ImgCompress Native' -srcfolder "$stage" "$image"
hdiutil verify "$image"
ditto -c -k --sequesterRsrc --keepParent "$app" "dist/ImgCompress-Native-$version-macos-$arch.zip"
(cd dist && shasum -a 256 "ImgCompress-Native-$version-macos-$arch.dmg" "ImgCompress-Native-$version-macos-$arch.zip" > SHA256SUMS.txt)
printf '%s\n' "$image"
