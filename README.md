# ImgCompress

离线 macOS 图片压缩工具，支持批量处理静态 JPEG、PNG 和 WebP。作者 wangruofeng。

## 安装

从 [GitHub Release](https://github.com/wangruofeng/imgcompress-macos/releases/tag/0.0.1) 下载 **ImgCompress 0.0.1** 的 DMG，将 **ImgCompress.app** 拖入「应用程序」。需要 macOS 14 或更新版本及 Apple Silicon。

安装包使用 ad-hoc 签名，未经过 Apple 公证。若系统拦截，确认来源后可在「系统设置 → 隐私与安全性」选择「仍要打开」。

## 使用

1. 拖入、选择或粘贴图片，单批最多 500 张。
2. 选择输出格式和画质，再点击「压缩」。追加图片后只处理尚未成功压缩的图片。
3. 双击结果可对比原图，点击文件夹图标可在 Finder 中定位。结果默认暂存，点击「导出」保存，也可开启「自动导出」。

默认使用「自动（WebP 优先）」。需要兼容不支持 WebP 的平台时，可选「自动（源格式优先）」；PNG 会按画质有损压缩，保留尺寸和透明度。两种自动模式在无需缩小尺寸时，若结果未变小就保留原文件。

画质快捷档为体积优先 60%、均衡 80%、画质优先 95%。并发默认自动，也可手动选择 1、2、4、8、16。

## 构建与开发

需要 macOS、Swift 6、`make` 和 `pkg-config`。打包脚本会构建 libwebp，并将 App、DMG、ZIP 和校验和写入 `dist/`。

```bash
./scripts/bootstrap-webp.sh
./scripts/swift.sh test -c release
./scripts/package-app.sh
```

[CLI 用法](docs/cli.md) · [界面设计](docs/gui-design.md) · [核心设计](docs/design.md) · [开发指南](CONTRIBUTING.md) · [版本记录](CHANGELOG.md)

[MIT 许可](LICENSE) · [第三方许可](THIRD_PARTY_NOTICES.md)
