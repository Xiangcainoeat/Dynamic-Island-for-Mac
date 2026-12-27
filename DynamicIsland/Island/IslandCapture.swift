// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import AppKit
import SwiftUI
import Defaults

extension Defaults.Keys {
    static let enableIslandCapture = Key<Bool>("enableIslandCapture", default: true)
}

enum IslandCaptureKind: String, CaseIterable {
    case photo = "截屏", movie = "录屏"
    var color: Color {
        self == .photo ? Color(red: 1, green: 0.82, blue: 0.48) : Color(red: 1, green: 0.52, blue: 0.49)
    }
    var icon: String { self == .photo ? "camera" : "record.circle" }
}

enum IslandCaptureDefault: String, CaseIterable {
    case last = "记住上次", photo = "截屏", movie = "录屏"
    func resolve(last: IslandCaptureKind) -> IslandCaptureKind {
        switch self {
        case .last: return last
        case .photo: return .photo
        case .movie: return .movie
        }
    }
}

enum IslandCaptureAudio: String, CaseIterable {
    case silent = "静音", system = "仅系统声音", microphone = "仅麦克风", both = "系统＋麦克风"

    var includesSystem: Bool { self == .system || self == .both }
    var includesMic: Bool { self == .microphone || self == .both }
    var icon: String {
        switch self {
        case .silent: return "speaker.slash.fill"
        case .system: return "speaker.wave.2.fill"
        case .microphone: return "mic.fill"
        case .both: return "waveform"
        }
    }
}

enum IslandCaptureAction: Equatable {
    case system([String])
    case recorder(mode: IslandCaptureMode, audio: IslandCaptureAudio)
}

enum IslandCaptureMode: String, CaseIterable {
    case area = "选取区域", full = "整个屏幕", window = "单个窗口"

    var icon: String {
        switch self {
        case .area: return "rectangle.dashed"
        case .full: return "display"
        case .window: return "macwindow"
        }
    }

    func hint(for kind: IslandCaptureKind) -> String {
        switch (kind, self) {
        case (.photo, .area): return "拖动鼠标框选范围，按 Esc 取消"
        case (.photo, .full): return "收起灵动岛后立即截取主屏幕"
        case (.photo, .window): return "点选要截取的窗口，按 Esc 取消"
        case (.movie, .area): return "选定屏幕后拖出范围，点「开始录制」确认"
        case (.movie, .full): return "在系统选择器中确认屏幕后录制，点菜单栏停止按钮保存"
        case (.movie, .window): return "仅录制选中的窗口，点菜单栏停止按钮保存"
        }
    }

    func action(for kind: IslandCaptureKind, clipboard: Bool, audio: IslandCaptureAudio = .silent) -> IslandCaptureAction {
        let output = clipboard ? "-c" : "-p"
        switch (kind, self) {
        case (.photo, .area): return .system(["-i", "-s", output, "-d"])
        case (.photo, .full): return .system(["-m", output, "-d"])
        case (.photo, .window): return .system(["-i", "-w", output, "-d"])
        case (.movie, _): return .recorder(mode: self, audio: audio)
        }
    }
}

@MainActor
final class IslandCaptureSession: ObservableObject {
    static let shared = IslandCaptureSession()
    @Published private(set) var running = false
    private var process: Process?
    private var recorder: IslandNativeRecorder?
    private init() {}

    func begin(_ action: IslandCaptureAction, saveToDesktop: Bool, viewModel: DynamicIslandViewModel) {
        guard !running else { return }
        running = true
        DynamicIslandViewCoordinator.shared.suppressHoverOpen(for: 0.8)
        viewModel.close()
        // Let the compositor remove the panel before taking the selection snapshot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) { [self] in
            switch action {
            case let .system(arguments):
                let p = Process()
                process = p
                p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = arguments
                p.standardError = FileHandle.nullDevice
                p.terminationHandler = { [weak self] result in
                    Task { @MainActor in
                        guard let self, self.process === result else { return }
                        self.finish()
                    }
                }
                do { try p.run() } catch { finish(error) }
            case let .recorder(mode, audio):
                let recorder = IslandNativeRecorder()
                self.recorder = recorder
                let folder = saveToDesktop ? URL.desktopDirectory : URL.moviesDirectory
                let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)
                    .timeZone(separator: .omitted).timeSeparator(.omitted))
                let name = "Atoll-\(stamp)-\(UUID().uuidString.prefix(5)).mov"
                recorder.present(mode: mode, audio: audio, destination: folder.appending(path: name)) { [weak self] error in
                    self?.finish(error)
                }
            }
        }
    }

    private func finish(_ error: Error? = nil) {
        process = nil
        recorder = nil
        DynamicIslandViewCoordinator.shared.suppressHoverOpen(for: 0.4)
        running = false
        if let error {
            let alert = NSAlert()
            alert.messageText = "无法完成截屏或录屏"
            alert.informativeText = error.localizedDescription + "\n也可以按 ⇧⌘5 打开系统截屏工具栏。"
            alert.runModal()
        }
    }
}

