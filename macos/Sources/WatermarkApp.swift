import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WatermarkModel: ObservableObject {
    @Published var photos: [URL] = []
    @Published var selection: URL?
    @Published var options = WatermarkOptions()
    @Published var preview: NSImage?
    @Published var previewLoading = false
    @Published var summary = ""
    @Published var destination: URL?
    @Published var exporting = false
    @Published var importing = false
    @Published var completed = 0
    @Published var status = "添加照片，开始制作水印"
    @Published var errors: [String] = []
    @Published var showingErrors = false
    @Published var dragTarget = false
    private var previewTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var importCount = 0

    func choosePhotos() {
        let panel = NSOpenPanel()
        panel.title = "添加 JPEG 照片或文件夹"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.jpeg, .folder]
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func add(_ urls: [URL]) {
        guard !exporting else { return }
        importCount += 1
        importing = true
        Task {
            let found = await Task.detached { WatermarkEngine.discover(urls) }.value
            photos = Array(Set(photos + found)).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            if selection == nil { selection = photos.first }
            importCount -= 1
            importing = importCount > 0
            status = found.isEmpty ? "未找到 JPEG 照片（自动跳过已加水印的文件）" : "已添加 \(photos.count) 张照片"
        }
    }

    func chooseDestination() {
        let panel = NSOpenPanel()
        panel.title = "选择导出文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK { destination = panel.url }
    }

    func chooseSignature() {
        let panel = NSOpenPanel()
        panel.title = "选择签名图片（推荐透明 PNG）"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK { options.signature = panel.url }
    }

    func refreshPreview() {
        previewTask?.cancel()
        preview = nil
        summary = ""
        guard let selection else { previewLoading = false; return }
        previewLoading = true
        let settings = options
        previewTask = Task {
            do {
                try await Task.sleep(nanoseconds: 180_000_000)
                let worker = Task.detached { try WatermarkEngine.render(selection, options: settings, maxDimension: 1600) }
                let rendered = try await worker.value
                guard !Task.isCancelled else { return }
                preview = NSImage(cgImage: rendered.image, size: .zero)
                summary = rendered.summary.isEmpty ? "此照片没有可显示的 EXIF 参数" : rendered.summary
                previewLoading = false
            } catch {
                guard !Task.isCancelled else { return }
                summary = error.localizedDescription
                previewLoading = false
            }
        }
    }

    func exportAll() {
        guard !exporting, !importing, !photos.isEmpty else { return }
        if destination == nil { chooseDestination() }
        guard let destination else { return }
        let inputs = photos
        let settings = options
        exporting = true
        completed = 0
        errors = []
        status = "正在导出…"
        exportTask = Task.detached { [weak self] in
            var successes = 0
            var failures: [String] = []
            for (index, input) in inputs.enumerated() {
                if Task.isCancelled { break }
                do {
                    _ = try autoreleasepool { try WatermarkEngine.export(input, directory: destination, options: settings) }
                    successes += 1
                } catch { failures.append("\(input.lastPathComponent)：\(error.localizedDescription)") }
                await MainActor.run { [weak self] in
                    self?.completed = index + 1
                    self?.status = "正在导出 \(index + 1) / \(inputs.count) · \(input.lastPathComponent)"
                }
            }
            let cancelled = Task.isCancelled
            let successCount = successes
            let finalErrors = failures
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.exporting = false
                self.errors = finalErrors
                self.status = "\(cancelled ? "已停止" : "导出完成")：成功 \(successCount) 张" + (finalErrors.isEmpty ? "" : "，失败 \(finalErrors.count) 张")
                self.exportTask = nil
            }
        }
    }

    func cancelExport() {
        exportTask?.cancel()
        status = "正在停止，将完成当前照片…"
    }
}

@main
struct WatermarkApp: App {
    @StateObject private var model = WatermarkModel()
    init() { WatermarkEngine.registerFont() }

