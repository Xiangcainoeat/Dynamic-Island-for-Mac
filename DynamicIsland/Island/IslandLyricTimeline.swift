// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import Foundation

/// A player can send artwork or a play-state change without a new position.
/// Keep one clock for the slider, line selection and the karaoke renderer.
struct IslandPlaybackClock {
    private(set) var elapsed: TimeInterval = 0
    private(set) var anchor = Date.distantPast
    private(set) var rate: Double = 1
    private(set) var playing = false
    private var duration: TimeInterval = 0
    private var reportedTime: TimeInterval?
    private var reportedAt: Date?
    private(set) var pendingSeek: Date?

    private func bounded(_ time: TimeInterval) -> TimeInterval {
        let positive = time.isFinite ? max(0, time) : 0
        return duration > 0 ? min(duration, positive) : positive
    }

    func position(at now: Date) -> TimeInterval {
        let delta = playing ? max(0, now.timeIntervalSince(anchor)) * rate : 0
        return bounded(elapsed + delta)
    }

    mutating func setPlaying(_ newValue: Bool, now: Date) {
        guard playing != newValue else { return }
        elapsed = position(at: now)
        anchor = now
        playing = newValue
    }

    mutating func seek(to target: TimeInterval, now: Date) {
        elapsed = bounded(target)
        anchor = now
        pendingSeek = now
    }

    mutating func receive(_ state: PlaybackState, newTrack: Bool, now: Date) {
        let previous = position(at: now)
        let reported = state.currentTime
        let valid = reported.isFinite && reported >= 0
        let speed = state.playbackRate.isFinite && state.playbackRate > 0 ? state.playbackRate : 1
        let changed = state.isPlaying != playing || speed != rate
        let sameSample = reported == reportedTime
        let sameStamp = reportedAt == state.lastUpdated
        duration = state.duration.isFinite && state.duration > 0 ? state.duration : 0

        // Metadata for the next track can arrive before its first time sample.
        if newTrack { pendingSeek = nil }
        var fresh = valid && (newTrack || !sameSample)
        if let seek = pendingSeek, valid {
            // Discard delayed pre-seek snapshots while the player applies a scrub.
            let waiting = now.timeIntervalSince(seek) < 1.2 && abs(reported - previous) > 1.5
            fresh = !waiting
            if !waiting { pendingSeek = nil }
        }

        if newTrack && (!valid || (sameSample && sameStamp)) {
            elapsed = 0
            anchor = now
        } else if fresh {
            // Some controllers omit a new timestamp in their incremental events.
            // A changed position with a recycled timestamp was sampled now.
            let age = now.timeIntervalSince(state.lastUpdated)
            let plausibleAge = duration > 0 ? duration / speed : 86_400
            let dated = !sameStamp && age >= 0 && age <= plausibleAge
            elapsed = bounded(reported)
            anchor = dated && state.isPlaying ? state.lastUpdated : now
        } else if changed {
            elapsed = bounded(previous)
            anchor = now
        }
        if valid {
            reportedTime = reported
            reportedAt = state.lastUpdated
        }
        playing = state.isPlaying
        rate = speed
    }
}

struct IslandLyricCue: Codable {
    let character: Int
    let timestamp: TimeInterval
}

struct LyricLine: Identifiable, Codable {
    let id: UUID
    let timestamp: TimeInterval
    let text: String
    let cues: [IslandLyricCue]?

    init(timestamp: TimeInterval, text: String, cues: [IslandLyricCue]? = nil) {
        id = UUID()
        self.timestamp = timestamp
        self.text = text
        self.cues = cues
    }

    /// Cue indices count grapheme clusters, so highlights never split emoji or accents.
    func highlightedCount(at time: TimeInterval, end: TimeInterval) -> Int {
        guard time >= timestamp, !text.isEmpty else { return 0 }
        let count = text.count
        var first = 0
        var last = count
        var start = timestamp
        var finish = end
        if let cues {
            for cue in cues {
                if cue.timestamp > time {
                    last = cue.character
                    finish = cue.timestamp
                    break
                }
                first = cue.character
                start = cue.timestamp
            }
        }
        guard last > first else { return min(first, count) }
        guard finish > start && time < finish else { return min(last, count) }
        let fraction = max(0, (time - start) / (finish - start))
        return min(count, first + 1 + Int(fraction * Double(last - first)))
    }
}

enum IslandLyricTimeline {
    /// Return -1 during the lead-in, including after seeking back to the start.
    static func index(at position: TimeInterval, in lines: [LyricLine]) -> Int {
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].timestamp <= position { low = mid + 1 }
            else { high = mid }
        }
        return low - 1
    }

    static func end(of index: Int, in lines: [LyricLine], duration: TimeInterval) -> TimeInterval {
        if index + 1 < lines.count { return lines[index + 1].timestamp }
        let line = lines[index]
        let start = line.cues?.last?.timestamp ?? line.timestamp
        if duration.isFinite, duration > start { return duration }
        return start + max(1, min(8, Double(line.text.count) * 0.28))
    }

    /// Parse already available timestamped text. Enhanced LRC uses absolute
    /// <mm:ss.xxx> markers before individual characters or groups of them.
    static func parse(_ source: String) -> [LyricLine] {
        let stamp = #"(\d{1,3}):([0-5]\d(?:\.\d{1,3})?)"#
        guard let lineRE = try? NSRegularExpression(pattern: #"\["# + stamp + #"\]"#),
              let cueRE = try? NSRegularExpression(pattern: "<" + stamp + ">"),
              let offsetRE = try? NSRegularExpression(pattern: #"(?i)\[offset:\s*([+-]?\d+)\]"#)
        else { return [] }
        var offset: TimeInterval = 0
        let ns = source as NSString
        if let match = offsetRE.firstMatch(in: source, range: NSRange(location: 0, length: ns.length)),
           let ms = Double(ns.substring(with: match.range(at: 1))), ms.isFinite {
            offset = ms / 1000
        }
        func time(_ match: NSTextCheckingResult, in raw: NSString) -> TimeInterval {
            let minutes = Double(raw.substring(with: match.range(at: 1))) ?? 0
            let seconds = Double(raw.substring(with: match.range(at: 2))) ?? 0
            return minutes * 60 + seconds - offset
        }

        var lines: [LyricLine] = []
        for line in source.components(separatedBy: .newlines) {
            let raw = line as NSString
            let matches = lineRE.matches(in: line, range: NSRange(location: 0, length: raw.length))
            guard let first = matches.first, let last = matches.last else { continue }
            let body = raw.substring(from: NSMaxRange(last.range)).trimmingCharacters(in: .whitespaces)
            let input = body as NSString
            let markers = cueRE.matches(in: body, range: NSRange(location: 0, length: input.length))
            var text = ""
            var cursor = 0
            var cues: [IslandLyricCue] = []
            for marker in markers {
                text += input.substring(with: NSRange(location: cursor, length: marker.range.location - cursor))
                let instant = time(marker, in: input)
                if instant >= (cues.last?.timestamp ?? -.infinity) {
                    cues.append(IslandLyricCue(character: text.count, timestamp: instant))
                }
                cursor = NSMaxRange(marker.range)
            }
            text += input.substring(from: cursor)
            guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let base = time(first, in: raw)
            for match in matches {
                let start = time(match, in: raw)
                let shifted = cues.map { IslandLyricCue(character: $0.character, timestamp: $0.timestamp + (start - base)) }
                lines.append(LyricLine(timestamp: start, text: text, cues: shifted.isEmpty ? nil : shifted))
            }
        }
        return lines.sorted { $0.timestamp < $1.timestamp }
    }
}
