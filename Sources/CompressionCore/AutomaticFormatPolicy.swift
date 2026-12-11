import Foundation
import ImageCodecs

/// 自动模式只编码一次；核心根据结果体积决定是否保留原文件。
public enum AutomaticFormatPolicy {
    public static func options(for info: ImageInfo, quality: Int, maxWidth: Int,
                               preference: AutomaticFormatPreference = .webp) -> EncodeOptions {
        let optimizePNG = preference == .source && info.format == .png
        return EncodeOptions(format: preference == .webp ? .webp : info.format,
                             quality: quality,
                             maxWidth: optimizePNG ? 0 : maxWidth,
                             pngColorQuantization: optimizePNG)
    }
}
