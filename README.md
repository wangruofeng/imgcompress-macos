# ImgCompress Native

独立 macOS 原生图片压缩项目。当前交付 **共享压缩核心与性能基线**，尚无图形界面；未来 macOS GUI 和 CLI 调用同一个 `CompressionCore`。

## 构建与测试

需要 macOS、Swift 6 工具链、`make`、`pkg-config`（可通过 Homebrew 安装）。推荐完整 Xcode；无需打开 IDE。脚本支持外部 `DEVELOPER_DIR`，不会修改全局 `xcode-select`。

```bash
./scripts/bootstrap-webp.sh
./scripts/swift.sh build -c release
./scripts/swift.sh test -c release
```

首次 bootstrap 下载 SHA-256 校验过的 libwebp 1.6.0 源码并编译静态库。生成程序不需要用户安装 Homebrew / WebP；本阶段不制作 App 安装包。部署目标为 macOS 14，实际验证平台见性能报告。沙盒执行器需要时可对 SwiftPM 添加 `--disable-sandbox`，这不是应用运行设置。

## 当前能力

- 静态 JPEG / PNG / WebP 转换、质量控制、等比例缩小、不放大。
- WebP 无损编码、方向归一化、sRGB 8-bit 输出、JPEG 白底。
- 默认两路编码、512 MiB 估算工作内存预算，超限明确拒绝。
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

工作目录由调用方管理；一个目录只供一个 Engine 使用。进度回调不是主线程回调，GUI 应自行切换到 MainActor。核心既不访问界面，也不打印终端内容。

## 基准工具

这是开发期基准入口，不是最终 CLI 产品。

```bash
.build/release/compression-bench generate benchmarks/work/fixtures
.build/release/compression-bench compress input.png output.webp webp 1600 /tmp/imgcompress-work
python3 scripts/benchmark.py --legacy /path/to/original/imgcompress
```

对照脚本只读加载旧项目已安装的 `@jsquash/webp`，需要 Node.js。编码基线使用相同 RGBA 和参数；WASM 在 Node 中运行，不代表旧版 WebView 端到端。原生完整流水线、缓存命中、重复批次单独报告，不能混合宣传倍率。

项目结构：`Sources/ImageCodecs` 编解码，`Sources/CompressionCore` 调度与文件服务，`Sources/CompressionBench` 基准工具，`Tests` 正确性验证，`benchmarks` 原始结果。

[性能基线](benchmarks/latest.md) · [技术设计](docs/design.md) · [实施计划](docs/implementation-plan.md) · [第三方许可](THIRD_PARTY_NOTICES.md)
