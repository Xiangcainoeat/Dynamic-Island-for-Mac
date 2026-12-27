// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import AppKit
import ScreenCaptureKit

/// A transparent overlay on the exact display returned by the system picker.
/// No screen stream is created while selecting the region.
@MainActor
final class IslandCaptureRegion: NSPanel {
    private var selectionHandler: ((CGRect?) -> Void)?
    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    static func screen(for filter: SCContentFilter) -> NSScreen? {
        guard #available(macOS 15.2, *), filter.includedDisplays.count == 1,
              let id = filter.includedDisplays.first?.displayID else { return nil }
        return NSScreen.screens.first { screen in
            let screenID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            return screenID?.uint32Value == id && filter.contentRect.size == screen.frame.size
        }
    }

    init(on screen: NSScreen, audio: IslandCaptureAudio, selected: @escaping (CGRect?) -> Void) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        selectionHandler = selected
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setFrame(screen.frame, display: false)
        let surface = Surface(frame: CGRect(origin: .zero, size: screen.frame.size))
        surface.sound = audio.rawValue
        surface.selection = { [weak self] rect in self?.resolve(rect) }
        contentView = surface
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(surface)
    }

    @objc private func displayChanged() { resolve(nil) }
    override func cancelOperation(_ sender: Any?) { resolve(nil) }
    override func resignKey() {
        super.resignKey()
        resolve(nil)
    }
    private func resolve(_ rect: CGRect?) {
        guard let handler = selectionHandler else { return }
        selectionHandler = nil
        NotificationCenter.default.removeObserver(self)
        orderOut(nil)
        handler(rect)
    }

    // The flipped view and SCStreamConfiguration.sourceRect both use top-left local points.
    // Round inwards so a partial edge never includes pixels outside the confirmed region.
    static func crop(from a: CGPoint, to b: CGPoint, in size: CGSize) -> CGRect? {
        let left = ceil(max(0, min(a.x, b.x))), right = floor(min(size.width, max(a.x, b.x)))
        let top = ceil(max(0, min(a.y, b.y))), bottom = floor(min(size.height, max(a.y, b.y)))
        guard right - left >= 32, bottom - top >= 32 else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    private final class Surface: NSView {
        var selection: ((CGRect?) -> Void)?
        var sound = ""
        private var start: CGPoint?
        private var region: CGRect?
        private let cancelButton = NSButton(title: "取消", target: nil, action: nil)
        private let recordButton = NSButton(title: "开始录制", target: nil, action: nil)
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        private var bar: CGRect {
            let top = (region?.maxY ?? 0) > bounds.height - 86
            return CGRect(x: (bounds.width - 460) / 2, y: top ? 48 : bounds.height - 72, width: 460, height: 48)
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            appearance = NSAppearance(named: .darkAqua)
            for button in [cancelButton, recordButton] {
                button.bezelStyle = .rounded
                button.target = self
                addSubview(button)
            }
            cancelButton.action = #selector(cancelSelection)
            recordButton.action = #selector(confirm)
            recordButton.bezelColor = .systemRed
            recordButton.isEnabled = false
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            cancelButton.frame = CGRect(x: bar.maxX - 180, y: bar.midY - 15, width: 68, height: 30)
            recordButton.frame = CGRect(x: bar.maxX - 111, y: bar.midY - 15, width: 101, height: 30)
        }

        @objc private func confirm() {
            if let region, start == nil { selection?(region) }
        }
        @objc private func cancelSelection() { selection?(nil) }

        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 53: cancelSelection()
            case 36, 76: confirm()
            default: super.keyDown(with: event)
            }
        }
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
            addCursorRect(bar, cursor: .arrow)
        }
        override func mouseDown(with event: NSEvent) {
            start = convert(event.locationInWindow, from: nil)
            region = nil
            recordButton.isEnabled = false
            needsDisplay = true
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            region = IslandCaptureRegion.crop(from: start, to: convert(event.locationInWindow, from: nil), in: bounds.size)
            needsLayout = true
            needsDisplay = true
        }
        override func mouseUp(with event: NSEvent) {
            mouseDragged(with: event)
            start = nil
            recordButton.isEnabled = region != nil
            window?.invalidateCursorRects(for: self)
        }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.black.withAlphaComponent(0.44).setFill()
            bounds.fill()
            if let region {
                NSColor.black.withAlphaComponent(0.005).setFill()
                region.fill(using: .copy)
                NSColor.white.setStroke()
                NSBezierPath(rect: region).stroke()
            }
            NSColor(white: 0.08, alpha: 0.96).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 15, yRadius: 15).fill()
            let prompt = region.map { "\(Int($0.width)) × \(Int($0.height)) 点" } ?? "拖动框选，Esc 取消"
            ("\(prompt)  ·  \(sound)" as NSString).draw(at: CGPoint(x: bar.minX + 16, y: bar.midY - 8),
                withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white])
        }
    }
}
