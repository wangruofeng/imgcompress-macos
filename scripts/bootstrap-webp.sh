#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.6.0
checksum=e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564
archive="$PWD/.build/libwebp-$version.tar.gz"
prefix="$PWD/.build/native"
mkdir -p .build
if [[ ! -f "$archive" ]]; then
  curl --fail --location --max-time 120 "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-$version.tar.gz" -o "$archive"
fi
actual=$(shasum -a 256 "$archive" | cut -d ' ' -f 1)
[[ "$actual" == "$checksum" ]] || { echo 'libwebp 源码摘要不符' >&2; exit 1; }
if [[ -f "$prefix/lib/libwebp.a" && -f "$prefix/lib/libsharpyuv.a" ]]; then exit 0; fi
tar -xzf "$archive" -C .build
cd ".build/libwebp-$version"
export MACOSX_DEPLOYMENT_TARGET=14.0
./configure --prefix="$prefix" --disable-shared --enable-static --disable-dependency-tracking \
  --disable-sdl --disable-png --disable-jpeg --disable-tiff --disable-gif \
  --disable-libwebpmux --disable-libwebpdemux CFLAGS='-O3 -DNDEBUG' > ../webp-configure.log 2>&1
make -j4 > ../webp-build.log 2>&1
make install > ../webp-install.log 2>&1
