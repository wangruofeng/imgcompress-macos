import SwiftUI
import ImageCodecs
import AppKit
import ImageIO

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var targeted = false
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                queue
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                ScrollView { settings }.frame(width: 270)
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.chooseImages() } label: { Label("添加图片", systemImage: "plus") }
                    .disabled(model.isRunning || model.isImporting)
                Button { model.paste() } label: { Label("粘贴图片", systemImage: "doc.on.clipboard") }
                    .labelStyle(.titleAndIcon).help("从剪贴板添加图片（⌘V）")
                    .disabled(model.isRunning || model.isImporting)
                Button { model.clear() } label: { Label("清空", systemImage: "trash") }
                    .disabled(model.items.isEmpty || model.isRunning || model.isImporting)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.isRunning && !model.isImporting else { return false }
            model.add(urls); return true
        } isTargeted: { targeted = $0 }
        .overlay {
            if targeted && !model.isRunning {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8]))
                    .padding(10).allowsHitTesting(false)
            }
        }
        .alert("无法完成操作", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("好", role: .cancel) { model.alert = nil }
        } message: { Text(model.alert ?? "") }
    }
    private var queue: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("图片轻一点，工作快一点。").font(.system(size: 23, weight: .semibold))
                    Text(model.items.isEmpty ? "添加图片，调整设置，一次保存。" : "\(model.items.count) 张图片 · \(AppModel.bytes(model.inputBytes))")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.isImporting { ProgressView().controlSize(.small) }
            }.padding(24)
            if model.items.isEmpty {
                Spacer()
                VStack(spacing: 16) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 48, weight: .light)).foregroundStyle(.secondary)
                    Text("将图片拖到这里").font(.title2.weight(.medium))
                    Text("支持静态 JPEG、PNG 和 WebP").foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        Button("选择图片…") { model.chooseImages() }
                            .keyboardShortcut("o", modifiers: .command)
                        Button("粘贴图片") { model.paste() }
                    }.controlSize(.large).disabled(model.isImporting)
                    Text("也可以按 ⌘V 粘贴图片").font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
                Spacer()
                Text("离线处理 · 不上传图片 · 不覆盖原文件")
                    .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.bottom, 28)
            } else {
                List {
                    ForEach(model.items) { item in
                        ImageRow(item: item, removable: !model.isRunning, remove: { model.remove(item.id) }, compare: {
                            if let output = item.output {
                                model.comparisonPair = ComparisonPair(input: item.input, output: output, keptOriginal: item.keptOriginal)
                                openWindow(id: "comparison")
                            }
                        })
                    }
                }.listStyle(.inset)
            }
        }
    }
    private var settings: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("压缩设置").font(.headline)
            VStack(alignment: .leading, spacing: 10) {
                Text("输出格式").font(.subheadline.weight(.medium))
                Picker("输出格式", selection: $model.format) {
                    Text("自动（WebP 优先）").tag(OutputSelection.automatic)
                    Text("WebP").tag(OutputSelection.webp)
                    Text("JPEG").tag(OutputSelection.jpeg)
                    Text("PNG").tag(OutputSelection.png)
                }.labelsHidden()
                Text(formatHint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack { Text("画质"); Spacer(); Text("\(Int(model.quality))").monospacedDigit().foregroundStyle(.secondary) }
                Slider(value: Binding(get: { model.quality }, set: { model.quality = $0.rounded() }), in: 1...100).accessibilityLabel("画质")
                    .disabled(model.format == .png || (model.format == .webp && model.lossless))
            }
            if model.format == .automatic {
                Text("WebP 支持透明背景；画质控制颜色压缩。无需缩小时，结果不比原图小则保留原文件。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.format == .webp {
                Toggle("无损编码", isOn: $model.lossless)
                    .help("保留当前解码后的 sRGB 8-bit 像素和原尺寸；不保留原始元数据。")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("最大宽度").font(.subheadline.weight(.medium))
                Picker("最大宽度", selection: $model.maxWidth) {
                    Text("原始尺寸").tag(0)
                    Text("2560 像素").tag(2560)
                    Text("1920 像素").tag(1920)
                    Text("1600 像素").tag(1600)
                    Text("1280 像素").tag(1280)
                    Text("800 像素").tag(800)
                }.labelsHidden().disabled(model.format == .webp && model.lossless)
                Text(model.format == .webp && model.lossless ? "无损模式始终保留原始尺寸。" : "等比例缩小，不放大小图。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("并发任务数").font(.subheadline.weight(.medium))
                Picker("并发任务数", selection: $model.concurrentJobs) {
                    ForEach(AppModel.concurrencyChoices, id: \.self) { count in
                        Text("\(count) 个任务" + (count == 2 ? "（默认）" : "")).tag(count)
                    }
                }.labelsHidden()
                Text("同时压缩的图片数，受可用内存预算限制。数值越大不一定越快。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Text("保存位置").font(.subheadline.weight(.medium))
                Text(model.outputFolder?.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "开始时选择文件夹")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle)
                Button("选择文件夹…") { model.chooseOutput() }
                Text("每次创建独立结果文件夹。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text("重新编码统一为 sRGB 8-bit 并移除元数据；自动模式保留原文件时也保留其元数据。暂不支持动画、AVIF 和 SVG。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .disabled(model.isRunning)
    }
    private var formatHint: String {
        switch model.format {
        case .automatic: "所有图片优先转为 WebP，透明图片也适用；结果未变小时保留原格式。"
        case .webp: "适合网页图片，支持透明背景。"
        case .jpeg: "适合照片，透明区域将填充白色。"
        case .png: "适合透明图片；文件不一定会变小。"
        }
    }
    private var footer: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                if model.completedInputBytes > 0 {
                    HStack(spacing: 8) {
                        Text(AppModel.bytes(model.completedInputBytes))
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        Text(AppModel.bytes(model.completedOutputBytes)).fontWeight(.semibold)
                    }.monospacedDigit()
                }
                Text(model.summary).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                if let timing = model.batchTimingText {
                    Text(timing).font(.callout).monospacedDigit()
                        .help("整批处理的实际耗时，包含读取、排队、编码和保存；不含导入和选择文件夹时间。")
                }
                if model.isRunning {
                    ProgressView(value: Double(model.doneCount), total: Double(max(model.validCount, 1)))
                        .frame(maxWidth: 300)
                        .accessibilityLabel("已完成 \(model.doneCount) / \(model.validCount) 张")
                }
            }
            Spacer(minLength: 10)
            if model.lastBatchFolder != nil {
                Button("打开结果") { model.revealResults() }.disabled(model.isRunning)
            }
            if model.isRunning {
                Button(model.isCancelling ? "正在停止…" : "停止") { model.cancel() }
                    .disabled(model.isCancelling).controlSize(.large)
            } else {
                Button("开始处理") { model.start() }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .keyboardShortcut(.return, modifiers: .command).disabled(!model.canStart)
            }
        }.padding(.horizontal, 24).padding(.vertical, 18).frame(minHeight: 80)
    }
}

