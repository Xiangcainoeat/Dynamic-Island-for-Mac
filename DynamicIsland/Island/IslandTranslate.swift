// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import AppKit
import AVFoundation
import SwiftUI
import Translation

private enum IslandLanguage: String, CaseIterable {
    case chinese = "中文", english = "英语"

    var other: Self { self == .english ? .chinese : .english }
    var locale: Locale.Language { Locale.Language(identifier: self == .english ? "en" : "zh-Hans") }
    var voice: String { self == .english ? "en-US" : "zh-CN" }

    // Explicit language codes keep single words and single characters translatable.
    static func detect(_ text: String) -> Self {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: return true
            default: return false
            }
        } ? .chinese : .english
    }
}

private struct IslandTranslationRequest: Identifiable {
    let id = UUID()
    let owner: UUID
    let text: String
    let source: IslandLanguage

    @available(macOS 15.0, *)
    var configuration: TranslationSession.Configuration {
        .init(source: source.locale, target: source.other.locale)
    }
}

@MainActor
private final class IslandTranslationDraft: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = IslandTranslationDraft()
    @Published private(set) var original = ""
    @Published private(set) var translation = ""
    @Published private(set) var selection: IslandLanguage?
    @Published var reading: IslandLanguage?
    @Published private(set) var wordVoice: String?
    private var spokenWord: String?

    func voice(for word: String, owner: UUID) -> String? {
        spokenWord == word && speechOwner == owner ? wordVoice : nil
    }

    func endWord(owner: UUID) {
        if wordVoice != nil && speechOwner == owner { stop() }
    }
    @Published var voiceError: String?
    @Published private(set) var pending: IslandTranslationRequest?
    @Published private(set) var error: String?
    private var claimed: UUID?
    private var speechOwner: UUID?

    private lazy var speaker: AVSpeechSynthesizer = {
        let speaker = AVSpeechSynthesizer()
        speaker.delegate = self
        return speaker
    }()
    private var utteranceID: ObjectIdentifier?

    var source: IslandLanguage { selection ?? .detect(original) }
    var trimmed: String { original.trimmingCharacters(in: .whitespacesAndNewlines) }

    func edit(_ text: String) {
        guard original != text else { return }
        invalidate()
        original = text
    }

    func setLanguage(_ language: IslandLanguage?) {
        guard language != selection else { return }
        invalidate()
        selection = language
    }

    func swap() {
        let previous = original
        let result = translation
        setLanguage(source.other)
        if !result.isEmpty {
            original = result
            translation = previous
        }
    }

    private func invalidate() {
        stop()
        pending = nil
        claimed = nil
        translation = ""
        error = nil
        voiceError = nil
    }

    // Only the requesting surface hosts the system session. A new edit in
    // either editor invalidates even a response already on its way back.
    func begin(owner: UUID) {
        guard pending == nil, !trimmed.isEmpty else { return }
        invalidate()
        pending = IslandTranslationRequest(owner: owner, text: trimmed, source: source)
    }

    func claim(_ request: IslandTranslationRequest) -> Bool {
        guard pending?.id == request.id, claimed == nil else { return false }
        claimed = request.id
        return true
    }

    func complete(_ request: IslandTranslationRequest, output: String = "", failure: String? = nil) {
        guard pending?.id == request.id, claimed == request.id else { return }
        pending = nil
        claimed = nil
        translation = output
        error = failure
    }

    func detach(_ owner: UUID) {
        if pending?.owner == owner {
            pending = nil
            claimed = nil
        }
        if speechOwner == owner { stop() }
    }

    func handOffSpeech(from owner: UUID, to newOwner: UUID) {
        if speechOwner == owner { speechOwner = newOwner }
    }

    func stop() {
        guard utteranceID != nil else { return }
        utteranceID = nil
        speechOwner = nil
        reading = nil
        wordVoice = nil
        spokenWord = nil
        speaker.stopSpeaking(at: .immediate)
    }

    func read(_ text: String, as language: IslandLanguage, owner: UUID) {
        let isPlaying = reading == language
        stop()
        guard !isPlaying, !text.isEmpty else { return }
        speak(text, language: language, voiceCode: language.voice, owner: owner)
    }

    func pronounce(_ word: String, voiceCode: String, owner: UUID) {
        let isPlaying = voice(for: word, owner: owner) == voiceCode
        stop()
        guard !isPlaying, !word.isEmpty else { return }
        speak(word, language: nil, voiceCode: voiceCode, owner: owner)
    }

    private func speak(_ text: String, language: IslandLanguage?, voiceCode: String, owner: UUID) {
        guard let voice = AVSpeechSynthesisVoice(language: voiceCode) else {
            let name = voiceCode == "en-GB" ? "英式英语" : voiceCode == "en-US" ? "美式英语" : "中文"
            voiceError = "请先安装\(name)朗读语音"
            return
        }
        voiceError = nil
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        utteranceID = ObjectIdentifier(utterance)
        speechOwner = owner
        reading = language
        wordVoice = language == nil ? voiceCode : nil
        spokenWord = language == nil ? text : nil
        speaker.speak(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        finish(ObjectIdentifier(utterance))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        finish(ObjectIdentifier(utterance))
    }

    private nonisolated func finish(_ id: ObjectIdentifier) {
        Task { @MainActor [weak self] in
            guard let self, self.utteranceID == id else { return }
            self.utteranceID = nil
            self.speechOwner = nil
            self.reading = nil
            self.wordVoice = nil
            self.spokenWord = nil
        }
    }
}

