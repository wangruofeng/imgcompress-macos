import SwiftUI
import AppKit
import ImageIO
import ImageCodecs

struct ComparisonPair: Hashable, Codable {
    let input: URL
    let output: URL
    let keptOriginal: Bool
}

// CGImage 是不可变对象；预览只跨任务传递解码后的只读图像。
struct PreviewImage: @unchecked Sendable {
    let image: CGImage
    let info: ImageInfo
    var dimensions: String {
        (5...8).contains(info.orientation) ? "\(info.height) × \(info.width)" : "\(info.width) × \(info.height)"
    }
}
struct PreviewImages: Sendable {
    let original: PreviewImage
    let output: PreviewImage
}

enum PreviewLoader {
    static let maximumEdge = 2560
    static func load(_ url: URL) throws -> PreviewImage {
        try Task.checkCancellation()
        let info = try NativeCodec.inspect(url)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumEdge,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw CodecError.invalidImage }
        try Task.checkCancellation()
        return PreviewImage(image: image, info: info)
    }
    static func load(_ pair: ComparisonPair) throws -> PreviewImages {
        let original = try load(pair.input)
        let output = try load(pair.output)
        return PreviewImages(original: original, output: output)
    }
}

struct ComparisonView: View {
    let pair: ComparisonPair
    @State private var images: PreviewImages?
    @State private var failure: String?
    @State private var retry = 0
    @State private var mode = 0
    @State private var split = 0.5
    @State private var zoom = 1.0
    @State private var center = CGPoint(x: 0.5, y: 0.5)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("原图与输出对比").font(.headline)
                    Text(pair.input.lastPathComponent).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(pair.input.path)
                }
                Spacer(minLength: 16)
                Picker("对比方式", selection: $mode) {
                    Text("滑动对比").tag(0)
                    Text("左右并排").tag(1)
                }.pickerStyle(.segmented).frame(width: 200)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(20)
            Divider()
            if let images {
                loaded(images)
            } else if let failure {
                VStack(spacing: 14) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                    Text("无法载入对比图片").font(.headline)
                    Text(failure).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Text("请确认原图和输出文件仍在原位置。").font(.callout).foregroundStyle(.secondary)
                    Button("重新载入") { retry += 1 }
                }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("正在载入对比图片…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 740, minHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: retry) { await load() }
    }

    private func loaded(_ images: PreviewImages) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 20) {
                caption("原图", image: images.original)
                Spacer()
                caption(pair.keptOriginal ? "输出 · 保留原文件" : "输出", image: images.output)
            }.padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            Group {
                if mode == 0 {
                    ComparisonViewport(original: images.original.image, output: images.output.image,
                                       split: $split, zoom: zoom, center: $center)
                } else {
                    HStack(spacing: 1) {
                        ComparisonViewport(original: images.original.image, output: nil,
                                           split: $split, zoom: zoom, center: $center)
                        ComparisonViewport(original: images.output.image, output: nil,
                                           split: $split, zoom: zoom, center: $center)
                    }.background(Color(nsColor: .separatorColor))
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 18) {
                    Picker("缩放", selection: $zoom) {
                        Text("适应窗口").tag(1.0)
                        Text("放大 2×").tag(2.0)
                        Text("放大 4×").tag(4.0)
                    }.frame(width: 190)
                    Button("复位") { zoom = 1; center = CGPoint(x: 0.5, y: 0.5); split = 0.5 }
                    if mode == 0 {
                        Text("原图").font(.callout)
                        Slider(value: $split, in: 0...1).accessibilityLabel("分割位置")
                            .help("拖动滑块或图片中的分割线，查看同一区域的变化。")
                        Text("输出").font(.callout)
                    } else {
                        Spacer()
                        Text("两侧同步缩放与平移").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Text("拖动图片平移；棋盘格表示透明区域。预览长边最多 2560 像素，缩放倍数相对适应窗口，不代表原始像素 1:1。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .help("源文件以当前磁盘内容为准；预览不改变图片文件。")
            }.padding(16)
        }
    }
    private func caption(_ title: String, image: PreviewImage) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold))
            Text("\(image.info.format.rawValue.uppercased()) · \(image.dimensions) · \(AppModel.bytes(image.info.bytes))")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
    }
    @MainActor private func load() async {
        images = nil; failure = nil
        let task = Task.detached(priority: .userInitiated) { try PreviewLoader.load(pair) }
        do {
            let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            try Task.checkCancellation()
            images = result
        } catch is CancellationError { }
        catch { failure = error.localizedDescription }
    }
}