private struct ImageRow: View {
    let item: QueueItem
    let removable: Bool
    let remove: () -> Void
    let compare: () -> Void
    private var canCompare: Bool { item.state == .done && item.output != nil }
    var body: some View {
        HStack(spacing: 0) {
            if canCompare {
                Button(action: compare) { content }
                    .buttonStyle(.plain)
                    .help("点击此行对比原图与压缩结果")
                    .accessibilityLabel("对比 \(item.input.lastPathComponent)")
            } else {
                content
            }
            if item.output != nil {
                Button { if let file = item.output { NSWorkspace.shared.activateFileViewerSelecting([file]) } } label: {
                    Image(systemName: "folder").frame(width: 28, height: 62).contentShape(Rectangle())
                }.buttonStyle(.borderless).help("在 Finder 中显示")
                    .accessibilityLabel("定位 \(item.input.lastPathComponent)")
            }
            if removable {
                Button(action: remove) {
                    Image(systemName: "xmark").frame(width: 28, height: 62).contentShape(Rectangle())
                }.buttonStyle(.borderless).foregroundStyle(.secondary).help("移除此图片")
                    .accessibilityLabel("移除 \(item.input.lastPathComponent)")
            }
        }.accessibilityElement(children: .contain)
    }
    private var content: some View {
        HStack(spacing: 12) {
            Thumbnail(url: item.input).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 5) {
                Text(item.input.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                if item.state == .failed {
                    Text(item.message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("\(item.inputFormat?.rawValue.uppercased() ?? "") · \(item.dimensions) · \(AppModel.bytes(item.bytes))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let output = item.outputBytes {
                VStack(alignment: .trailing, spacing: 5) {
                    Text("\(item.resultFormat?.rawValue.uppercased() ?? "") · \(AppModel.bytes(output))").monospacedDigit()
                    let change = item.bytes > 0 ? (Double(output) / Double(item.bytes) - 1) * 100 : 0
                    Text(item.keptOriginal ? "保留原文件" : (change <= 0 ? "减少 \(Int(-change))%" : "增加 \(Int(change))%"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if canCompare { Text("对比").foregroundStyle(Color.accentColor) }
            } else if item.state == .processing {
                ProgressView().controlSize(.small)
                Text(item.message).font(.caption).foregroundStyle(.secondary)
            } else if item.state != .failed {
                Text(item.message).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 7).padding(.trailing, 12)
        .contentShape(Rectangle())
    }
}

private struct Thumbnail: View {
    let url: URL
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: "photo").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }.background(Color(nsColor: .controlBackgroundColor))
        .task(id: url) {
            let data = await Task.detached(priority: .utility) { Self.load(url) }.value
            if !Task.isCancelled, let data { image = NSImage(data: data) }
        }
    }
    private nonisolated static func load(_ url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 96
              ] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
