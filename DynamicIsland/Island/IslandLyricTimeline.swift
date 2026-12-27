// Modified for Dynamic Island for Mac, 2026-12-28. See NOTICE.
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
        if let cues, let first = cues.first, first.character < count {
            // Each mark starts the entire following syllable or word. A delayed
            // first mark, a rest, or a long final note must never cause a sweep.
            return cues.first { $0.timestamp > time }?.character ?? count
        }
        // Preserve the existing fallback for sources with line times only.
        let finish = cues?.first?.timestamp ?? end
        guard finish > timestamp && time < finish else { return count }
        let fraction = (time - timestamp) / (finish - timestamp)
        return min(count, 1 + Int(fraction * Double(count)))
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

    /// The caller supplies a single URL explicitly selected in the open panel.
    /// The parsed lines are kept in memory. Do not save the file or its location.
    static func readTimedFile(at url: URL) -> [LyricLine]? {
        guard url.isFileURL else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let limit = 1_048_576
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size > 0, size <= limit,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), data.count <= limit,
              let source = String(data: data, encoding: .utf8), !source.contains("\0") else { return nil }
        // Bound single-line work and repeated tags for user-selected text.
        guard !source.split(whereSeparator: \.isNewline).contains(where: { $0.utf8.count > 16_384 }) else { return nil }
        let qrc = parsePlainQRC(source)
        let timed = qrc.isEmpty ? parse(source).filter { line in
            guard let first = line.cues?.first else { return false }
            return first.character < line.text.count
        } : qrc
        return timed.isEmpty ? nil : timed
    }

    /// Plain QRC uses [lineStart,duration] followed by text(start,duration).
    /// All starts are absolute milliseconds. The same onset rule applies to
    /// LRC A2 below. See https://amll.dev/en/guides/lyric/formats
    private static func parsePlainQRC(_ source: String) -> [LyricLine] {
        guard let lineRE = try? NSRegularExpression(pattern: #"^\[(\d{1,10}),\d{1,10}\]"#),
              let wordRE = try? NSRegularExpression(pattern: #"\((\d{1,10}),\d{1,10}\)"#)
        else { return [] }
        var body = source
        // Some plain-text exports wrap the lines in a multiline XML attribute.
        // Read just that attribute, without loading external XML resources.
        if let start = source.range(of: #"LyricContent=""#)?.upperBound,
           let end = source[start...].firstIndex(of: "\"") {
            body = String(source[start..<end])
                .replacingOccurrences(of: "&#10;", with: "\n")
                .replacingOccurrences(of: "&#13;", with: "\r")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
        var lines: [LyricLine] = []
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces.union(["\u{feff}"]))
            let ns = line as NSString
            guard let header = lineRE.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)),
                  let ms = Double(ns.substring(with: header.range(at: 1))) else { continue }
            var cursor = NSMaxRange(header.range)
            var text = ""
            var cues: [IslandLyricCue] = []
            let range = NSRange(location: cursor, length: ns.length - cursor)
            for token in wordRE.matches(in: line, range: range) {
                guard let onset = Double(ns.substring(with: token.range(at: 1))),
                      onset / 1000 >= (cues.last?.timestamp ?? ms / 1000) else { break }
                let word = ns.substring(with: NSRange(location: cursor, length: token.range.location - cursor))
                if !word.isEmpty {
                    cues.append(IslandLyricCue(character: text.count, timestamp: onset / 1000))
                    text += word
                }
                cursor = NSMaxRange(token.range)
            }
            guard cursor == ns.length, !cues.isEmpty, !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            lines.append(LyricLine(timestamp: ms / 1000, text: text, cues: cues))
        }
        return lines.sorted { $0.timestamp < $1.timestamp }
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
            guard let first = matches.first, let last = matches.last, matches.count <= 128 else { continue }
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
            // A non-monotone marker cannot be assigned to the previous word.
            // Keep the text available to ordinary line-level sources.
            if cues.count != markers.count { cues = [] }
            let base = time(first, in: raw)
            for match in matches {
                let start = time(match, in: raw)
                let shifted = cues.map { IslandLyricCue(character: $0.character, timestamp: $0.timestamp + (start - base)) }
                lines.append(LyricLine(timestamp: start, text: text, cues: shifted.isEmpty ? nil : shifted))
            }
        }
        return lines.sorted {
            // The binary search selects the last entry at a given instant.
            // A plain translation should not hide the timed original.
            if $0.timestamp == $1.timestamp { return $0.cues == nil && $1.cues != nil }
            return $0.timestamp < $1.timestamp
        }
    }
}
