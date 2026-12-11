import Foundation
import ImageCodecs

/// 自动模式只尝试 WebP，包含透明图片；是否保留原文件由核心根据编码后体积判断。
/// 不运行候选编码竞赛，不声称同时取得全局最短耗时与最小体积。
public enum AutomaticFormatPolicy {
    public static func options(for info: ImageInfo, quality: Int, maxWidth: Int) -> EncodeOptions {
        EncodeOptions(format: .webp, quality: quality, maxWidth: maxWidth)
    }
}
