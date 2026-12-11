# 开发指南

使用 README 中的脚本构建项目。完整 Xcode 提供匹配的 macOS SDK；无需打开 IDE，也无需修改全局 xcode-select。

## 修改约定

- 文档默认使用简体中文，保持 UI 文案与当前版本一致。
- CompressionCore 与 ImageCodecs 不依赖 SwiftUI、AppKit 或终端输出。
- 不覆盖输入或已存在的输出，不将动画静默降级为单帧。
- 修改编码、缓存、调度或文件处理后运行 `./scripts/swift.sh test -c release`。
- 使用 `git diff --check` 检查提交；不提交 `.build`、`dist`、工作样本、私有原图、凭据或临时日志。
- 性能测量顺序执行，记录格式、质量、尺寸、并发、缓存状态和计时边界。
- 更新版本时同步 README、CHANGELOG 和打包脚本。

## 本地打包

执行 `./scripts/package-app.sh` 生成 App、DMG、ZIP 和校验和。默认 ad-hoc 签名；Developer ID 签名与公证需要另外配置，不应把本地打包等同于公开发行。

## CLI 开发

`Sources/CompressionCLI` 只保留命令入口；`Sources/CLIKit` 负责参数、目录扫描、输出命名和报告。压缩策略与调度继续维护在共享核心中。CLIKit 不依赖 AppKit / SwiftUI，测试导入 CLIKit，避免触发可执行入口。

```bash
./scripts/swift.sh build -c release --product imgcompress
./scripts/swift.sh test -c release
.build/release/imgcompress --help
```

CLI 参数或输出规则变更时同步 [CLI 文档](docs/cli.md)、README 和 CHANGELOG。文件测试使用临时目录及生成样本；性能实测另行安排。CLI 源码更新不自动改变 GUI 的版本号或既有 Release 附件。
