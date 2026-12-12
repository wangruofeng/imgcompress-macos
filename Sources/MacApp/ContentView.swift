import SwiftUI
import ImageCodecs
import AppKit
import ImageIO
import QuickLook

struct ContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var presetSelection
    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.22) }

    @State private var targeted = false
    @State private var originalPreview: URL?
    @State private var runningOutputSize = AppModel.bytes(0)
    @AppStorage("showsQualityPresets") private var showsQualityPresets = true
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                queue
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .controlBackgroundColor))
                Divider()
                ScrollView { settings }.frame(width: 292)
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .quickLookPreview($originalPreview)
        .navigationSubtitle(versionLabel)
        .toolbar {
            if #available(macOS 26, *) {
                logoToolbarItem.sharedBackgroundVisibility(.hidden)
            } else {
                logoToolbarItem
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { model.chooseImages() } label: { Label("添加图片", systemImage: "plus") }
                    .pointingHandOnHover()
                    .disabled(!model.canRemove)
                Button { model.paste() } label: { Label("粘贴图片", systemImage: "doc.on.clipboard") }
                    .pointingHandOnHover()
                    .labelStyle(.titleAndIcon).help("粘贴图片（⌘V）")
                    .disabled(!model.canRemove)
                Button { model.clear() } label: { Label("清除全部", systemImage: "trash.slash") }
                    .pointingHandOnHover()
                    .help("清除列表和本地临时文件")
                    .disabled(model.items.isEmpty || !model.canRemove)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard model.canRemove else { return false }
            model.add(urls); return true
        } isTargeted: { value in withAnimation(motion) { targeted = value } }
        .overlay {
            if targeted && model.canRemove && !model.items.isEmpty {
                RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(6).allowsHitTesting(false)
            }
        }
        .alert("无法完成操作", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("好", role: .cancel) { model.alert = nil }
        } message: { Text(model.alert ?? "") }
    }
    private var versionLabel: String {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              !version.isEmpty else { return "" }
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty else { return "v\(version)" }
        return "v\(version) (\(build))"
    }

    private var logoToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
        }
    }

    private var dropArea: some View {
        let active = targeted && model.canRemove
        return VStack(spacing: 0) {
            ZStack {
                ForEach([-1, 1], id: \.self) { side in
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.accentColor.opacity(side < 0 ? 0.18 : 0.32))
                        .frame(width: 84, height: 66)
                        .rotationEffect(.degrees(Double(side) * (active ? 21 : 13)))
                        .offset(x: CGFloat(side) * (active ? 26 : 17), y: -6)
                }
                Image(systemName: "photo.fill")
                    .resizable().scaledToFit()
                    .foregroundStyle(Color.accentColor.gradient)
                    .frame(width: 86)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .padding(4)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            }
            .scaleEffect(active && !reduceMotion ? 1.08 : 1)
            .accessibilityHidden(true)
            Text(active ? "松开以添加图片" : "将图片拖到这里")
                .font(.system(size: 22, weight: .semibold)).padding(.top, 24)
            Text("支持静态 JPEG、PNG 和 WebP")
                .foregroundStyle(.secondary).padding(.top, 7)
            HStack(spacing: 10) {
                Button { model.chooseImages() } label: {
                    Label("选择图片", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .help("选择图片（⌘O）")
                .pointingHandOnHover()
                Button { model.paste() } label: {
                    Label("粘贴  ⌘V", systemImage: "doc.on.clipboard")
                }
                .pointingHandOnHover()
            }
            .controlSize(.large).disabled(!model.canRemove).padding(.top, 24)
            if model.isImporting { ProgressView().controlSize(.small).padding(.top, 12) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.accentColor.opacity(active ? 0.09 : 0.025))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.accentColor.opacity(active ? 1 : 0.34),
                              style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 6]))
        }
        .padding(22)
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.items.isEmpty {
                dropArea
            } else {
                HStack(spacing: 12) {
                    Text("图片列表").font(.title3.weight(.semibold))
                    Text(queueSummary).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    if model.isImporting { ProgressView().controlSize(.small) }
                    else { Text("双击预览或对比").font(.callout).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 22).frame(height: 54)
                Divider()
                List(selection: $model.selection) {
                    ForEach(model.items) { item in
                        ImageRow(item: item, removable: model.canRemove,
                                 remove: { model.remove([item.id]) })
                            .tag(item.id)
                    }
                }
                .listStyle(.inset)
                // 使用固定颜色，避免强调色在列表环境中引用自身。
                .accentColor(Color(red: 0.47, green: 0.64, blue: 0.84))
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if !ids.isEmpty {
                        let count = model.items.filter { ids.contains($0.id) && $0.valid }.count
                        Button {
                            model.start(only: ids)
                        } label: {
                            Label(count > 1 ? "压缩所选 \(count) 张图片" : "压缩所选图片", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                        .disabled(!model.canStart || count == 0)

                        let exportCount = model.selectedOutputs(ids).count
                        Button {
                            Task {
                                guard let folder = model.pickExportFolder() else { return }
                                await model.exportSelected(ids, to: folder)
                            }
                        } label: {
                            Label(ids.count > 1 && exportCount > 0 ? "导出所选 \(exportCount) 张图片" : "导出所选图片",
                                  systemImage: "square.and.arrow.up")
                        }
                        .disabled(!model.canRemove || exportCount == 0)
                    }
                    if let item = previewItem(for: ids) {
                        Button(item.output == nil ? "预览原图" : "对比结果") { openPreview(item) }
                    }
                    if !ids.isEmpty, model.canRemove {
                        Divider()
                        Button("移除所选") { model.remove(ids) }
                    }
                } primaryAction: { ids in
                    if let item = previewItem(for: ids) { openPreview(item) }
                }
                .onDeleteCommand { model.remove(model.selection) }
            }
        }
    }
    private func previewItem(for ids: Set<UUID>) -> QueueItem? {
        guard ids.count == 1, let id = ids.first else { return nil }
        return model.items.first { $0.id == id }
    }

    private func openPreview(_ item: QueueItem) {
        if let output = item.output {
            model.comparisonPair = ComparisonPair(input: item.input, output: output, keptOriginal: item.keptOriginal)
            openWindow(id: "comparison")
        } else {
            originalPreview = item.input
        }
    }

    private var queueSummary: String {
        let total = "\(model.items.count) 张图片 · \(AppModel.bytes(model.inputBytes))"
        return model.selection.isEmpty ? total : total + " · 已选 \(model.selection.count) 张"
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label("压缩设置", systemImage: "slider.horizontal.3").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("输出格式").fontWeight(.medium)
                    Spacer()
                    Picker("输出格式", selection: $model.format) {
                        Text("自动（WebP 优先）").tag(OutputSelection.automatic)
                        Text("自动（源格式优先）").tag(OutputSelection.automaticSource)
                        Text("WebP").tag(OutputSelection.webp)
                        Text("JPEG").tag(OutputSelection.jpeg)
                        Text("PNG").tag(OutputSelection.png)
                    }.labelsHidden().frame(width: 172)
                }
                Text(formatHint).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.supportsFastWebP {
                Toggle(isOn: $model.fastWebP) {
                    Label("快速 WebP", systemImage: "bolt.fill")
                }
                .toggleStyle(.switch).controlSize(.small)
                .help("减少编码搜索，文件可能更大，画面细节可能变化。")
                if model.fastWebP {
                    Text("编码更快，文件可能更大，细节可能变化。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            qualitySettings
            if model.format == .webp {
                Toggle("无损编码", isOn: $model.lossless)
                    .help("保留当前解码后的 sRGB 8-bit 像素和原尺寸；不保留原始元数据。")
            }
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("最大宽度").fontWeight(.medium)
                    Spacer()
                    Picker("最大宽度", selection: $model.maxWidth) {
                        Text("原始尺寸").tag(0)
                        Text("2560 像素").tag(2560)
                        Text("1920 像素").tag(1920)
                        Text("1600 像素").tag(1600)
                        Text("1280 像素").tag(1280)
                        Text("800 像素").tag(800)
                    }.labelsHidden().frame(width: 172).disabled(model.format == .webp && model.lossless)
                }
                Text(model.format == .automaticSource ? "仅 JPEG 和 WebP 可缩小尺寸。" :
                     (model.format == .webp && model.lossless ? "此模式保留原始尺寸。" : "等比例缩小，不放大小图。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("并发任务数").fontWeight(.medium)
                    Spacer()
                    Picker("并发任务数", selection: $model.concurrentJobs) {
                        Text("自动").tag(AppModel.automaticConcurrency)
                        ForEach(AppModel.concurrencyChoices, id: \.self) { count in
                            Text("\(count) 个任务").tag(count)
                        }
                    }.labelsHidden().frame(width: 172)
                }
                Text(model.concurrentJobs == AppModel.automaticConcurrency && model.validCount > 0
                     ? "本批上限 \(model.effectiveConcurrentJobs) 个任务，实际并发受内存限制。"
                     : "实际并发受内存限制，并发过高可能更慢。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("导出位置", systemImage: "folder").fontWeight(.semibold)
                    Spacer()
                    Button("选择文件夹…") { model.chooseOutput() }
                        .pointingHandOnHover()
                }
                Text(model.outputFolder?.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") ?? "导出时选择文件夹")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle)
                Toggle("自动导出", isOn: $model.autoExport)
                    .help("压缩完成后自动保存。")
            }
            Text("重编码会转为 sRGB 8-bit 并移除元数据。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .animation(motion, value: model.format)
        .animation(motion, value: model.fastWebP)
        .animation(motion, value: model.lossless)
        .animation(motion, value: showsQualityPresets)
        .padding(18)
        .disabled(model.isRunning || model.isExporting)
    }
    private var qualitySettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("画质").fontWeight(.medium)
                    Spacer()
                    Text("\(Int(model.quality))%").contentTransition(reduceMotion ? .identity : .numericText()).monospacedDigit().fontWeight(.semibold).foregroundStyle(Color.accentColor)
                }
                Slider(value: Binding(get: { model.quality }, set: { model.quality = $0.rounded() }), in: 1...100)
                    .accessibilityLabel("画质")
                HStack {
                    Text("体积更小")
                    Spacer()
                    Text("画质更好")
                }.font(.caption).foregroundStyle(.secondary)
                if showsQualityPresets {
                    HStack(spacing: 2) {
                        qualityPreset("体积优先", value: 60)
                        qualityPreset("均衡", value: 80)
                        qualityPreset("画质优先", value: 95)
                    }
                    .padding(2)
                    .background(.quaternary, in: Capsule())
                }
            }
            .disabled(model.format == .png || (model.format == .webp && model.lossless))

            Toggle("显示画质预设", isOn: $showsQualityPresets)
        }
    }

    private func qualityPreset(_ title: String, value: Double) -> some View {
        let selected = model.quality == value
        return Button {
            withAnimation(motion) { model.quality = value }
        } label: {
            Text(title)
                .font(.caption.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background {
                    if selected {
                        Capsule().fill(Color(nsColor: .controlBackgroundColor))
                            .matchedGeometryEffect(id: "preset", in: presetSelection)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pointingHandOnHover()
        .accessibilityLabel("\(title)，画质 \(Int(value))%")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var formatHint: String {
        switch model.format {
        case .automatic: "优先转为 WebP，支持透明。无需缩小时，结果更小才转换格式。"
        case .automaticSource: "按源格式压缩。PNG 保留尺寸和透明度，按画质降低颜色精度。无需缩小时，结果未变小则保留原文件。"
        case .webp: "支持透明背景。"
        case .jpeg: "透明区域填白。"
        case .png: "支持透明背景，体积可能增大。"
        }
    }
    private var footer: some View {
        let inputBytes = model.isRunning
            ? model.batchInputBytes
            : model.completedInputBytes
        let outputBytes = model.isRunning ? 0 : model.completedOutputBytes
        let outputSize = model.isRunning ? runningOutputSize : AppModel.bytes(outputBytes)
        return HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                if model.isRunning || inputBytes > 0 {
                    HStack(spacing: 6) {
                        Text(AppModel.bytes(inputBytes))
                            .frame(minWidth: 56, alignment: .leading)
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        HStack(spacing: 3) {
                            Text(outputSize).fontWeight(.semibold)
                                .transaction { $0.animation = nil }
                            if !model.isRunning, model.batchDuration != nil {
                                let change = Double(outputBytes - inputBytes) / Double(inputBytes)
                                let percentage = abs(change).formatted(.percent.precision(.fractionLength(0...1)))
                                let arrow = change == 0 ? "=" : (change > 0 ? "↑" : "↓")
                                Text("\(arrow)\(percentage)")
                                    .foregroundStyle(.secondary)
                                    .accessibilityLabel(change == 0 ? "体积不变" : (change > 0 ? "增加 \(percentage)" : "减少 \(percentage)"))
                            }
                        }
                    }
                    .font(.callout)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                }
                if let timing = model.batchTimingText {
                    Text(timing).font(.callout).monospacedDigit()
                        .help("总耗时包含读取、排队、编码和暂存。平均每张为总耗时 ÷ 成功压缩的图片数。")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    if model.lastBatchFolder != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .imageScale(.large)
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityHidden(true)
                    }
                    Text(model.summary)
                        .font(.callout)
                        .foregroundStyle(model.lastBatchFolder == nil ? Color.secondary : Color.primary)
                        .multilineTextAlignment(.center)
                }
                .animation(motion, value: model.lastBatchFolder)
                if model.isExporting {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("正在导出")
                } else if model.isRunning {
                    let completed = model.doneCount
                    ProgressView(value: Double(completed), total: Double(max(model.batchCount, 1)))
                        .frame(maxWidth: 180)
                        .animation(reduceMotion ? nil : .linear(duration: 0.12), value: completed)
                        .accessibilityLabel("已完成 \(completed) / \(model.batchCount) 张")
                }
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 10) {
                if let folder = model.lastBatchFolder {
                    Button {
                        if !NSWorkspace.shared.open(folder) {
                            model.alert = "无法打开导出文件夹，请检查它是否已移动或删除。"
                        }
                    } label: {
                        Label("查看作品", systemImage: "folder")
                    }
                    .help("在 Finder 中打开本次导出的文件夹")
                    .pointingHandOnHover()
                }
                if model.lastBatchFolder == nil || model.canExport {
                    Button(model.isExporting ? "导出中…" : "导出") {
                        Task { await model.exportResults() }
                    }
                    .pointingHandOnHover()
                    .disabled(!model.canExport)
                }
                if model.isRunning {
                    Button(model.isCancelling ? "停止中…" : "停止") { model.cancel() }
                        .pointingHandOnHover()
                        .disabled(model.isCancelling)
                } else {
                    Button(model.canStart && model.pendingCount == 0 ? "重新压缩" : "压缩") { model.start() }
                        .buttonStyle(.borderedProminent)
                        .pointingHandOnHover()
                        .keyboardShortcut(.return, modifiers: .command).disabled(!model.canStart)
                }
            }
            .controlSize(.large)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(.horizontal, 24).padding(.vertical, 10).frame(minHeight: 56)
            .task(id: model.isRunning) {
                guard model.isRunning else {
                    runningOutputSize = AppModel.bytes(0)
                    return
                }
                while model.isRunning && !Task.isCancelled {
                    let size = AppModel.bytes(model.batchOutputBytes)
                    if runningOutputSize != size { runningOutputSize = size }
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
    }
}

private struct ImageRow: View {
    let item: QueueItem
    let removable: Bool
    let remove: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            content
            if item.state == .done, let output = item.output {
                Button { NSWorkspace.shared.activateFileViewerSelecting([output]) } label: {
                    Image(systemName: "folder").frame(width: 28, height: 62).contentShape(Rectangle())
                }.buttonStyle(.borderless)
                    .help("在 Finder 中显示结果")
                    .pointingHandOnHover()
                    .accessibilityLabel("定位 \(item.input.lastPathComponent)")
            }
            if removable {
                Button(action: remove) {
                    Image(systemName: "xmark").frame(width: 28, height: 62).contentShape(Rectangle())
                }.buttonStyle(.borderless).foregroundStyle(.secondary).help("从列表移除")
                    .pointingHandOnHover()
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
