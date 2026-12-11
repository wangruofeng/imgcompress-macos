# ImgCompress Native

一款使用 Swift 6、SwiftUI / AppKit 构建的 macOS 原生图片压缩工具。图片全程在本机处理，支持批量压缩、透明 WebP、原图对比和剪贴板导入。

当前 GUI 发布版本：**0.2.1**；当前源码另包含尚未单独发布安装包的 `imgcompress` CLI。两者复用独立的 `CompressionCore`，共享编码、调度、缓存和文件处理逻辑。

[项目介绍](docs/project-introduction.md) · [版本记录](CHANGELOG.md) · [开发指南](CONTRIBUTING.md)

## 安装与使用

本地安装包位于 `dist/ImgCompress-Native-0.2.1-macos-arm64.dmg`，同时提供 ZIP 和 `.app`。要求 macOS 14+、Apple Silicon（M 系列）；实际验证平台为 macOS 15.7.7。

打开 DMG，将 **ImgCompress Native.app** 拖入 **Applications**。安装和运行不需要 Xcode 或 Homebrew。

当前使用 ad-hoc 签名，未经过 Apple 公证。若系统阻止首次打开，请确认来源后在「系统设置 → 隐私与安全性」选择「仍要打开」。

拖入图片或按 ⌘O 添加，默认使用自动格式，也可指定格式后开始处理。点击“粘贴图片”或按 ⌘V，可添加复制的图片内容或 Finder 中复制的图片文件。首次处理时选择输出目录；每批新建结果文件夹，重名自动编号。静态 JPEG/PNG/WebP 支持已实现，动画、AVIF、SVG 尚未支持。

## 自动格式与图片对比

默认“自动（WebP 优先）”对静态 PNG、JPEG 和 WebP 均尝试 WebP 编码，包括透明、半透明图片。画质控制 WebP 颜色压缩，保留透明通道；无需缩小时，若结果大于或等于原图则保留原文件及其真实格式。一批可能同时包含 WebP 和保留的原格式。

策略每张图最多尝试一次重新编码，无需缩小时，若没有体积收益则导出原文件副本并标明“保留原文件”。原文件副本保留原色彩和元数据；重新编码仍按 sRGB 8-bit、移除元数据处理。要求缩小时必须完成缩放，不以原文件替代。此策略不进行多格式竞赛，不保证全局最小体积；需要 PNG 或 JPEG 时可手动指定。[历史样本测量（0.2.0 原格式优先策略）](benchmarks/automatic-format.md)，不代表 0.2.1 的自动策略。

完成后点击图片行（缩略图、文件名、空白、结果信息或“对比”），打开可复用的独立对比窗口；右侧定位和删除按钮单独响应，不会打开预览。支持滑动分割、左右并排、同步放大和平移、复位；展示格式、方向修正后的尺寸和体积，棋盘格显示透明区域。只按需加载当前两张预览，长边最多 2560 像素；2× / 4× 相对适应窗口，不是原图像素 1:1。源文件以当前磁盘内容为准，文件被移走时显示错误并支持重试。

## 构建与测试

需要 macOS、Swift 6 工具链、`make`、`pkg-config`（可通过 Homebrew 安装）。推荐完整 Xcode；无需打开 IDE。脚本支持外部 `DEVELOPER_DIR`，不会修改全局 `xcode-select`。

```bash
./scripts/bootstrap-webp.sh
./scripts/swift.sh build -c release
./scripts/swift.sh test -c release
./scripts/package-app.sh
```

首次 bootstrap 下载 SHA-256 校验过的 libwebp 1.6.0 源码并编译静态库。生成程序不需要用户安装 Homebrew / WebP；安装包由 `scripts/package-app.sh` 生成。部署目标为 macOS 14，实际验证平台见性能报告。沙盒执行器需要时可对 SwiftPM 添加 `--disable-sandbox`，这不是应用运行设置。

## 当前能力

