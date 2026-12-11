# ImgCompress Native

## 平台与技术栈
macOS 原生应用；Swift 6、SwiftUI、AppKit，独立 CompressionCore 供后续 CLI 复用。用户已在本会话确认平台、技术方案和创建安装包。

## 任务与范围
用户在本机导入图片，选择格式、质量、尺寸后批量保存。当前核心支持静态 JPEG、PNG、WebP，图片不上传，不覆盖原图。目标为可直接安装的 Apple Silicon Mac 应用。

## 已确认约束
优先原生性能；真实记录性能基线，不承诺未经验证的百倍提速；保留当前品牌与简体中文。完整动画、AVIF、SVG 和最终 CLI 尚未实现。

## 交付
本地 App、DMG 和 ZIP；当前没有可用 Developer ID，使用 ad-hoc 签名，未公证。未经授权不发布或推送远端。