struct IslandCapture: View {
    @EnvironmentObject private var vm: DynamicIslandViewModel
    @AppStorage("local.capture.copy") private var copy = false
    @AppStorage("local.capture.desktop") private var desktop = false
    @AppStorage("local.capture.default") private var preference: IslandCaptureDefault = .last
    @AppStorage("local.capture.lastKind") private var last: IslandCaptureKind = .photo
    @AppStorage("local.capture.audio") private var audio: IslandCaptureAudio = .silent
    @State private var selection: IslandCaptureKind?
    @State private var hover: IslandCaptureMode?
    private var kind: IslandCaptureKind { selection ?? preference.resolve(last: last) }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    ForEach(IslandCaptureKind.allCases, id: \.self) { item in
                        let active = item == kind
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                selection = item
                                last = item
                            }
                        } label: {
                            Label(item.rawValue, systemImage: item.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 79, height: 25)
                                .foregroundStyle(active ? .black : .white.opacity(0.85))
                                .background(active ? item.color : .clear, in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? [.isSelected] : [])
                    }
                }
                .padding(3).background(.black.opacity(0.42), in: Capsule())
                Spacer()
                options
            }
            HStack(spacing: 10) {
                ForEach(IslandCaptureMode.allCases, id: \.self) { mode in
                    tile(mode)
                }
            }
            if kind == .movie { soundPicker }
            Text(hover?.hint(for: kind) ?? (kind == .photo
                 ? "截屏时自动隐藏灵动岛，按 Esc 取消选取"
                 : "点菜单栏红色按钮停止录制，保存至\(desktop ? "桌面" : "影片")"))
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.86))
                .lineLimit(1).minimumScaleFactor(0.78).frame(height: 15)
        }
        .foregroundStyle(.white)
        .padding(.vertical, 4)
    }

    private var soundPicker: some View {
        HStack(spacing: 3) {
            ForEach(IslandCaptureAudio.allCases, id: \.self) { sound in
                let active = sound == audio
                Button {
                    withAnimation(.easeInOut(duration: 0.12)) { audio = sound }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: sound.icon)
                        Text(sound.rawValue).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(active ? .black : .white.opacity(0.88))
                    .frame(maxWidth: .infinity, minHeight: 25)
                    .background(active ? kind.color : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
                .help(sound.includesMic ? "使用默认麦克风，首次录制时需要授权" : sound.rawValue)
            }
        }
        .padding(3)
        .background(.black.opacity(0.42), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("录屏声音")
    }

    private var options: some View {
        Menu {
            Section("默认模式") {
                Picker("默认模式", selection: $preference) {
                    ForEach(IslandCaptureDefault.allCases, id: \.self) { option in
                        Text(option.rawValue).tag(option)
                    }
                }.pickerStyle(.inline)
            }
            if kind == .photo {
                Section("截屏保存到") {
                    Picker("截屏保存位置", selection: $copy) {
                        Label("系统默认位置", systemImage: "folder").tag(false)
                        Label("剪贴板", systemImage: "doc.on.clipboard").tag(true)
                    }.pickerStyle(.inline)
                }
            } else {
                Section("录屏保存到") {
                    Picker("录屏保存位置", selection: $desktop) {
                        Label("影片", systemImage: "film").tag(false)
                        Label("桌面", systemImage: "desktopcomputer").tag(true)
                    }.pickerStyle(.inline)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "slider.horizontal.3")
                Text(kind == .photo ? (copy ? "剪贴板" : "系统默认位置") : (desktop ? "桌面" : "影片"))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 11).frame(height: 28).background(.black.opacity(0.32), in: Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("默认模式与保存位置")
    }

    private func tile(_ mode: IslandCaptureMode) -> some View {
        let hot = hover == mode
        return Button {
            IslandCaptureSession.shared.begin(mode.action(for: kind, clipboard: copy, audio: audio), saveToDesktop: desktop, viewModel: vm)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: mode.icon).font(.system(size: 20, weight: .medium))
                    .foregroundStyle(kind.color).frame(height: 26)
                Text(mode.rawValue).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 42, maxHeight: kind == .movie ? 62 : 72)
            .background(.black.opacity(hot ? 0.54 : 0.37), in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(hot ? kind.color.opacity(0.68) : .white.opacity(0.13)) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .onHover { inside in
            if inside { hover = mode } else if hover == mode { hover = nil }
        }
        .accessibilityLabel(kind.rawValue + "，" + mode.rawValue)
        .accessibilityHint(mode.hint(for: kind))
    }
}