private struct ComparisonViewport: View {
    let original: CGImage
    let output: CGImage?
    @Binding var split: Double
    let zoom: Double
    @Binding var center: CGPoint
    @State private var dragStart: CGPoint?

    var body: some View {
        GeometryReader { geometry in
            let viewport = geometry.size
            let fit = min(viewport.width / CGFloat(original.width), viewport.height / CGFloat(original.height))
            let size = CGSize(width: CGFloat(original.width) * fit * zoom, height: CGFloat(original.height) * fit * zoom)
            let overflow = CGSize(width: max(0, size.width - viewport.width), height: max(0, size.height - viewport.height))
            let offset = CGSize(width: (0.5 - center.x) * overflow.width,
                                height: (0.5 - center.y) * overflow.height)
            ZStack(alignment: .topLeading) {
                Checkerboard()
                canvas(original, size: size, viewport: viewport, offset: offset)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: viewport.width * (output == nil ? 1 : split))
                    }
                if let output {
                    canvas(output, size: size, viewport: viewport, offset: offset)
                        .mask(alignment: .trailing) { Rectangle().frame(width: viewport.width * (1 - split)) }
                }
            }
            .frame(width: viewport.width, height: viewport.height).clipped()
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { value in
                    if dragStart == nil { dragStart = center }
                    guard let origin = dragStart else { return }
                    if overflow.width > 0 { center.x = min(1, max(0, origin.x - value.translation.width / overflow.width)) }
                    if overflow.height > 0 { center.y = min(1, max(0, origin.y - value.translation.height / overflow.height)) }
                }
                .onEnded { _ in dragStart = nil })
            .overlay(alignment: .topLeading) {
                if output != nil {
                    Rectangle().fill(.white).frame(width: 2, height: viewport.height)
                        .overlay { Image(systemName: "arrow.left.and.right").font(.caption.weight(.bold))
                            .foregroundStyle(.primary).padding(8).background(.regularMaterial, in: Circle()) }
                        .frame(width: 28, height: viewport.height).contentShape(Rectangle())
                        .offset(x: viewport.width * split - 14)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("comparisonViewport")).onChanged { value in
                            split = min(1, max(0, value.location.x / max(1, viewport.width)))
                        }, including: .all)
                        .accessibilityHidden(true)
                }
            }
        }.coordinateSpace(name: "comparisonViewport").accessibilityElement(children: .ignore).accessibilityLabel(output == nil ? "图片预览" : "原图与输出滑动对比")
    }
    private func canvas(_ image: CGImage, size: CGSize, viewport: CGSize, offset: CGSize) -> some View {
        Image(decorative: image, scale: 1).resizable().interpolation(.high)
            .frame(width: size.width, height: size.height)
            .position(x: viewport.width / 2 + offset.width, y: viewport.height / 2 + offset.height)
            .frame(width: viewport.width, height: viewport.height)
    }
}

private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let edge: CGFloat = 12
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(nsColor: .controlBackgroundColor)))
            for row in 0...Int(size.height / edge) {
                for col in 0...Int(size.width / edge) where (row + col).isMultiple(of: 2) {
                    context.fill(Path(CGRect(x: CGFloat(col) * edge, y: CGFloat(row) * edge, width: edge, height: edge)),
                                 with: .color(Color.primary.opacity(0.07)))
                }
            }
        }.accessibilityHidden(true)
    }
}
