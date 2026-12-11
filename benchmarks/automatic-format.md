# 自动格式样本测量

2026-12-11，Apple Silicon / macOS 15.7.7，Release。按顺序执行，每种模式预热 1 次后测量 3 次，每次使用独立引擎目录（不命中缓存）。时间包含读取、摘要、编码、缓存写入及导出；质量 80，原始尺寸。

| 合成样本 | 模式 | 中位耗时 | 输出格式 | 输入字节 | 输出字节 | 原文件回退 |
|---|---|---:|---|---:|---:|---|
| 照片.jpg | auto | 59.74 ms | jpeg | 793316 | 650363 | 否 |
| 照片.jpg | webp | 143.42 ms | webp | 793316 | 240728 | 否 |
| 网页.webp | auto | 105.53 ms | webp | 242544 | 223344 | 否 |
| 网页.webp | webp | 105.43 ms | webp | 242544 | 223344 | 否 |
| 透明图.png | auto | 65.34 ms | png | 2480248 | 2480248 | 是 |
| 透明图.png | webp | 122.44 ms | webp | 2480248 | 153662 | 否 |

自动策略优先保留源格式，并避免无需缩小时体积增加。JPEG 样本保留 JPEG 编码更快，固定 WebP 则输出更小；透明 PNG 样本自动保留原文件，WebP 有损输出明显更小。这里的 PNG 与 WebP 质量语义不同，不能用这张表宣称自动模式同时最省时、体积最小或画质相同。三张合成样本不足以代表用户的真实素材全集。

原始记录：[automatic-format.json](automatic-format.json)。样本来源为现有基线生成器中的 gradient JPEG、alpha PNG、gradient 原生 WebP，实际文件复制到 `/private/tmp/imgcompress-auto-check/input`。复现入口：`compression-bench compress INPUT OUTPUT.auto auto 0 UNIQUE_WORKSPACE`；固定对照将 `auto` 改为 `webp`。
