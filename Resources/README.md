# 应用图标来源

`AppIcon.icns` 沿用原 ImgCompress 项目的 `resources/darwin/AppIcon.icns`（MIT），未改变图案。画布为 1024 × 1024，alpha > 16 的可见边界为 (97, 97)–(927, 927)，符合既有 Dock 留边规范。

打包时设置 `CFBundleIconFile=AppIcon`，应用不在运行时替换 Dock 图标。