- 静态 JPEG / PNG / WebP 转换、质量控制、等比例缩小、不放大。
- WebP 无损编码、方向归一化、sRGB 8-bit 输出、JPEG 白底。
- 界面提供 1、2、4、8、16、24、32 个并发任务档位，默认 2，自动记住选择；处理时不可修改。实际并发仍受内存预算约束。
- 完成或停止后显示整批总耗时（读取、排队、编码、保存），不包含导入与选择目录时间，不累加单图耗时。
- 核心默认两路编码、512 MiB 估算工作内存预算；GUI 按设备内存选取 512–1536 MiB，超限明确拒绝。
- 内容缓存、在途任务去重、损坏缓存重建、默认 512 MiB 缓存限额。
- 不覆盖原图或已有输出，结构化进度与结果供 GUI / CLI 使用。

**本阶段拒绝 AVIF、SVG、GIF、APNG 与动画 WebP**。不保留原始元数据；高位深、广色域、隐藏透明 RGB 不能用当前“无损”模式声称原始信息完全保留。详见[设计与边界](docs/design.md)。

## 核心调用

```swift
import CompressionCore
import ImageCodecs

let engine = try CompressionEngine(configuration: .init(workspace: workingDirectory))
let result = try await engine.compress(.init(
    input: inputURL,
    output: outputURL, // 必须不存在，父目录需存在
    options: .init(format: .webp, quality: 80, maxWidth: 1600)
))
```

自动模式可传 `automaticFormat: true`，输出参数例如 `outputFolder.appendingPathComponent("image.auto")`，核心会把扩展名替换为真实格式；应以 `result.output` 为准。调用方必须为每个任务预留唯一文件名主体，核心仍拒绝覆盖已有文件。`result.format` 与 `result.keptOriginal` 用于解释结果。

工作目录由调用方管理；一个目录只供一个 Engine 使用。进度回调不是主线程回调，GUI 应自行切换到 MainActor。核心既不访问界面，也不打印终端内容。

## CLI 命令行工具

```bash
./scripts/swift.sh build -c release --product imgcompress
.build/release/imgcompress ./images -o ./compressed -j 8
```

支持多文件、目录、递归、自动 WebP、并发设置及 JSON 输出。详见 [CLI 使用说明](docs/cli.md)。

## 基准工具

这是开发期基准入口，不是最终 CLI 产品。

```bash
.build/release/compression-bench generate benchmarks/work/fixtures
.build/release/compression-bench compress input.png output.webp webp 1600 /tmp/imgcompress-work
python3 scripts/benchmark.py --legacy /path/to/original/imgcompress
```

对照脚本只读加载旧项目已安装的 `@jsquash/webp`，需要 Node.js。编码基线使用相同 RGBA 和参数；WASM 在 Node 中运行，不代表旧版 WebView 端到端。原生完整流水线、缓存命中、重复批次单独报告，不能混合宣传倍率。

项目结构：`Sources/MacApp` 原生界面，`Sources/ImageCodecs` 编解码，`Sources/CompressionCore` 调度与文件服务，`Sources/CompressionBench` 基准工具，`Tests` 正确性验证，`benchmarks` 原始结果。

[App 验收与截图](docs/app-verification.md) · [性能基线](benchmarks/latest.md) · [技术设计](docs/design.md) · [实施计划](docs/implementation-plan.md) · [第三方许可](THIRD_PARTY_NOTICES.md)

## 模块结构

```text
Sources/
  MacApp/            SwiftUI 界面、AppKit 文件与剪贴板操作
  CompressionCore/   自动策略、批处理、并发与内存预算、缓存、安全输出
  ImageCodecs/       ImageIO、CoreGraphics、Accelerate 与 libwebp
  CompressionCLI/    imgcompress 命令行入口
  CLIKit/            CLI 参数、输入扫描及报告
  CompressionBench/  开发期命令行基准工具
  CWebP/             libwebp Swift 模块接口
Tests/               核心、应用模型与 CLI 回归测试
scripts/             工具链选择、依赖构建、打包与性能测量
docs/                设计、验收、项目介绍
benchmarks/          可追溯的基准结果（注意对应版本）
```

## 许可

项目采用 [MIT License](LICENSE)。第三方依赖许可见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。仓库当前以私有方式托管，未发布公开下载。
