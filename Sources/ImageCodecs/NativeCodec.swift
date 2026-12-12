import Foundation
import ImageIO
import CoreGraphics
import Accelerate
import CWebP

/// 与 AppKit / SwiftUI 无关。像素契约：已应用方向、8-bit sRGB、straight RGBA。
public enum NativeCodec {
    public static var version: String {
        "core-1-srgb8-imageio-\(ProcessInfo.processInfo.operatingSystemVersionString)-webp-\(WebPGetEncoderVersion())"
    }

    public static func inspect(_ url: URL) throws -> ImageInfo {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw CodecError.invalidImage }
        let size = values.fileSize ?? 0
        guard size > 0, size <= 100 * 1024 * 1024 else { throw CodecError.tooLarge }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { throw CodecError.invalidImage }
        guard CGImageSourceGetCount(source) == 1 else { throw CodecError.animatedImage }
        let format: ImageFormat
        switch type {
        case "public.jpeg": format = .jpeg
        case "public.png": format = .png
        case "org.webmproject.webp": format = .webp
        default: throw CodecError.unsupportedFormat
        }
        guard w > 0, h > 0, w <= 40_000_000 / h else { throw CodecError.tooLarge }
        return ImageInfo(width: w, height: h, orientation: props[kCGImagePropertyOrientation] as? Int ?? 1,
                         format: format, bytes: size)
    }

    public static func decode(_ url: URL, maxWidth: Int = 0, flatten: Bool = false) throws -> Raster {
        try decodeSnapshot(url, info: inspect(url), maxWidth: maxWidth, flatten: flatten)
    }

    // 仅复用同一份不可变快照的检查结果。
    package static func decodeSnapshot(_ url: URL, info: ImageInfo, maxWidth: Int, flatten: Bool) throws -> Raster {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw CodecError.invalidImage
        }
        let rotated = (5...8).contains(info.orientation)
        let orientedW = rotated ? info.height : info.width
        let orientedH = rotated ? info.width : info.height
        let scale = maxWidth > 0 ? min(1, Double(maxWidth) / Double(orientedW)) : 1
        let targetW = max(1, Int((Double(orientedW) * scale).rounded()))
        let targetH = max(1, Int((Double(orientedH) * scale).rounded()))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(targetW, targetH),
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let color = CGColorSpace(name: CGColorSpace.sRGB) else { throw CodecError.invalidImage }
        var pixels = [UInt8](repeating: 0, count: targetW * targetH * 4)
        try pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: targetW, height: targetH,
                                          bitsPerComponent: 8, bytesPerRow: targetW * 4, space: color,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
                throw CodecError.invalidImage
            }
            let rect = CGRect(x: 0, y: 0, width: targetW, height: targetH)
            if flatten { context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(rect) }
            context.interpolationQuality = .high
            context.draw(cgImage, in: rect)
            if !flatten && info.format != .jpeg {
                var buffer = vImage_Buffer(data: raw.baseAddress!, height: vImagePixelCount(targetH),
                                           width: vImagePixelCount(targetW), rowBytes: targetW * 4)
                guard vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
                    throw CodecError.invalidImage
                }
            }
        }
        return Raster(rgba: pixels, width: targetW, height: targetH)
    }

    public static func encode(_ raster: Raster, to url: URL, options: EncodeOptions) throws {
        try options.validate()
        guard raster.width > 0, raster.height > 0, raster.width <= 40_000_000 / raster.height,
              raster.rgba.count == raster.width * raster.height * 4 else { throw CodecError.invalidImage }
        if options.format == .webp { try encodeWebP(raster, to: url, options: options); return }
        let pixels = options.pngColorQuantization == true
            ? try quantizePNGColors(raster.rgba, quality: options.quality)
            : raster.rgba
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: raster.width, height: raster.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: raster.width * 4, space: color,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithURL(url as CFURL,
                    (options.format == .jpeg ? "public.jpeg" : "public.png") as CFString, 1, nil) else {
            throw CodecError.encodingFailed
        }
        CGImageDestinationAddImage(destination, image,
            [kCGImageDestinationLossyCompressionQuality: Double(options.quality) / 100] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CodecError.encodingFailed }
    }

    private static func quantizePNGColors(_ pixels: [UInt8], quality: Int) throws -> [UInt8] {
        let bits = 2 + 6 * quality * quality / 10_000
        let levels = (1 << bits) - 1
        let palette = (0...255).map { component in
            let level = (component * levels + 127) / 255
            return UInt8((level * 255 + levels / 2) / levels)
        }
        var result = pixels
        for index in stride(from: 0, to: result.count, by: 4) {
            if index.isMultiple(of: 262_144) { try Task.checkCancellation() }
            result[index] = palette[Int(result[index])]
            result[index + 1] = palette[Int(result[index + 1])]
            result[index + 2] = palette[Int(result[index + 2])]
        }
        return result
    }

    private static func encodeWebP(_ raster: Raster, to url: URL, options: EncodeOptions) throws {
        guard raster.width <= 16383, raster.height <= 16383 else { throw CodecError.tooLarge }
        var config = WebPConfig()
        guard WebPConfigInit(&config) != 0 else { throw CodecError.encodingFailed }
        config.quality = Float(options.quality); config.method = Int32(options.webpMethod)
        config.lossless = options.lossless ? 1 : 0; config.exact = options.lossless ? 1 : 0
        config.alpha_quality = 100
        var picture = WebPPicture()
        guard WebPPictureInit(&picture) != 0 else { throw CodecError.encodingFailed }
        defer { WebPPictureFree(&picture) }
        picture.width = Int32(raster.width); picture.height = Int32(raster.height)
        picture.use_argb = options.lossless ? 1 : 0
        guard raster.rgba.withUnsafeBufferPointer({ WebPPictureImportRGBA(&picture, $0.baseAddress!, Int32(raster.width * 4)) }) != 0 else {
            throw CodecError.encodingFailed
        }
        // 有损导入只为非全不透明的图像分配 A 平面。较大的透明图可并行压缩透明度与颜色。
        if !options.lossless && picture.a != nil && raster.width * raster.height >= 512 * 512 {
            config.thread_level = 1
        }
        guard WebPValidateConfig(&config) != 0 else { throw CodecError.invalidOptions }
        guard let file = fopen(url.path, "wb") else { throw CodecError.encodingFailed }
        defer { fclose(file) }
        picture.custom_ptr = UnsafeMutableRawPointer(file)
        picture.writer = { data, size, pic in
            guard let file = pic?.pointee.custom_ptr?.assumingMemoryBound(to: FILE.self), let data else { return 0 }
            return fwrite(data, 1, size, file) == size ? 1 : 0
        }
        guard WebPEncode(&config, &picture) != 0, fflush(file) == 0 else { throw CodecError.encodingFailed }
    }
}
