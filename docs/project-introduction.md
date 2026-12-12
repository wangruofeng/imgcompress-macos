# 项目介绍

ImgCompress 是一款面向 Apple Silicon Mac 的原生离线图片压缩工具。可批量处理静态 JPEG、PNG 和 WebP，支持增量压缩、原图对比和按需导出。需要保留源格式时，可使用源格式优先模式，其中 PNG 按画质进行有损优化并保留尺寸及透明度。

GUI 使用 SwiftUI 和 AppKit。GUI 和 `imgcompress` CLI 共用 Swift 压缩核心，底层使用 ImageIO、CoreGraphics、Accelerate 和静态链接的 libwebp。核心统一负责调度、内存预算、在途任务合并和安全输出。GUI 和 CLI 默认关闭磁盘压缩缓存。

重编码采用 sRGB 8-bit 并移除元数据。自动模式保留原文件时会保留原始字节。动画、AVIF 和 SVG 暂不支持。性能数据按首次编码、缓存命中和去重分别记录，详见[基准记录](../benchmarks/throughput-2026-12-12.md)。

[安装与使用](../README.md) · [CLI 用法](cli.md) · [技术设计](design.md)
