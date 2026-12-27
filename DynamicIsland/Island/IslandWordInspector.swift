// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import AppKit
import SwiftUI
import Translation

/// Ranges come from TextKit and are UTF-16 offsets, including in mixed-language text.
struct IslandWordSelection: Hashable {
    let word: String
    let range: NSRange
    let source: Bool

    init?(text: String, range: NSRange, source: Bool) {
        guard range.length > 0, range.length <= 128, range.location != NSNotFound,
              let span = Range(range, in: text) else { return nil }
        let trimmed = text[span].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let word = trimmed.precomposedStringWithCanonicalMapping
        guard Self.validWord(word) else { return nil }
        self.word = word
        self.range = range
        self.source = source
    }

    static func validWord(_ word: String) -> Bool {
        word.utf16.count <= 48 && word.range(of: #"^[A-Za-z]+(?:['’‐‑-][A-Za-z]+)*\z"#, options: .regularExpression) != nil
    }
}

/// The overlay and TextKit use the same flipped coordinate system. There is no
/// extra NSPanel for outside-click or island auto-collapse to mistake for an exit.
struct IslandWordAnchor: NSViewRepresentable {
    let inspector: IslandWordInspector

    final class Plane: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Plane {
        let plane = Plane()
        inspector.anchor = plane
        return plane
    }

    func updateNSView(_ plane: Plane, context: Context) { inspector.anchor = plane }
}

struct IslandWordTip: Equatable {
    let word: IslandWordSelection
    let textRect: CGRect
    let frame: CGRect

    init(word: IslandWordSelection, glyphs: CGRect, point: CGPoint, area: CGSize) {
        self.word = word
        textRect = glyphs
        let width = min(332, max(0, area.width - 8))
        let roomBelow = area.height - glyphs.maxY - 5
        let roomAbove = glyphs.minY - 5
        let height: CGFloat = max(roomBelow, roomAbove) >= 88 ? 88 : 58
        let x = min(max(4, point.x - 40), area.width - width - 4)
        let below = glyphs.maxY + 5
        let above = glyphs.minY - height - 5
        let y = roomBelow >= height || roomBelow >= roomAbove ? below : above
        frame = CGRect(x: x, y: max(0, min(y, area.height - height)), width: width, height: height).integral
    }

    func contains(_ point: CGPoint) -> Bool {
        textRect.insetBy(dx: -5, dy: -5).contains(point) || frame.insetBy(dx: -4, dy: -4).contains(point)
    }
}

@MainActor
final class IslandWordInspector: ObservableObject {
    @Published private(set) var tip: IslandWordTip?
    weak var anchor: NSView?
    private weak var editor: NSTextView?
    private var watcher: Task<Void, Never>?
    private var temporaryRange: NSRange?
    private var clearingSelection = false

    // Click just the drawn characters. TextKit otherwise snaps blank space to
    // the closest insertion point, erroneously looking up the last word.
    private func clickedRange(_ view: NSTextView, point: CGPoint) -> NSRange? {
        guard let layout = view.layoutManager, let container = view.textContainer,
              view.visibleRect.contains(point) else { return nil }
        let origin = view.textContainerOrigin
        let local = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        let glyph = layout.glyphIndex(for: local, in: container)
        guard glyph < layout.numberOfGlyphs,
              layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(local)
        else { return nil }
        let text = view.string as NSString
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < text.length else { return nil }
        func letter(_ i: Int) -> Bool {
            let u = text.character(at: i)
            return (65...90).contains(u) || (97...122).contains(u)
        }
        func token(_ i: Int) -> Bool {
            if letter(i) { return true }
            return i > 0 && i + 1 < text.length && [39, 45, 8208, 8209, 8217].contains(text.character(at: i))
                && letter(i - 1) && letter(i + 1)
        }
        guard token(index) else { return nil }
        var left = index, right = index + 1
        while left > 0 && token(left - 1) && index - left < 49 { left -= 1 }
        while right < text.length && token(right) && right - left < 49 { right += 1 }
        return NSRange(location: left, length: right - left)
    }

