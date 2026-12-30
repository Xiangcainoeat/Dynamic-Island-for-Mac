// Modified for Dynamic Island for Mac, 2026-12-28. See NOTICE.
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The card can be torn down while the picker is open. Keep choices alive
/// across remounts, scoped to the selected QQ track and this app session.
@MainActor private final class IslandLocalLyrics: ObservableObject {
    static let shared = IslandLocalLyrics()

    struct Track: Hashable {
        let title: String
        let artist: String
        let album: String
    }

    @Published private(set) var selections: [Track: [LyricLine]] = [:]
    @Published private(set) var failed: Track?
    @Published private(set) var choosing = false
    @Published private(set) var reading = false
    private var picker: NSOpenPanel?
    private var order: [Track] = []

    func toggle(for track: Track) {
        if let picker {
            bringForward(picker)
            return
        }
        guard !reading else { return }
        failed = nil
        if selections.removeValue(forKey: track) != nil {
            order.removeAll { $0 == track }
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["lrc", "elrc", "alrc", "qrc", "txt"].compactMap { UTType(filenameExtension: $0) }
        panel.title = "选择本地逐字歌词"
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.level = .floating
        panel.canChooseDirectories = false
        panel.message = "为「\(track.title)」选择带字词时间的增强 LRC 或明文 QRC（UTF-8，最多 1 MB）。仅本次运行有效。"
        panel.prompt = "使用歌词"
        picker = panel
        choosing = true
        NSApp.activate()
        panel.begin { [weak self, weak panel] response in
            guard let self, let panel, self.picker === panel else { return }
            self.picker = nil
            self.choosing = false
            guard response == .OK, let url = panel.url else { return }
            self.reading = true
            Task { @MainActor in
                defer { self.reading = false }
                let lines = await Task.detached(priority: .userInitiated) {
                    IslandLyricTimeline.readTimedFile(at: url)
                }.value
                guard let lines else { self.failed = track; return }
                if self.order.count >= 8 { self.selections.removeValue(forKey: self.order.removeFirst()) }
                self.order.append(track)
                self.selections[track] = lines
            }
        }
        // The island is a nonactivating panel. Wait until the native file
        // chooser has started before requesting focus on the current Space.
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, self.picker === panel else { return }
            self.bringForward(panel)
        }
    }

    private func bringForward(_ panel: NSOpenPanel) {
        NSApp.activate()
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }
}

struct IslandLyrics: View {
    @ObservedObject var player = MusicManager.shared
    @ObservedObject private var local = IslandLocalLyrics.shared

    private var localTrack: IslandLocalLyrics.Track? {
        guard player.isQQMusicActive, player.hasActiveSession, !player.songTitle.isEmpty else { return nil }
        return .init(title: player.songTitle, artist: player.artistName, album: player.album)
    }