    var body: some Scene {
        Window("EXIF Watermark", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 1000, minHeight: 680)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("添加照片…") { model.choosePhotos() }
                    .keyboardShortcut("o").disabled(model.exporting)
                Button("导出全部…") { model.exportAll() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.exporting || model.importing || model.photos.isEmpty)
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: WatermarkModel

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                library
                    .frame(minWidth: 180, idealWidth: 240, maxWidth: 480)
                HStack(spacing: 0) {
                    preview.frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    settings.frame(width: 290)
                }
            }
            Divider()
            footer
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Label("EXIF Watermark", systemImage: "camera.aperture").font(.headline)
            }
            ToolbarItem {
                Button(action: model.choosePhotos) { Label("添加照片", systemImage: "plus") }
                    .disabled(model.exporting)
            }
        }
        .onChange(of: model.selection) { _ in model.refreshPreview() }
        .onChange(of: model.options) { _ in model.refreshPreview() }
        .onDrop(of: [UTType.fileURL], isTargeted: $model.dragTarget) { providers in
            guard !model.exporting else { return false }
            for provider in providers {
                _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                    Task { @MainActor in model.add([url]) }
                }
            }
            return true
        }
        .overlay {
            if model.dragTarget { RoundedRectangle(cornerRadius: 12).stroke(Color.accentColor, lineWidth: 3).padding(5).allowsHitTesting(false) }
        }
        .sheet(isPresented: $model.showingErrors) {
            VStack(alignment: .leading, spacing: 16) {
                Text("导出详情").font(.title2.bold())
                ScrollView { Text(model.errors.joined(separator: "\n\n")).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                Button("完成") { model.showingErrors = false }.keyboardShortcut(.defaultAction)
            }.padding(24).frame(width: 560, height: 360)
        }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("照片").font(.headline)
                Spacer()
                Text("\(model.photos.count)").foregroundStyle(.secondary).monospacedDigit()
                if model.importing { ProgressView().controlSize(.small) }
            }.padding(16)
            if model.photos.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "photo.on.rectangle.angled").font(.largeTitle).foregroundStyle(.secondary)
                    Text("拖入照片或文件夹").font(.callout)
                    Text("支持 JPG / JPEG\n自动包含子文件夹").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("选择照片…", action: model.choosePhotos)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $model.selection) {
                    ForEach(model.photos, id: \.self) { url in
                        PhotoThumbnailRow(url: url)
                            .padding(.vertical, 6)
                            .tag(url)
                            .help(url.path)
                    }
                }.listStyle(.sidebar)
                HStack {
                    Button("移除") {
                        model.photos.removeAll { $0 == model.selection }
                        model.selection = model.photos.first
                    }.disabled(model.selection == nil)
                    Spacer()
                    Button("清空") { model.photos = []; model.selection = nil }
                }.buttonStyle(.borderless).padding(14).disabled(model.exporting)
            }
        }
    }

    private var preview: some View {
        VStack(spacing: 18) {
            HStack {
                Text("效果预览").font(.headline)
                Spacer()
                Text(model.options.style.rawValue).font(.caption).foregroundStyle(.secondary)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.2))
                if let image = model.preview {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(18)
                } else if model.previewLoading {
                    ProgressView("正在生成预览…")
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "camera.viewfinder").font(.system(size: 54, weight: .ultraLight))
                        Text(model.selection == nil ? "让每张照片留下你的印记" : "无法生成预览").font(.title3)
                        Text(model.selection == nil ? "添加照片后，即可调整水印并查看效果" : model.summary)
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding(30)
                }
            }
            VStack(spacing: 6) {
                Text(model.selection?.lastPathComponent ?? "EXIF WATERMARK").font(.callout.weight(.medium))
                Text(model.summary.isEmpty ? "全分辨率导出 · 保留 EXIF 与拍摄时间" : model.summary)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            }.frame(height: 54)
        }.padding(24)
    }

    private var settings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("水印设置").font(.headline)
                Picker("样式", selection: $model.options.style) {
                    ForEach(WatermarkStyle.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Toggle("显示相机与曝光参数", isOn: $model.options.showExif)
                if model.options.style == .embed {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("签名").font(.subheadline.bold())
                        HStack {
                            Text(model.options.signature?.lastPathComponent ?? "内置签名").lineLimit(1).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("更换…", action: model.chooseSignature)
                        }
                        if model.options.signature != nil { Button("恢复内置签名") { model.options.signature = nil }.buttonStyle(.link) }
                        Toggle("居中排列", isOn: $model.options.center)
                        ratioSlider("签名尺寸", value: $model.options.size, range: 0.03...0.4)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 14) {
                        Text("边距 · 相对于照片宽度").font(.subheadline.bold())
                        if !model.options.center {
                            ratioSlider("签名左边距", value: $model.options.signatureLeft)
                            ratioSlider("签名底边距", value: $model.options.signatureBottom)
                        }
                        if model.options.showExif {
                            if !model.options.center { ratioSlider("参数右边距", value: $model.options.exifRight) }
                            ratioSlider("参数底边距", value: $model.options.exifBottom)
                        }
                    }
                } else {
                    Text("自动使用 Sony / Hasselblad 品牌模板；其他相机使用简洁白色信息栏。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                ratioSlider("JPEG 质量", value: $model.options.quality, range: 0.6...1)
                Button("恢复默认设置") { model.options = WatermarkOptions() }.buttonStyle(.link)
            }.padding(20)
        }.disabled(model.exporting)
    }

    private func ratioSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double> = 0...0.2) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 0.01).accessibilityLabel(title)
        }
    }

    private var footer: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.status).font(.callout).lineLimit(1)
                if model.exporting {
                    ProgressView(value: Double(model.completed), total: Double(max(1, model.photos.count))).frame(width: 260)
                } else {
                    Button { model.chooseDestination() } label: {
                        Label(model.destination?.path ?? "选择导出文件夹 · 原照片保持不变", systemImage: "folder")
                            .font(.caption).lineLimit(1).truncationMode(.middle)
                    }.buttonStyle(.link)
                }
            }
            Spacer(minLength: 8)
            if !model.errors.isEmpty { Button("查看失败详情") { model.showingErrors = true } }
            if model.exporting {
                Button("停止", action: model.cancelExport)
            } else {
                if let destination = model.destination {
                    Button { NSWorkspace.shared.open(destination) } label: { Image(systemName: "folder.badge.gearshape") }.help("在 Finder 中打开输出文件夹")
                }
                Button(action: model.exportAll) { Label("导出全部\(model.photos.isEmpty ? "" : "（\(model.photos.count)）")", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(model.photos.isEmpty || model.importing)
            }
        }.padding(.horizontal, 20).padding(.vertical, 14)
    }
}
