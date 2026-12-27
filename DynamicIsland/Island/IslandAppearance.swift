// Modified for Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. See NOTICE.
import SwiftUI
import AppKit
import Defaults
import ImageIO
import UniformTypeIdentifiers

extension Defaults.Keys {
    static let islandTint = Key<Color>("islandTint", default: Color(red: 0.04, green: 0.20, blue: 0.18))
}

private enum IslandTheme: String, CaseIterable {
    case blossom = "杏花", ink = "墨黑", lagoon = "深海", sky = "暮蓝", berry = "紫夜", custom = "自选色", photo = "图片"
    var tones: [Color] {
        switch self {
        case .ink: return [.black, .black]
        case .blossom: return [Color(red: 0.06, green: 0.19, blue: 0.35), Color(red: 0.03, green: 0.08, blue: 0.17)]
        case .lagoon: return [Color(red: 0.04, green: 0.21, blue: 0.21), Color(red: 0.01, green: 0.045, blue: 0.07)]
        case .sky: return [Color(red: 0.16, green: 0.27, blue: 0.46), Color(red: 0.035, green: 0.05, blue: 0.14)]
        case .berry: return [Color(red: 0.30, green: 0.15, blue: 0.34), Color(red: 0.08, green: 0.04, blue: 0.14)]
        default: return [.black, .black]
        }
    }
}

@MainActor private final class IslandPicture: ObservableObject {
    static let shared = IslandPicture()
    let blossom: NSImage? = Bundle.main.url(forResource: "AlmondBlossom", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))
    private let file = URL.applicationSupportDirectory.appending(path: "DynamicIslandForMac/Backdrop.png")
    @Published var image: NSImage?
    init() { image = NSImage(contentsOf: file) }
    func choose() throws -> Bool {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.image]
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return false }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 2000] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        image = NSImage(cgImage: cg, size: .zero)
        return true
    }
    func remove() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        image = nil
    }
}

struct IslandBackdrop: View {
    @AppStorage("islandTheme") private var theme: IslandTheme = .blossom
    @AppStorage("islandOpacity") private var opacity = 0.96
    @AppStorage("islandShade") private var shade = 0.52
    @Default(.islandTint) private var tint
    @ObservedObject private var picture = IslandPicture.shared
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                LinearGradient(colors: theme.tones, startPoint: .topLeading, endPoint: .bottomTrailing)
                if theme == .custom { tint.overlay(.black.opacity(shade)) }
                if theme == .photo || theme == .blossom,
                   let image = theme == .photo ? picture.image : picture.blossom {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .overlay(Color(red: 0.008, green: 0.028, blue: 0.068).opacity(shade))
                        .overlay {
                            if theme == .blossom {
                                LinearGradient(colors: [.black.opacity(0.32), .clear, .black.opacity(0.16)],
                                               startPoint: .top, endPoint: .bottom)
                            }
                        }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped().compositingGroup().opacity(opacity)
        }
        .allowsHitTesting(false)
    }
}

struct IslandAppearanceSettings: View {
    @AppStorage("islandTheme") private var theme: IslandTheme = .blossom
    @AppStorage("islandOpacity") private var opacity = 0.96
    @AppStorage("islandShade") private var shade = 0.52
    @Default(.islandTint) private var tint
    @ObservedObject private var picture = IslandPicture.shared
    @State private var failed = false
    var body: some View {
        Section {
            IslandBackdrop().frame(height: 66).clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay {
                    HStack(spacing: 12) {
                        Image(systemName: "translate").foregroundStyle(.mint)
                        Text("翻译与朗读").font(.headline)
                        Spacer()
                        Image(systemName: "cloud.sun.fill").symbolRenderingMode(.multicolor)
                        Text(theme.rawValue)
                    }.padding(.horizontal, 20).foregroundStyle(.white)
                }
            Picker("主题", selection: $theme) {
                ForEach(IslandTheme.allCases, id: \.self) { choice in Text(choice.rawValue).tag(choice) }
            }.pickerStyle(.segmented)
            if theme == .custom { ColorPicker("背景颜色", selection: $tint, supportsOpacity: false) }
            if theme == .photo {
                HStack {
                    Button("选择本地图片…") { do { _ = try picture.choose() } catch { failed = true } }
                    if picture.image != nil {
                        Button("移除背景") {
                            do { try picture.remove(); theme = .ink } catch { failed = true }
                        }
                    }
                }.alert("无法处理这张图片，请检查文件或选择其他图片。", isPresented: $failed) {}
            }
            if theme == .custom || theme == .photo || theme == .blossom {
                slider("背景压暗", $shade, 0...0.9)
            }
            slider("背景透明度", Binding(get: { 1 - opacity }, set: { opacity = 1 - $0 }), 0...0.95)
            Button("恢复默认外观") { theme = .blossom; opacity = 0.96; shade = 0.52; Defaults.reset(.islandTint) }
        } header: { Text("灵动岛外观") }
    }
    private func slider(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(name)
            Slider(value: value, in: range)
            Text(value.wrappedValue, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 44)
        }
    }
}

struct IslandToolSettings: View {
    @Default(.enableMinimalisticUI) private var minimal
    var body: some View {
        Section {
            Defaults.Toggle(key: .enableIslandTranslate) { Label("中英翻译与朗读", systemImage: "translate") }
            Defaults.Toggle(key: .enableClipboardManager) { Label("剪贴板", systemImage: "doc.on.clipboard") }
            Defaults.Toggle(key: .enableIslandWeather) { Label("天气", systemImage: "cloud.sun") }
            Defaults.Toggle(key: .showCalendar) { Label("日历", systemImage: "calendar") }
            Defaults.Toggle(key: .enableLLMUsageFeature) { Label("用量", systemImage: "chart.bar.doc.horizontal") }
            Defaults.Toggle(key: .enableIslandCapture) { Label("截屏与录屏", systemImage: "camera.viewfinder") }
            Defaults.Toggle(key: .enableStatsFeature) { Label("系统监控", systemImage: "chart.xyaxis.line") }
            Defaults.Toggle(key: .enableTerminalFeature) { Label("终端", systemImage: "terminal") }
            Defaults.Toggle(key: .dynamicShelf) { Label("文件投放", systemImage: "tray") }
            Defaults.Toggle(key: .enableTimerFeature) { Label("倒计时", systemImage: "timer") }
            Defaults.Toggle(key: .enableColorPickerFeature) { Label("取色器", systemImage: "eyedropper") }
        } header: { Text("灵动岛工具") } footer: {
            Text(minimal ? "请在下方关闭极简模式以显示工具栏。" : "剪贴板仅记录开启后的内容，退出应用时清空。")
        }
    }
}

extension View {
    func islandToolStyle() -> some View {
        self.padding(.horizontal, 8).padding(.bottom, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(\.colorScheme, .dark)
    }
}