    var body: some View {
        let track = localTrack
        let selected = track.flatMap { local.selections[$0] }
        let lines = selected ?? player.syncedLyrics
        let timed = lines.count > 1 || lines.first?.cues?.isEmpty == false
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "waveform").foregroundStyle(.mint)
                if player.isQQMusicActive {
                    Text("QQ 音乐").foregroundStyle(.mint).fixedSize()
                }
                Text(player.displayedSongTitle).lineLimit(1).foregroundStyle(.white.opacity(0.82))
                    .help(player.displayedSongTitle)
                Spacer(minLength: 0)
                if let track { lyricFileButton(track, active: selected != nil) }
                if timed { calibration }
                if !player.isQQMusicActive { playbackControls }
            }.font(.system(size: 12, weight: .medium))
            Group {
                if lines.isEmpty {
                    HStack {
                        if player.currentLyrics == "正在加载歌词…" {
                            ProgressView().controlSize(.small)
                            Text("正在匹配歌词…")
                        } else if player.songTitle.isEmpty || !player.hasActiveSession {
                            Text("请先在 QQ 音乐中播放歌曲")
                        } else {
                            Text("暂无匹配歌词")
                            Button("重试") { player.fetchLyrics() }.foregroundStyle(.mint)
                        }
                    }.foregroundStyle(.white.opacity(0.68))
                } else if !timed {
                    ScrollView {
                        Text(lines[0].text).font(.system(size: 15, weight: .medium))
                            .lineSpacing(6).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 24, paused: !player.isPlaying)) { context in
                        let time = player.lyricPlaybackPosition(at: context.date)
                        timedLines(lines, at: time)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            if player.isQQMusicActive {
                playbackControls
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(.black.opacity(0.35), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .buttonStyle(.plain).foregroundStyle(.white)
        .onAppear {
            player.syncLyricsToPlayback()
            if player.isQQMusicActive { player.forceUpdate() }
        }
    }

    private func lyricFileButton(_ track: IslandLocalLyrics.Track, active: Bool) -> some View {
        let failed = local.failed == track
        let label = local.choosing ? "重新显示歌词文件选择窗口"
            : local.reading ? "正在读取本地歌词"
            : active ? "已使用本地逐字歌词，点击恢复自动匹配"
            : failed ? "未读到有效字词时间，点击重新选择增强 LRC 或明文 QRC"
            : "选择本地逐字歌词（增强 LRC 或明文 QRC）"
        let title = local.choosing ? "选文件" : local.reading ? "读取中" : active ? "已导入" : failed ? "重选" : "导入"
        let symbol = local.choosing ? "folder" : active ? "text.badge.checkmark" : failed ? "exclamationmark.triangle" : "text.badge.plus"
        return Button { local.toggle(for: track) } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                Text(title)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(active || local.choosing ? Color.mint : failed ? .orange : .white)
            .padding(.horizontal, 8).frame(minWidth: 60, minHeight: 24)
            .background(.white.opacity(0.12), in: Capsule())
            .contentShape(Rectangle())
        }
        .fixedSize().disabled(local.reading).help(label).accessibilityLabel(label)
    }

    private var playbackControls: some View {
        HStack(spacing: 14) {
            if player.isQQMusicActive {
                transportButton("shuffle", player.shuffleDescription, active: player.isShuffled) { player.toggleShuffle() }
                transportButton("backward.fill", "上一首") { player.previousTrack() }
            }
            transportButton(player.isPlaying ? "pause.fill" : "play.fill", player.isPlaying ? "暂停" : "播放") {
                player.togglePlay()
            }
            if player.isQQMusicActive {
                transportButton("forward.fill", "下一首") { player.nextTrack() }
                transportButton(player.repeatMode == .one ? "repeat.1" : "repeat",
                                player.repeatDescription, active: player.repeatMode != .off) { player.toggleRepeat() }
            }
        }
        .fixedSize()
    }

    private func transportButton(_ symbol: String, _ label: String, active: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(active ? Color.mint : .white)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 28, height: 25)
                .background(active ? Color.mint.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private var calibration: some View {
        HStack(spacing: 0) {
            Button { player.setLyricOffset(player.lyricOffset - 0.2) } label: {
                Image(systemName: "minus").frame(width: 23, height: 22).contentShape(Rectangle())
            }.help("歌词慢 0.2 秒")
            Button { player.setLyricOffset(0) } label: {
                Text(player.lyricOffset == 0 ? "校准" : String(format: "%+.1fs", player.lyricOffset))
                    .monospacedDigit().frame(minWidth: 36, minHeight: 22)
                    .foregroundStyle(player.lyricOffset == 0 ? Color.white.opacity(0.8) : .mint)
            }.help("重置本曲的歌词时间偏移")
            Button { player.setLyricOffset(player.lyricOffset + 0.2) } label: {
                Image(systemName: "plus").frame(width: 23, height: 22).contentShape(Rectangle())
            }.help("歌词快 0.2 秒")
        }
        .fixedSize()
        .font(.system(size: 11, weight: .medium))
        .background(.white.opacity(0.09), in: Capsule())
    }

    @ViewBuilder private func timedLines(_ lines: [LyricLine], at time: TimeInterval) -> some View {
        let index = max(0, IslandLyricTimeline.index(at: time, in: lines))
        if lines.indices.contains(index) {
            let line = lines[index]
            let end = IslandLyricTimeline.end(of: index, in: lines, duration: player.songDuration)
            let count = line.highlightedCount(at: time, end: end)
            VStack(alignment: .leading, spacing: 5) {
                adjacent(lines, at: index - 1)
                (Text(String(line.text.prefix(count))).foregroundColor(.mint)
                 + Text(String(line.text.dropFirst(count))).foregroundColor(.white.opacity(0.72)))
                    .font(.system(size: 19, weight: .semibold))
                    .lineLimit(2, reservesSpace: false).minimumScaleFactor(0.72)
                    .accessibilityLabel(line.text)
                    .help(line.cues == nil ? "按行时间估算逐字进度" : "按歌词标记的字词起点同步")
                adjacent(lines, at: index + 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .transaction { $0.animation = nil }
        }
    }

    private func adjacent(_ lines: [LyricLine], at index: Int) -> some View {
        Text(lines.indices.contains(index) ? lines[index].text : " ")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.48)).lineLimit(1)
    }
}
