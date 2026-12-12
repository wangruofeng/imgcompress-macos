# 项目协作约定

- 默认使用简体中文回复和编写项目文档。
- 项目定位：独立 macOS 原生图片压缩应用，GUI / CLI 共同复用共享压缩核心。
- 项目为 MIT 开源。安装与构建入口见 README.md，CLI 用法见 docs/cli.md。
- `CompressionCore` / `ImageCodecs` 不得依赖 SwiftUI、AppKit、终端输出或全局界面状态。
- 不覆盖输入或已有输出；不把动画悄悄降级成静态；不把缓存命中成绩宣传成首次编码速度。
- 修改编码、调度、缓存或文件处理后，运行 `scripts/swift.sh test -c release`。
- 每次完成项目更新后，运行 `scripts/package-app.sh` 构建并校验新的本地 DMG，并在交付时告知安装包路径。
- 每轮代码修改完成后必须打包。打包脚本检测到代码或打包资源变化时自动将 `CFBundleVersion` 加 1，主窗口显示 `v版本号 (构建号)`。相同内容重复打包或仅修改文档不递增。将脚本生成的 `build-version.txt` 随代码一起提交，构建号跨版本延续。
- 性能测量顺序执行；分别记录首次编码、端到端处理、缓存、去重。保留原始数据与限制。
- 本地 App / DMG 构建已授权。推送公开仓库或发布新版 GitHub Release 前，确认当前请求覆盖对应操作。
