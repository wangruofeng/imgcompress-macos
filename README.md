<p align="center">
  <img src="docs/screenshots/imgcompress-logo.png" width="112" height="112" alt="ImgCompress 应用图标">
</p>

<h1 align="center">ImgCompress Native (macOS)</h1>

<p align="center">离线 macOS 图片压缩工具，支持批量处理静态 JPEG、PNG 和 WebP。</p>

<p align="center">
  <a href="https://github.com/wangruofeng/imgcompress-macos/releases/latest"><img src="https://img.shields.io/github/v/release/wangruofeng/imgcompress-macos?style=flat-square&amp;label=Release&amp;color=007AFF" alt="最新版本"></a>
  <a href="#安装"><img src="https://img.shields.io/badge/macOS-14%2B%20%C2%B7%20Apple%20Silicon-555B65?style=flat-square&amp;logo=apple" alt="macOS 14 或更新版本，Apple Silicon"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-E4A318?style=flat-square" alt="MIT 许可证"></a>
</p>

<p align="center">
  <a href="#安装">下载与安装</a> ·
  <a href="docs/cli.md">CLI 用法</a> ·
  <a href="benchmarks/throughput-2026-12-12.md">性能实测</a>
</p>

## 其他版本

- **ImgCompress Web**：无需安装，打开浏览器即可压缩图片。[在线体验](https://img-compress.wangruofeng007.com/) · [网页端源码](https://github.com/wangruofeng/imgcompress-web)
- **ImgCompress Desktop（Windows / macOS）**：适合 Windows 用户，也提供 macOS 安装包。Linux 及其他平台请以发行页和构建说明为准。[项目与构建说明](https://github.com/wangruofeng/imgcompress-desktop) · [下载安装包](https://github.com/wangruofeng/imgcompress-desktop/releases/latest)

## 项目案例与功能演示

<table>
  <tr>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/imgcompress-0.0.2-import.png" alt="导入界面与压缩设置" width="100%"><br>
      <strong>导入与压缩设置</strong><br>
      拖入、选择或粘贴图片，可调整输出格式、画质、尺寸与并发。
    </td>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/imgcompress-0.0.2-queue.png" alt="453 张图片的批量队列" width="100%"><br>
      <strong>批量图片队列</strong><br>
      示例队列包含 453 张图片，总体积 717.9 MB。
    </td>
  </tr>
  <tr>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/imgcompress-0.0.2-results.png" alt="批量压缩完成后的体积和耗时" width="100%"><br>
      <strong>批量压缩结果</strong><br>
      本次演示耗时 18.90 秒，总体积从 717.9 MB 降至 43.7 MB，减少 93.9%。
    </td>
    <td width="50%" align="center" valign="top">
      <img src="docs/screenshots/imgcompress-0.0.2-comparison.png" alt="原图与压缩结果的滑动对比" width="100%"><br>
      <strong>压缩前后对比</strong><br>
      支持滑动或并排查看。本例保持原尺寸，PNG 从 1.3 MB 压到 56 KB 的 WebP。
    </td>
  </tr>
</table>

## 安装

从 [GitHub Release](https://github.com/wangruofeng/imgcompress-macos/releases/latest) 下载最新版 DMG，将 **ImgCompress.app** 拖入「应用程序」。需要 macOS 14 或更新版本及 Apple Silicon。

安装包使用 ad-hoc 签名，未经过 Apple 公证。若系统拦截，确认来源后可在「系统设置 → 隐私与安全性」选择「仍要打开」。

## 使用

1. 拖入、选择或粘贴图片，单批最多 500 张。
2. 选择输出格式和画质，再点击「压缩」。追加图片后只处理尚未成功压缩的图片。
3. 双击结果可对比原图，点击文件夹图标可在 Finder 中定位。结果默认暂存，点击「导出」保存，也可开启「自动导出」。

默认使用「自动（WebP 优先）」。需要兼容不支持 WebP 的平台时，可选「自动（源格式优先）」；PNG 会按画质有损压缩，保留尺寸和透明度。两种自动模式在无需缩小尺寸时，若结果未变小就保留原文件。

画质快捷档为体积优先 60%、均衡 80%、画质优先 95%。并发默认自动，也可手动选择 1、2、4、8、16。

## 性能实测 · GPT-6.3 Astra

我用 **GPT-6.3 Astra** 迭代 ImgCompress，给它的挑战是把图片压缩再提速 100 倍。实测最快的一组是 **12.14 倍**：96 张小图从 **548.56 ms 降到 45.17 ms**。如果你想试试这个模型在真实项目里能做什么，可以从这组数据和可复查的源码入手。

| 首次批处理 | 旧版 8 路 | 新版 8 路 | 新版自动 14 路 | 提速 |
| --- | ---: | ---: | ---: | ---: |
| 96 张小图 · 快速 | 548.56 ms | 51.96 ms | 45.17 ms | **12.14×** |
| 96 张小图 · 标准 | 533.63 ms | 58.86 ms | 46.18 ms | **11.56×** |
| 64 张中图 · 快速 | 492.60 ms | 318.41 ms | 230.56 ms | **2.14×** |
| 64 张中图 · 标准 | 839.22 ms | 732.90 ms | 565.60 ms | **1.48×** |

同样使用 8 路并发，快速模式处理小图已省下约 **497 ms**。这轮改造将轮询改为有空位就唤醒任务，GUI 和 CLI 默认关闭磁盘缓存，同时保留正在处理的重复任务合并。再提高到 14 路只多省了 **6.79 ms**。磁盘缓存对重复处理仍有价值，同批中图命中缓存的重跑约 42 ms。

测试在 14 个逻辑 CPU、36 GiB 内存的 Mac 上进行。输入为不同的合成 JPEG，小图 160 × 100，中图 1280 × 800，自动 WebP 优先、质量 80、原尺寸。表内是三轮中位数，包含批处理检查、排队、编码和落盘，未计入 GUI 导入、另选目录导出或缓存命中。首轮逐文件比对的 320 份输出完全一致。这次未达到 100 倍目标，真实图库的收益取决于尺寸、格式和硬件。

[测试方法与瓶颈分析](benchmarks/throughput-2026-12-12.md) · [原始 CSV](benchmarks/throughput-2026-12-12.csv) · [WebP 内部线程测试](benchmarks/webp-threads-2026-12-12.json)

## 构建与开发

需要 macOS、Swift 6、`make` 和 `pkg-config`。打包脚本会构建 libwebp，并将 App、DMG、ZIP 和校验和写入 `dist/`。

```bash
./scripts/bootstrap-webp.sh
./scripts/swift.sh test -c release
./scripts/package-app.sh
```

[CLI 用法](docs/cli.md) · [界面设计](docs/gui-design.md) · [核心设计](docs/design.md) · [开发指南](CONTRIBUTING.md) · [版本记录](CHANGELOG.md)

[MIT 许可](LICENSE) · [第三方许可](THIRD_PARTY_NOTICES.md)