    func select(in view: NSTextView, source: Bool, click: CGPoint? = nil) {
        guard !clearingSelection else { return }
        if let previous = editor, previous !== view {
            clearingSelection = true
            let old = previous.selectedRange()
            if old.length > 0, old.location != NSNotFound {
                previous.setSelectedRange(NSRange(location: NSMaxRange(old), length: 0))
            }
            clearingSelection = false
        }
        clear()
        editor = view
        guard !view.hasMarkedText(), view.selectedRanges.count == 1, let anchor,
              anchor.window != nil, anchor.window === view.window,
              let layout = view.layoutManager, let container = view.textContainer else { return }
        let selected = view.selectedRange()
        var range = selected
        if range.length == 0 {
            guard let click, let word = clickedRange(view, point: click) else { return }
            range = word
        }
        guard let word = IslandWordSelection(text: view.string, range: range, source: source) else { return }
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let origin = view.textContainerOrigin
        let local = layout.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: origin.x, dy: origin.y).intersection(view.visibleRect)
        guard !local.isEmpty else { return }
        let rect = anchor.convert(local, from: view)
        let point = click.map { anchor.convert($0, from: view) } ?? pointer() ?? .zero
        let near = rect.insetBy(dx: -6, dy: -5).contains(point) ? point : CGPoint(x: rect.midX, y: rect.midY)
        if selected.length == 0 {
            temporaryRange = range
            layout.addTemporaryAttribute(.backgroundColor, value: NSColor.systemMint.withAlphaComponent(0.26),
                                         forCharacterRange: range)
        }
        tip = IslandWordTip(word: word, glyphs: rect, point: near, area: anchor.bounds.size)
        observePointer(from: view.visibleRect, size: anchor.bounds.size)
    }

    func clear() {
        watcher?.cancel()
        watcher = nil
        if let range = temporaryRange, let editor, let storage = editor.textStorage,
           range.location < storage.length {
            let safe = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
            editor.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: safe)
        }
        temporaryRange = nil
        if tip != nil { tip = nil }
    }

    private func pointer() -> CGPoint? {
        guard let anchor, let window = anchor.window else { return nil }
        return anchor.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
    }

    // Only sample while a word is visible. Allow a short diagonal movement
    // from the word to either speaker, including across the five-point gap.
    private func observePointer(from initialViewport: CGRect, size: CGSize) {
        let start = pointer()
        watcher = Task { @MainActor [weak self] in
            var outside = 0
            var moved = false
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(32)) } catch { return }
                guard let self, let tip = self.tip else { return }
                guard let point = self.pointer(), self.editor?.visibleRect == initialViewport,
                      self.anchor?.bounds.size == size else { self.clear(); return }
                if point != start { moved = true }
                if moved && !tip.contains(point) { outside += 1 } else { outside = 0 }
                if outside >= 3 { self.clear(); return }
            }
        }
    }
}

@available(macOS 15.0, *)
struct IslandWordCard: View {
    let selected: IslandWordSelection
    let compact: Bool
    let activeVoice: String?
    let play: (String) -> Void
    @State private var entry: IslandWordEntry?
    @State private var checking = true
    @State private var translation: String?
    @State private var configuration: TranslationSession.Configuration?

    private let mint = Color(red: 0.40, green: 0.92, blue: 0.79)
    private var attribution: String {
        if translation != nil { return "系统翻译 · 参考" }
        return "系统词典"
    }

