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
