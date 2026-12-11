import Foundation

public enum ImageFormat: String, Codable, Sendable, CaseIterable {
    case jpeg, png, webp
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
}

public struct EncodeOptions: Codable, Hashable, Sendable {
    public var format: ImageFormat
    public var quality: Int
    public var maxWidth: Int
    public var lossless: Bool
    public var webpMethod: Int
    public var pngColorQuantization: Bool?
    public init(format: ImageFormat = .webp, quality: Int = 80, maxWidth: Int = 0,
                lossless: Bool = false, webpMethod: Int = 4, pngColorQuantization: Bool = false) {
        self.format = format; self.quality = quality; self.maxWidth = maxWidth
        self.lossless = lossless; self.webpMethod = webpMethod
        self.pngColorQuantization = pngColorQuantization ? true : nil
    }
    public func validate() throws {
        guard (0...100).contains(quality), maxWidth >= 0, (0...6).contains(webpMethod),
              !lossless || (format == .webp && maxWidth == 0),
              pngColorQuantization != true || (format == .png && maxWidth == 0) else {
            throw CodecError.invalidOptions
        }
    }
}

public struct ImageInfo: Codable, Sendable {
    public let width: Int
    public let height: Int
    public let orientation: Int
    public let format: ImageFormat
    public let bytes: Int
    public var pixels: Int { width * height }
}

public struct Raster: Sendable {
    public var rgba: [UInt8]
    public let width: Int
    public let height: Int
    public init(rgba: [UInt8], width: Int, height: Int) {
        self.rgba = rgba; self.width = width; self.height = height
    }
}

public enum CodecError: Error, LocalizedError, Sendable {
    case invalidOptions, invalidImage, unsupportedFormat, animatedImage, tooLarge, encodingFailed
    public var errorDescription: String? {
        switch self {
        case .invalidOptions: "参数无效；无损模式仅支持 WebP 且不能缩放"
        case .invalidImage: "图片损坏或无法解码"
        case .unsupportedFormat: "当前核心仅支持静态 JPEG、PNG、WebP"
        case .animatedImage: "当前阶段不处理动画，拒绝静默丢帧"
        case .tooLarge: "图片超过文件、像素或编码格式限制"
        case .encodingFailed: "编码失败"
        }
    }
}
