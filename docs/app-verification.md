# Mac App 0.1.0 验收

2026-12-11，北京时间。实际验证环境：Apple Silicon，macOS 15.7.7。部署目标 macOS 14；Intel 和 macOS 14 真机未验证。

## 产物

- `dist/ImgCompress Native.app`
- `dist/ImgCompress-Native-0.1.0-macos-arm64.dmg`
- `dist/ImgCompress-Native-0.1.0-macos-arm64.zip`
- `dist/SHA256SUMS.txt`

DMG 中提供 Applications 快捷方式与简体中文安装说明。安装包为本地 ad-hoc 签名，未经过 Apple 公证；没有可用 Developer ID。未发布到外部平台。

## 验证结果

- Release 构建成功，20 项 Swift Testing 测试通过。
- 新增 AppModel 验证：导入去重和坏文件拒绝、批量结果与同名编号、防覆盖、切换格式后无损设置隔离。
- 最终 DMG 通过 `hdiutil verify`，挂载后复制出 App，再通过 `codesign --verify --deep --strict`。
- 从 DMG 提取的 App 实际启动成功。通过原生文件选择器导入 1600×1000 PNG，选择输出目录并完成压缩；2.3 MB 输入输出为 242,544 字节 WebP。此样本体积变化不代表所有图片。
- 最终构建通过真实 GUI 再次验证。质量控件 AX 增减操作可将 80 调整为 90，再回到 80。
- 图标来自原项目；1024×1024 画布，alpha>16 主体边界为 (97,97)–(927,927)。没有重新设计图标；未单独验证实际 Dock 与 Finder 并排效果。
- 截图复核修复了标题重复与滑块刻度过密；独立 reviewer 的最终 ship 仅覆盖这两项，均判定 resolved。

## 截图

![空状态](screenshots/mac-app-empty.png)

![处理完成](screenshots/mac-app-completed.png)

## 当前边界

当前 App 仅支持静态 JPEG/PNG/WebP，动画、AVIF、SVG 不支持。输出统一为 sRGB 8-bit，不保留原始 EXIF 等元数据。同步编码阶段的取消需等待边界，不承诺立即停止。

安装不需要 Xcode 或 Homebrew。首次打开如受系统拦截，确认来源后可在系统设置的隐私与安全性中选择“仍要打开”。没有关闭 Gatekeeper 或修改用户系统安全设置。

此轮实际 GUI 验证覆盖导入、设置控件、选择保存位置与成功结果。深色模式、最小窗口尺寸、完整 VoiceOver、拖放、剪贴板以及处理中退出未逐项人工验收。
