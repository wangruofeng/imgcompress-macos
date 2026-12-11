# 性能基线（第一阶段）

执行时间（北京时间）：2026-12-11T17:44:42.701217+08:00；机器：arm64；系统：macOS-15.7.7-arm64-arm-64bit-Mach-O。

## 编码器对照

编码基线：相同 RGBA，quality=80/method=4/thread_level=0，一次预热、三次测量，均包含输出写入；WASM 在 Node 中运行，不代表旧版 WebView 端到端。

| 合成样本 | 尺寸 | 原生中位数 ms | WASM 中位数 ms | 提速比 | 原生 / WASM 峰值 RSS MiB | 输出字节一致 |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| gradient | 1600 × 1000 | 88.74 | 134.48 | 1.52× | 32.0 / 106.4 | 是 |
| alpha | 1200 × 800 | 103.84 | 132.10 | 1.27× | 60.4 / 133.6 | 是 |
| large | 4000 × 3000 | 746.38 | 1092.93 | 1.46× | 231.1 / 352.2 | 是 |

RSS 是各自测试进程的峰值，包含运行时、输入载入、预热和编码；不是编码器净分配量，也不是完整旧版 App 内存。样本均为确定性合成图片，尚未覆盖真实照片、全部格式与多台机器。

## 原生端到端与缓存

每个场景执行一次。核心时间包含快照、摘要、调度、编解码或缓存校验、缓存写入和结果导出；进程时间另含启动与退出。缩小输出与原尺寸输出不是相同工作量，不据此宣称同任务提速。

| 样本 | 最大宽度（0 为原尺寸） | 场景 | 核心 ms | 进程 ms | 路径 |
| --- | ---: | --- | ---: | ---: | --- |
| gradient | 0 | cold | 107.78 | 112.58 | encoded |
| gradient | 0 | cached | 6.28 | 10.64 | cacheHit |
| gradient | 800 | cold | 32.45 | 36.41 | encoded |
| gradient | 800 | cached | 5.56 | 9.88 | cacheHit |
| alpha | 0 | cold | 124.65 | 129.13 | encoded |
| alpha | 0 | cached | 6.12 | 10.49 | cacheHit |
| alpha | 800 | cold | 62.74 | 66.85 | encoded |
| alpha | 800 | cached | 5.92 | 10.12 | cacheHit |
| large | 0 | cold | 838.25 | 844.71 | encoded |
| large | 0 | cached | 14.33 | 19.07 | cacheHit |
| large | 800 | cold | 103.09 | 107.54 | encoded |
| large | 800 | cached | 11.86 | 16.24 | cacheHit |

## 重复批次

24 份相同输入，4 路配置；进程总耗时 217.61 ms。路径计数：`{"encoded": 1, "cacheHit": 9, "coalesced": 14}`。

这衡量去重，不衡量 24 张不同图片的编码吞吐。内容校验和每个输出文件的导出均真实执行。

## 结论与下一步

本次没有证明首次编码快 100 倍或 1000 倍。编码器提速、缓存收益与批量去重需分别解读。下一步扩充真实照片/截图、逐阶段剖析、原版 WebView 端到端及不同机器测试，再决定进一步优化和 GUI 开发。

复现：先运行 `scripts/bootstrap-webp.sh`、`scripts/swift.sh build -c release`，再运行 `python3 scripts/benchmark.py --legacy /path/to/original/imgcompress`。完整样本与次数见同名 JSON。
