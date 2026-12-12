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
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let pair: ComparisonPair
    @State private var images: PreviewImages?
    @State private var failure: String?
    @State private var retry = 0
    @AppStorage("comparisonSideBySide") private var showsSideBySide = false
    @State private var split = 0.5
    @State private var zoom = 1.0
    @State private var center = CGPoint(x: 0.5, y: 0.5)

    var body: some View {
        VStack(spacing: 0) {
            if let images {
                loaded(images)
            } else if let failure {
                VStack(spacing: 14) {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(.secondary)
                    Text("无法加载图片").font(.headline)
                    Text(failure).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("重试") { retry += 1 }
                        .pointingHandOnHover()
                }.padding(32).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("加载中…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 740, minHeight: 540)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(pair.input.lastPathComponent)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("对比方式", selection: $showsSideBySide) {
                    Text("滑动").tag(false)
                    Text("并排").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 108)
                .disabled(images == nil)
            }
        }
        .background {
            // 让 Esc 在工具栏获得焦点时也能关闭当前预览。
            Button("关闭预览") { dismissWindow(id: "comparison") }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .task(id: retry) { await load() }
    }

    private func loaded(_ images: PreviewImages) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                caption("原图", image: images.original, alignment: .leading)
                difference(images)
                caption("压缩后", image: images.output, alignment: .trailing)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .help(pair.input.path)
            Divider()
            Group {
                if !showsSideBySide {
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
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showsSideBySide)
            Divider()
            HStack(spacing: 18) {
                Picker("缩放", selection: $zoom) {
                    Text("适应窗口").tag(1.0)
                    Text("2×").tag(2.0)
                    Text("4×").tag(4.0)
                }
                .pickerStyle(.segmented).frame(width: 212)
                .help("缩放倍数以适应窗口为基准。放大后可拖动平移。")
                Button {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) {
                        zoom = 1
                        center = CGPoint(x: 0.5, y: 0.5)
                        split = 0.5
                    }
                } label: {
                    Label("复位", systemImage: "arrow.counterclockwise")
                }
                    .pointingHandOnHover()
                    .disabled(zoom == 1 && center == CGPoint(x: 0.5, y: 0.5) && split == 0.5)
                if !showsSideBySide {
                    Text("分割位置").font(.callout).foregroundStyle(.secondary)
                    Slider(value: $split, in: 0...1).accessibilityLabel("分割位置")
                        .help("调整原图与结果的分割位置。")
                } else {
                    Spacer()
                }
                Text("Esc 关闭").font(.callout).foregroundStyle(.secondary)
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
    private func caption(_ title: String, image: PreviewImage, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.callout).foregroundStyle(.secondary)
                Text(AppModel.bytes(image.info.bytes)).font(.title3.weight(.semibold))
            }
            Text("\(image.info.format.rawValue.uppercased()) · \(image.dimensions)")
                .font(.callout).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: alignment, vertical: .center))
    }

    private func difference(_ images: PreviewImages) -> some View {
        let delta = images.output.info.bytes - images.original.info.bytes
        let ratio = Double(abs(delta)) / Double(images.original.info.bytes)
        let percent = ratio.formatted(.percent.precision(.fractionLength(0...1)))
        let label = delta == 0 ? "体积不变" : (delta < 0 ? "节省 \(percent)" : "增加 \(percent)")
        return Text(pair.keptOriginal ? "保留原图" : label)
            .font(.headline).monospacedDigit()
            .foregroundStyle(delta < 0 ? Color.accentColor : Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background((delta < 0 ? Color.accentColor : Color.primary).opacity(0.09), in: Capsule())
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
                    .frame(width: min(size.width, viewport.width), height: min(size.height, viewport.height))
                    .position(x: viewport.width / 2, y: viewport.height / 2)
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
                        .shadow(color: .black.opacity(0.4), radius: 1)
                        .overlay { Image(systemName: "arrow.left.and.right").font(.body.weight(.semibold))
                            .foregroundStyle(.primary).frame(width: 36, height: 36).background(.regularMaterial, in: Circle()) }
                        .frame(width: 40, height: viewport.height).contentShape(Rectangle())
                        .offset(x: viewport.width * split - 20)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("comparisonViewport")).onChanged { value in
                            split = min(1, max(0, value.location.x / max(1, viewport.width)))
                        }, including: .all)
                        .accessibilityHidden(true)
                }
            }
        }.coordinateSpace(name: "comparisonViewport").accessibilityElement(children: .ignore).accessibilityLabel(output == nil ? "图片预览" : "原图与输出滑动")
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