// The island can be hosted by an accessory app with no Edit menu.
private final class IslandTranslationTextView: NSTextView {
    var submit: (() -> Void)?
    var focusOnAttach = false
    weak var inspector: IslandWordInspector?
    var trackingWord = false

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let plainClick = event.clickCount == 1 && event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty
        trackingWord = true
        super.mouseDown(with: event)
        trackingWord = false
        inspector?.select(in: self, source: isEditable, click: plainClick && selectedRange().length == 0 ? point : nil)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, inspector?.tip != nil { inspector?.clear(); return }
        super.keyDown(with: event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if focusOnAttach, let window {
            focusOnAttach = false
            window.initialFirstResponder = self
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "z" {
            undoManager?.redo()
            return true
        }
        guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
        if !isEditable && !["a", "c"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": selectAll(nil)
        case "c": copy(nil)
        case "v": pasteAsPlainText(nil)
        case "x": cut(nil)
        case "z": undoManager?.undo()
        case "\r", "\u{3}": if !hasMarkedText() { submit?() }
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

private final class IslandTranslationScrollView: NSScrollView {
    override func layout() {
        super.layout()
        guard let input = documentView as? NSTextView else { return }
        let size = contentSize
        guard size.width > 0, size.height > 0 else { return }
        // Ensure that clicking below the first line also focuses an empty editor.
        if input.minSize.height != size.height {
            input.minSize = NSSize(width: 0, height: size.height)
        }
        if input.frame.width != size.width || input.frame.height < size.height {
            input.setFrameSize(NSSize(width: size.width, height: max(size.height, input.frame.height)))
        }
    }
}

private struct IslandTranslationEditor: NSViewRepresentable {
    @Binding var text: String
    let focusOnAttach: Bool
    let submit: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var binding: Binding<String>
        let inspector: IslandWordInspector
        let source: Bool
        var updating = false

        init(_ binding: Binding<String>, inspector: IslandWordInspector, source: Bool) {
            self.binding = binding
            self.inspector = inspector
            self.source = source
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let view = notification.object as? IslandTranslationTextView, !view.trackingWord else { return }
            inspector.select(in: view, source: source)
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            guard source, !updating else { return }
            inspector.clear()
            binding.wrappedValue = view.string
        }
    }

    let source: Bool
    let inspector: IslandWordInspector

    func makeCoordinator() -> Coordinator { Coordinator($text, inspector: inspector, source: source) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = IslandTranslationScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let input = IslandTranslationTextView(frame: .zero)
        input.delegate = context.coordinator
        input.inspector = inspector
        input.focusOnAttach = focusOnAttach
        input.isRichText = false
        input.isEditable = source
        input.isSelectable = true
        input.allowsUndo = source
        input.selectedTextAttributes = [
            .backgroundColor: NSColor.systemMint.withAlphaComponent(0.33),
            .foregroundColor: NSColor.white
        ]
        input.drawsBackground = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = true
        input.autoresizingMask = [.width]
        input.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        input.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        input.textContainer?.widthTracksTextView = true
        input.textContainer?.lineFragmentPadding = 0
        input.textContainerInset = .zero
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.font = .systemFont(ofSize: 14)
        input.textColor = .white
        input.insertionPointColor = .systemMint
        input.setAccessibilityLabel(source ? "输入需要翻译或朗读的文本" : "译文")
        input.setAccessibilityHelp("点击或拖选英文单词，查看释义和发音")
        scroll.documentView = input
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let input = scroll.documentView as? IslandTranslationTextView else { return }
        context.coordinator.updating = true
        defer { context.coordinator.updating = false }
        context.coordinator.binding = $text
        input.submit = submit
        if input.string != text, !input.hasMarkedText() {
            input.undoManager?.removeAllActions(withTarget: input)
            input.string = text
            input.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }
}

@available(macOS 15.0, *)
@MainActor
private final class IslandTranslationWindow: NSObject, NSWindowDelegate {
    static let shared = IslandTranslationWindow()
    private var window: NSWindow?
    private var owner = UUID()

    func show(from origin: UUID) {
        if window == nil {
            owner = UUID()
            let panel = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 730, height: 330),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            panel.title = "中英翻译与朗读"
            panel.isReleasedWhenClosed = false
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.backgroundColor = .black
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            panel.delegate = self
            let content = IslandTranslate(windowID: owner)
                .padding(16)
                .frame(minWidth: 540, maxWidth: .infinity, minHeight: 215, maxHeight: .infinity)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: content)
            host.sizingOptions = [.minSize]
            panel.contentView = host
            panel.contentMinSize = NSSize(width: 540, height: 215)
            panel.center()
            window = panel
        }
        guard let window else { return }
        IslandTranslationDraft.shared.handOffSpeech(from: origin, to: owner)
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, panel === window else { return }
        IslandTranslationDraft.shared.detach(owner)
        window = nil
    }
}

@available(macOS 15.0, *)
struct IslandTranslate: View {
    @ObservedObject private var draft = IslandTranslationDraft.shared
    @State private var owner: UUID
    @StateObject private var inspector = IslandWordInspector()
    private let onPopOut: (() -> Void)?
    private let isWindow: Bool
    @State private var copied: IslandLanguage?
    @State private var feedbackTask: Task<Void, Never>?
    private let mint = Color(red: 0.40, green: 0.92, blue: 0.79)

    init(onPopOut: (() -> Void)? = nil) {
        self.onPopOut = onPopOut
        self.isWindow = false
        self._owner = State(initialValue: UUID())
    }

    fileprivate init(windowID: UUID) {
        self.onPopOut = nil
        self.isWindow = true
        self._owner = State(initialValue: windowID)
    }

    @MainActor static func stopSpeaking() { IslandTranslationDraft.shared.stop() }

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                Menu {
                    Button("自动识别") { draft.setLanguage(nil) }
                    ForEach(IslandLanguage.allCases, id: \.self) { language in
                        Button(language.rawValue) { draft.setLanguage(language) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(draft.selection == nil ? "自动 · \(draft.source.rawValue)" : draft.source.rawValue)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("选择原文语言")
                Button(action: draft.swap) {
                    Image(systemName: "arrow.left.arrow.right").foregroundStyle(mint)
                        .frame(width: 24, height: 23).contentShape(Rectangle())
                }
                .help("交换语言和译文")
                Text(draft.source.other.rawValue)
                Spacer(minLength: 4)
                if let message = draft.voiceError {
                    Text(message).foregroundStyle(.orange).font(.system(size: 11)).lineLimit(1)
                }
                if !draft.original.isEmpty {
                    Button { draft.edit("") } label: {
                        Label("清空", systemImage: "eraser")
                            .foregroundStyle(.white.opacity(0.68)).frame(height: 25)
                    }
                    .help("清空原文和译文")
                }
                if !isWindow {
                    let isBusy = draft.pending?.owner == owner
                    Button {
                        onPopOut?()
                        IslandTranslationWindow.shared.show(from: owner)
                    } label: {
                        Label("独立窗口", systemImage: "arrow.up.right.square")
                            .foregroundStyle(mint).frame(height: 25)
                    }
                    .disabled(isBusy)
                    .help(isBusy ? "本次翻译完成后可在独立窗口打开" : "在独立窗口中继续翻译和朗读")
                }
                Button(action: translate) {
                    HStack(spacing: 7) {
                        Text(draft.pending == nil ? "翻译" : "翻译中")
                        if draft.pending == nil { Text("⌘↩").font(.system(size: 11, weight: .medium)).opacity(0.65) }
                    }
                    .foregroundStyle(.black)
                    .frame(width: 82, height: 25)
                    .background(mint, in: Capsule())
                    .opacity(draft.trimmed.isEmpty || draft.pending != nil ? 0.5 : 1)
                }
                .disabled(draft.trimmed.isEmpty || draft.pending != nil)
                .help("翻译原文 (⌘↩)")
            }
            .padding(.horizontal, 3)

            textPanels
                .background(IslandWordAnchor(inspector: inspector))
                .overlay(alignment: .topLeading) {
                    if let tip = inspector.tip {
                        IslandWordCard(selected: tip.word, compact: tip.frame.height < 80,
                                       activeVoice: draft.voice(for: tip.word.word, owner: owner),
                                       play: { draft.pronounce(tip.word.word, voiceCode: $0, owner: owner) })
                            .id(tip.word)
                            .frame(width: tip.frame.width, height: tip.frame.height)
                            .offset(x: tip.frame.minX, y: tip.frame.minY)
                    }
                }
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .background {
            if let request = draft.pending, request.owner == owner {
                Color.clear
                    .translationTask(request.configuration) { @Sendable session in
                        await run(request, session: session)
                    }
                    .id(request.id)
            }
        }
        .onChange(of: draft.original) { _, _ in copied = nil; inspector.clear() }
        .onChange(of: draft.selection) { _, _ in copied = nil; inspector.clear() }
        .onChange(of: draft.translation) { _, _ in
            if inspector.tip?.word.source == false { inspector.clear() }
        }
        .onChange(of: inspector.tip?.word) { previous, next in
            if previous != nil && next != nil { draft.endWord(owner: owner) }
        }
        .onDisappear {
            draft.detach(owner)
            inspector.clear()
            feedbackTask?.cancel()
            copied = nil
        }
    }

    private var textPanels: some View {
        HStack(spacing: 8) {
            panel(draft.original, language: draft.source, isSource: true) {
                ZStack(alignment: .topLeading) {
                    IslandTranslationEditor(text: Binding(get: { draft.original }, set: { draft.edit($0) }),
                                       focusOnAttach: isWindow, submit: { translate() },
                                       source: true, inspector: inspector)
                    if draft.original.isEmpty {
                        placeholder("输入中文、英文或单词…")
                    }
                }
            }
            panel(draft.translation, language: draft.source.other, isSource: false) {
                if let error = draft.error {
                    ScrollView {
                        Text(error).font(.system(size: 12)).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if draft.pending != nil {
                    placeholder("正在翻译，首次使用请允许下载语言包…")
                } else if draft.translation.isEmpty {
                    placeholder("译文 · 点击或拖选英文单词查释义")
                } else {
                    IslandTranslationEditor(text: .constant(draft.translation), focusOnAttach: false,
                                            submit: {}, source: false, inspector: inspector)
                }
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .regular)).foregroundStyle(.white.opacity(0.45))
            .allowsHitTesting(false)
    }

    private func panel<Content: View>(_ text: String, language: IslandLanguage, isSource: Bool,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 5) {
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 12) {
                let playing = draft.reading == language
                Button { draft.read(text, as: language, owner: owner) } label: {
                    Label(playing ? "停止" : "朗读", systemImage: playing ? "stop.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(playing ? mint : .white.opacity(0.78)).frame(height: 22)
                }
                Spacer()
                Button { copy(text, language: language) } label: {
                    let done = copied == language
                    Label(done ? "已复制" : "复制", systemImage: done ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(done ? mint : .white.opacity(0.78)).frame(height: 22)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background((isSource ? Color(red: 0.055, green: 0.09, blue: 0.14) : Color(red: 0.025, green: 0.16, blue: 0.19))
            .opacity(isWindow ? 0.88 : 0.52), in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.1)).allowsHitTesting(false) }
    }

    private func translate() {
        draft.begin(owner: owner)
    }

    private nonisolated func run(_ current: IslandTranslationRequest, session: TranslationSession) async {
        guard !Task.isCancelled, await IslandTranslationDraft.shared.claim(current) else { return }
        do {
            let response = try await session.translate(current.text)
            let output = Task.isCancelled ? "" : response.targetText
            await IslandTranslationDraft.shared.complete(current, output: output)
        } catch {
            let reason = Task.isCancelled ? nil : "翻译未完成。请确认已下载中英文语言包后重试。\n\(error.localizedDescription)"
            await IslandTranslationDraft.shared.complete(current, failure: reason)
        }
    }

    private func copy(_ text: String, language: IslandLanguage) {
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(text, forType: .string) else { return }
        feedbackTask?.cancel()
        copied = language
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { copied = nil }
        }
    }
}