    private var definition: Text {
        if let entry, !entry.senses.isEmpty {
            var parts = [String]()
            var grouped = [String: [String]]()
            for sense in entry.senses {
                if grouped[sense.part] == nil { parts.append(sense.part) }
                grouped[sense.part, default: []].append(sense.meaning)
            }
            return parts.enumerated().reduce(Text("")) { line, item in
                let meanings = grouped[item.element, default: []].joined(separator: "、")
                return line + Text(item.offset == 0 ? "" : "　") +
                    Text(verbatim: item.element + "  ").foregroundColor(mint).font(.system(size: 11, weight: .semibold)) +
                    Text(verbatim: meanings)
            }
        }
        return Text(verbatim: translation.map { (compact ? "参考翻译  " : "") + $0 } ?? (checking ? "正在查词…" : "系统词典暂未收录"))
            .foregroundColor(.white.opacity(translation == nil ? 0.65 : 0.95))
    }

    private var voices: some View {
        HStack(spacing: 7) {
            pronunciation("英", note: entry?.british, voice: "en-GB")
            pronunciation("美", note: entry?.american, voice: "en-US")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 3 : 6) {
            HStack(spacing: 9) {
                Text(verbatim: selected.word)
                    .font(.system(size: compact ? 14 : 17, weight: .bold))
                    .lineLimit(1).truncationMode(.middle).help(selected.word)
                    .frame(maxWidth: compact ? 92 : nil, alignment: .leading)
                    .layoutPriority(1)
                if compact {
                    voices
                } else {
                    Spacer(minLength: 0)
                    Label(attribution, systemImage: "book")
                        .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                        .fixedSize()
                }
            }
            if !compact { voices }
            definition.font(.system(size: 13, weight: .medium)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(red: 0.047, green: 0.105, blue: 0.134).opacity(0.99), in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(mint.opacity(0.24)).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.48), radius: 11, y: 5)
        .contentShape(RoundedRectangle(cornerRadius: 13))
        .onTapGesture { } // Keep clicks between the speakers out of the underlying editor.
        .task {
            let result = await IslandWordDictionary.shared.lookup(selected.word)
            guard !Task.isCancelled else { return }
            entry = result
            if result?.senses.isEmpty == false { checking = false; return }
            // A dictionary can be missing or match a different language. Only use an
            // already installed language pair and label this separately from the dictionary.
            let source = Locale.Language(identifier: "en")
            let target = Locale.Language(identifier: "zh-Hans")
            let status = await LanguageAvailability().status(from: source, to: target)
            guard !Task.isCancelled else { return }
            if status == .installed {
                configuration = .init(source: source, target: target)
            } else { checking = false }
        }
        .background {
            if let configuration {
                Color.clear.translationTask(configuration) { session in
                    let output = try? await session.translate(selected.word).targetText
                    guard !Task.isCancelled else { return }
                    if let output, !output.isEmpty, output.caseInsensitiveCompare(selected.word) != .orderedSame {
                        translation = output
                    }
                    checking = false
                }
            }
        }
    }

    private func pronunciation(_ label: String, note: String?, voice: String) -> some View {
        let playing = activeVoice == voice
        let detail = note.map { "/" + String($0.prefix { $0 != "," }) + "/" } ?? ""
        return Button { play(voice) } label: {
            HStack(spacing: 5) {
                Text(label).font(.system(size: 11, weight: .semibold)).fixedSize()
                if !detail.isEmpty {
                    Text(verbatim: detail).font(.system(size: 12, weight: .regular))
                        .lineLimit(1).minimumScaleFactor(0.85).foregroundStyle(playing ? Color.black : .white.opacity(0.9))
                }
                Image(systemName: playing ? "stop.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 11, weight: .semibold)).fixedSize()
            }
            .padding(.horizontal, compact ? 5 : 9).frame(maxWidth: .infinity).frame(height: 24)
            .foregroundStyle(playing ? Color.black : mint)
            .background(mint.opacity(playing ? 1 : 0.11), in: Capsule())
            .contentShape(Capsule())
        }
        .help("\(label)式发音 \(detail)")
        .accessibilityLabel(playing ? "停止发音" : "播放\(label)式发音")
    }
}
