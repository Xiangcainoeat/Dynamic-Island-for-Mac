// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import SwiftUI

struct IslandLyrics: View {
    @ObservedObject var player = MusicManager.shared

    private var timed: Bool {
        player.syncedLyrics.count > 1 || player.syncedLyrics.first?.cues?.isEmpty == false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "waveform").foregroundStyle(.mint)
                if player.isQQMusicActive {
                    Text("QQ 音乐").foregroundStyle(.mint).fixedSize()
                }
                Text(player.displayedSongTitle).lineLimit(1).foregroundStyle(.white.opacity(0.82))
                    .help(player.displayedSongTitle)
                Spacer(minLength: 0)
                if timed { calibration }
                if !player.isQQMusicActive { playbackControls }
            }.font(.system(size: 12, weight: .medium))
            Group {
                if player.syncedLyrics.isEmpty {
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
                        Text(player.syncedLyrics[0].text).font(.system(size: 15, weight: .medium))
                            .lineSpacing(6).frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    TimelineView(.animation(minimumInterval: 1 / 24, paused: !player.isPlaying)) { context in
                        let time = player.lyricPlaybackPosition(at: context.date)
                        timedLines(player.syncedLyrics, at: time)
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
                    .help(line.cues == nil ? "按行时间估算逐字进度" : "按文本中的时间标记同步")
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
