# CLI 命令行工具

`imgcompress` 与 Mac App 复用 CompressionCore / ImageCodecs，共享 WebP 优先策略、透明度处理、内存调度、缓存及安全输出逻辑。两端提供相同的源格式优先与 WebP 无损编码策略。CLIKit 仅负责参数、输入清单与结果呈现；核心不依赖终端或 AppKit。

## 构建和安装

```bash
./scripts/bootstrap-webp.sh
./scripts/swift.sh build -c release --product imgcompress
mkdir -p "$HOME/.local/bin"
install -m 755 .build/release/imgcompress "$HOME/.local/bin/imgcompress"
```

将 `~/.local/bin` 加入 PATH 后可运行 `imgcompress --help`。运行需要 macOS 14+，构建依赖沿用 README；二进制静态链接 libwebp，无需安装 Homebrew。CLI 可从源码构建，GUI 安装包只包含 App。

## 示例

```bash
# 默认自动 WebP，八路并发，处理目录第一层
imgcompress ./images -o ./compressed -j 8

# 多个文件，含空格的路径用引号
imgcompress "photo one.png" photo.jpg -o ./compressed

# 包含子目录；输出 JSON
imgcompress ./images -o ./compressed -j 4 --recursive --json > result.json

# 手动指定输出格式、质量、缩小宽度
imgcompress ./images -o ./compressed --format webp --quality 80 --max-width 1920

# 源格式优先，PNG 按画质有损优化并保留原尺寸
imgcompress ./images -o ./compressed --format auto-source --quality 80

# 固定 WebP 无损，保留原尺寸
imgcompress ./images -o ./compressed --format webp --lossless

# 名字以减号开头的输入
imgcompress -o ./compressed -- -image.png
```

参数详见 `imgcompress --help`。并发可选 1、2、4、8、16、24、32，默认 2；质量 1–100，默认 80；宽度 0 表示原始尺寸；输出格式 auto/auto-source/webp/jpeg/png，默认 auto。

## 批量和输出规则

- 输入目录默认不递归；`--recursive` 包含子目录。目录扫描仅选取 jpg/jpeg/png/webp 扩展名，跳过隐藏项和符号链接。显式文件会交给核心按内容验证，因此错误扩展名不影响核心格式判断。
- 输入清单在创建本轮输出目录前完成；建议把输出目录放到输入目录之外，以免下次递归扫描包含历史结果。
- 同一路径去重；不同路径的相同内容仍保留各自输出，核心可复用编码结果。
- 每次在 `-o` 下新建 `ImgCompress-UUID` 目录，扁平保存输出，重名主体自动编号。不会覆盖原图或已有结果。自动模式的实际扩展名取决于最终格式。
- 自动尝试 WebP，包括透明图；无需缩小时，结果不比原文件小就保留原始字节。指定实际缩小时优先满足尺寸。JPEG 手动输出会将透明区域填白。
- 一次最多 10000 个文件，每 200 个分段投递，共用引擎和并发/内存预算。单个坏图失败不会中断其他图片。输入目录不可读、路径不存在等清单错误在编码前终止。
- 默认使用进程独立临时缓存，正常结束后清理，不与 GUI 共享工作目录。强制终止可能留下临时工作目录和已完成的输出；首版未提供优雅中断或断点续跑。
- `auto-source` 保留源格式。PNG 按画质量化颜色，忽略最大宽度，保留原尺寸和透明度。JPEG、WebP 仍按最大宽度设置处理。两种自动模式在无需缩小时，若结果未变小就保留原文件。
- `--lossless` 仅与 `--format webp` 搭配，忽略最大宽度，保留解码后的 sRGB 8-bit 像素和原尺寸。重编码会移除元数据。
- 暂不支持动画、AVIF、SVG 和标准输入图片流。目录中的非候选扩展名被忽略，不计为失败；显式传入不支持的文件会报告失败。

## 脚本集成

退出码：`0` 全部成功；`1` 文件处理或运行失败（可有成功结果）；`2` 参数/输入清单错误。

`--json` 将结构化报告写入 stdout；全局错误写入 stderr。部分文件失败仍输出 JSON 并返回 1。报告包含结果目录、并发上限、处理耗时、成功/失败数，以及每个输入的结果或错误。结果中的 `output` 是文件 URL，`format` 为实际格式，`keptOriginal` 表示保留原文件，`route` 区分编码、缓存和去重。

`inputBytes` / `outputBytes` 只汇总成功项目。`elapsedSeconds` 为处理阶段墙钟时间，包含读取、排队、编码与导出，不含参数解析、目录扫描、引擎初始化或打印报告；不是纯编码耗时。输出在全部批次结束后打印，暂不提供实时进度条。

## 验证

新增参数校验、目录扫描/去重/符号链接、失败隔离与原文件回退测试。35 项 Release 测试通过；实际二进制另用生成样本检查 201 文件跨批处理、JSON 和退出码，不涉及用户原图性能实测。
