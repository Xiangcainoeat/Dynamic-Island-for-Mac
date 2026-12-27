// Modified for Dynamic Island for Mac 1.3.6, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import ApplicationServices
import Combine

// macOS can put an arbitrary number of status items behind its overflow
// chevron or the camera housing. They must not become visible when a collapse
// frees space. Read only the side that must stay visible, never subtract the
// currently visible left-hand icons from the list of running applications.
struct MenuBarBoundary: Equatable {
    let strip: CGRect
    let divider: CGFloat
    let ownID: String

    enum Outcome: Equatable {
        case keep([String], mainMenuOnRight: Bool), unknownRight, retry
    }

    static let inputHost = "com.apple.TextInputMenuAgent"
    static let systemHosts: Set<String> = [
        "com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver",
        "com.apple.WindowManager"
    ]

    struct VisibleSide {
        var right = Set<String>()
        var unidentified = false
        var mainMenuOnRight = false
        mutating func add(_ identifier: String?) {
            guard let identifier, !identifier.isEmpty else {
                unidentified = true
                return
            }
            right.insert(identifier)
        }

        func resolve(own: String) -> Outcome {
            // A process without a bundle identifier can't be allow-listed.
            // Never deliberately hide an unrecognised item on the visible side.
            guard !unidentified else { return .unknownRight }
            return .keep(right.union(systemHosts).union([own]).sorted(), mainMenuOnRight:mainMenuOnRight)
        }
    }

    // The status item can move vertically during an auto-hide animation.
    func matches(_ other: Self) -> Bool {
        ownID == other.ownID && abs(divider - other.divider) < 2 &&
        abs(strip.maxX - other.strip.maxX) < 2 && abs(strip.midY - other.strip.midY) < 2
    }

    private static func attr(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success ? value : nil
    }

    // Some menu extras expose a button/image as the hit target. Only accept
    // descendants of a real status item, not an arbitrary window behind the bar.
    private static func isStatusItem(_ hit: AXUIElement) -> Bool {
        var node = hit
        for _ in 0..<4 {
            guard let role = attr(node,kAXRoleAttribute) as? String else { return false }
            if role == kAXMenuBarItemRole { return true }
            if role == kAXWindowRole || role == kAXApplicationRole || role == kAXMenuBarRole { break }
            guard let parent = attr(node,kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            node = parent as! AXUIElement
        }
        return false
    }

    func read() -> Outcome {
        guard AXIsProcessTrusted(), strip.width > 0, strip.height > 0,
              divider > strip.minX, divider < strip.maxX else { return .retry }
        let root = AXUIElementCreateSystemWide()
        let deadline = ProcessInfo.processInfo.systemUptime + 2.5
        var visible = VisibleSide()
        var statusOwners = Set<pid_t>()
        var sawSystem = false
        var knownIDs: [pid_t:String] = [:]
        var lastHit = divider
        func hit(_ x: CGFloat) -> (AXUIElement, pid_t)? {
            var element: AXUIElement?
            var pid: pid_t = 0
            guard AXUIElementCopyElementAtPosition(root, Float(x), Float(strip.midY), &element) == .success,
                  let element, AXUIElementGetPid(element,&pid) == .success else { return nil }
            return (element,pid)
        }
        // Always anchor to our actual icon. Never take a partial or occluded
        // snapshot as evidence that the user wants the entire bar hidden.
        guard hit(divider)?.1 == getpid() else { return .retry }
        var x = divider + 6
        while x < strip.maxX {
            guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { return .retry }
            defer { x += 8 }
            guard let (item, pid) = hit(x) else { continue }
            if pid == getpid() {
                // Only the SwiftUI main menu has a symbol title and no tool tip.
                // Arrow, groups and recorder all provide explicit AXHelp.
                if x > divider + 14, !visible.mainMenuOnRight, Self.isStatusItem(item),
                   (Self.attr(item,kAXHelpAttribute) as? String ?? "").isEmpty,
                   !(Self.attr(item,kAXTitleAttribute) as? String ?? "").isEmpty {
                    visible.mainMenuOnRight = true
                }
                lastHit = x
                continue
            }
            if statusOwners.contains(pid) {
                lastHit = x
                continue
            }
            let id = knownIDs[pid] ?? NSRunningApplication(processIdentifier:pid)?.bundleIdentifier
            if let id { knownIDs[pid] = id }
            if id == Self.inputHost {
                visible.add(id)
            } else if let id, Self.systemHosts.contains(id) {
                sawSystem = true
            } else {
                guard Self.isStatusItem(item) else { continue }
                visible.add(id)
            }
            statusOwners.insert(pid)
            lastHit = x
        }
        guard sawSystem, strip.maxX - lastHit < 56, hit(divider)?.1 == getpid() else { return .retry }
        return visible.resolve(own:ownID)
    }
}

// A new capture should show its privacy notification once. An active session
// must not consume every subsequent click on the arrow.
struct MenuCapture: OptionSet {
    let rawValue: Int
    static let microphone = Self(rawValue:1)
    static let camera = Self(rawValue:2)
    static let screen = Self(rawValue:4)

    init(rawValue: Int) { self.rawValue = rawValue }
    init(mic: Bool, camera: Bool, screen: Bool) {
        self.init(rawValue:(mic ? 1 : 0) | (camera ? 2 : 0) | (screen ? 4 : 0))
    }
    func started(since previous: Self) -> Self { subtracting(previous) }
    var descriptions: [String] {
        var labels = [String]()
        if contains(.screen) { labels.append("屏幕录制或共享中") }
        if contains(.camera) { labels.append("摄像头使用中") }
        if contains(.microphone) { labels.append("麦克风使用中") }
        return labels
    }
}

// Reordering a status item is handled by macOS. A drag can end outside
// the menu bar and Command can be released before the mouse button.
struct MenuBarReorder {
    enum Action { case none, began, dropped }
    private(set) var active = false

    mutating func sample(pressed: Bool, command: Bool, inBar: Bool) -> Action {
        if active && !pressed {
            active = false
            return .dropped
        }
        if !active && pressed && command && inBar {
            active = true
            return .began
        }
        return .none
    }
}

@MainActor final class MenuBarFold: NSObject, ObservableObject {
    static let shared = MenuBarFold()
    static let key = "local.menuBarGroups.fold.v1"
    static let native = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey:key)
    @Published private(set) var folded = false
    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var capture = MenuCapture()
    // The native allow-list works per bundle. Fold our own items separately,
    // without ever changing the stored preference for the main app menu.
    @Published private(set) var hidesMainMenu = false
    var onFoldBoundary: ((CGFloat?) -> Void)?
    private var master = false
    private var arrow: NSStatusItem?
    private var spacer: NSStatusItem?
    private var token: AnyObject?
    private var generation = 0
    private var request: Task<Void,Never>?
    private var timeout: Task<Void,Never>?
    private var screenNotice: Task<Void,Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var guide: NSPopover?
    private var reorder = MenuBarReorder()
    private var reorderTimer: Timer?
    private var mouseMonitors: [Any] = []
    private var settlement: Task<Void, Never>?
    private var allowed: [String] = []
    private var lastDivider: CGFloat?
    private var driftTicks = 0

    private func watchReorders() {
        guard reorderTimer == nil else { return }
        // System-owned drags can consume either the down or the up event.
        // A button-state sample covers those cases without polling AX.
        let timer = Timer(timeInterval: 0.10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleReorder() }
        }
        timer.tolerance = 0.025
        RunLoop.main.add(timer, forMode: .common)
        reorderTimer = timer
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            self?.sampleReorder()
        }) { mouseMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            self?.sampleReorder()
            return event
        }) { mouseMonitors.append(monitor) }
    }

    private func sampleReorder() {
        let pressed = NSEvent.pressedMouseButtons & 1 != 0
        guard reorderTimer != nil else { return }
        // macOS can finish a reorder entirely in MenuBarAgent, with no
        // mouse-up delivered to the client. Detect a stable divider shift
        // locally; only rescan the bar after it stops moving.
        if folded && !busy && !pressed && !reorder.active, let lastDivider,
           let current = frame(arrow)?.midX, abs(current - lastDivider) >= 2 {
            driftTicks += 1
            if driftTicks == 3 { settleReorder() }
        } else { driftTicks = 0 }
        guard reorder.active || (pressed && NSEvent.modifierFlags.contains(.command)) else { return }
        let point = NSEvent.mouseLocation
        let inBar = pressed && NSScreen.screens.contains { screen in
            let top = screen.frame.maxY
            return screen.frame.contains(point) && point.y >= top - max(24,screen.safeAreaInsets.top,NSStatusBar.system.thickness)
        }
        switch reorder.sample(pressed: pressed, command: NSEvent.modifierFlags.contains(.command), inBar: inBar) {
        case .none: break
        case .began:
            // The previous verification must never undo a new user drag.
            generation += 1
            request?.cancel()
            timeout?.cancel()
            settlement?.cancel()
            busy = false
            paint()
        case .dropped:
            lastDivider = nil
            settleReorder()
        }
    }

    func settleReorder() {
        guard Self.native, !reorder.active, folded || reorderTimer != nil else { return }
        settlement?.cancel()
        let ticket = generation
        settlement = Task { [weak self] in
            // Wait for the actual drop and for the arrow to settle. A later
            // click, drag or disable invalidates the pending snapshot.
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self, self.generation == ticket, !self.reorder.active,
                  self.master && self.enabled else { return }
            self.collapse(fromArrow: false, retries: 2)
        }
    }

    private func stopWatching() {
        settlement?.cancel()
        reorderTimer?.invalidate()
        reorderTimer = nil
        mouseMonitors.forEach { NSEvent.removeMonitor($0) }
        mouseMonitors.removeAll()
        reorder = MenuBarReorder()
        lastDivider = nil
        driftTicks = 0
    }

    // During an in-place update the launcher can hand off an already
    // folded bar. Never change the user's stored setting on a normal launch.
    func resumeAfterUpdate() {
        guard enabled, master, Self.native, CommandLine.arguments.contains("--resume-folded-menu") else { return }
        let ticket = generation
        Task { [weak self] in
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, self.generation == ticket, self.enabled, self.master,
                      self.capture.isEmpty, !self.busy, !self.folded else { return }
                if self.boundary() != nil, NSEvent.pressedMouseButtons == 0 {
                    self.toggle()
                    return
                }
            }
        }
    }

    func setEnabled(_ flag: Bool) {
        enabled = flag
        UserDefaults.standard.set(flag,forKey:Self.key)
        update(groupsEnabled:master)
    }

    func update(groupsEnabled: Bool) {
        master = groupsEnabled
        guard groupsEnabled && enabled else { stop(); return }
        if arrow == nil {
            let status = NSStatusBar.system.statusItem(withLength: 19)
            status.autosaveName = "AtollFoldArrow"
            arrow = status
            status.button?.target = self
            status.button?.action = #selector(clicked)
            status.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
            if !Self.native {
                let bar = NSStatusBar.system.statusItem(withLength: 10)
                bar.autosaveName = "AtollFoldSeparator"
                bar.button?.title = "│"
                bar.button?.target = self
                bar.button?.action = #selector(clicked)
                spacer = bar
            }
            NotificationCenter.default.publisher(for:NSApplication.didChangeScreenParametersNotification)
                .map { _ in NSScreen.screens.map(\.frame) }
                .prepend(NSScreen.screens.map(\.frame))
                .removeDuplicates().dropFirst()
                .sink { [weak self] _ in self?.expand() }.store(in:&subscriptions)
            if Self.native {
                let privacy = PrivacyIndicatorManager.shared
                Publishers.CombineLatest3(privacy.$microphoneActive, privacy.$cameraActive, privacy.$screenRecordingActive)
                    .map { MenuCapture(mic:$0, camera:$1, screen:$2) }
                    .removeDuplicates()
                    .sink { [weak self] state in
                        guard let self else { return }
                        let previous = self.capture
                        let started = state.started(since:previous)
                        self.capture = state
                        if !state.contains(.screen) { self.screenNotice?.cancel() }
                        if self.folded && !started.intersection([.microphone, .camera]).isEmpty {
                            self.expand()
                        } else {
                            self.paint()
                            // Single-frame screenshots also register as screen sharing.
                            // Mark them immediately, but only expand for sustained capture.
                            if self.folded && started.contains(.screen) {
                                self.screenNotice = Task { [weak self] in
                                    try? await Task.sleep(for:.milliseconds(900))
                                    guard !Task.isCancelled, let self, self.folded, self.capture.contains(.screen) else { return }
                                    self.expand()
                                }
                            }
                        }
                    }.store(in:&subscriptions)
            }
        }
        paint()
    }

    func stop() {
        expand()
        subscriptions.removeAll()
        capture = []
        for item in [spacer,arrow].compactMap({ $0 }) {
            NSStatusBar.system.removeStatusItem(item)
        }
        arrow = nil
        spacer = nil
    }

    private func paint() {
        guard let button = arrow?.button else { return }
        let title = menuText(folded ? "展开图标" : "收起图标")
        let symbol = folded ? "chevron.left" : "chevron.right"
        let image = NSImage(systemSymbolName:symbol, accessibilityDescription:title)?
            .withSymbolConfiguration(.init(pointSize:12,weight:.semibold))
        image?.isTemplate = true
        // Leave a small indicator next to the chevron without adding another
        // status item or changing the boundary while the snapshot is in flight.
        if !capture.isEmpty, let image {
            let marked = NSImage(size:NSSize(width:17,height:16),flipped:false) { _ in
                let rect = NSRect(x:0, y:1, width:11, height:14)
                image.draw(in:rect, from:.zero, operation:.sourceOver, fraction:1)
                NSColor.black.setFill()
                NSBezierPath(ovalIn:NSRect(x:12, y:10, width:5, height:5)).fill()
                return true
            }
            marked.isTemplate = true
            button.image = marked
        } else { button.image = image }
        let description = ([title] + capture.descriptions.map(menuText)).joined(separator:" · ")
        button.toolTip = notice.map(menuText) ?? description
        button.setAccessibilityLabel(description)
        button.alphaValue = busy ? 0.5 : 1
        spacer?.button?.title = folded ? "" : "│"
    }

    @objc private func clicked() {
        guard NSApp.currentEvent?.modifierFlags.contains(.command) != true else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            SettingsWindowController.shared.showWindow()
            DispatchQueue.main.async { NotificationCenter.default.post(name:.openMenuGroups,object:nil) }
        } else { toggle(fromArrow:true) }
    }

    private func frame(_ item: NSStatusItem?) -> NSRect? {
        guard let button = item?.button, let window = button.window, window.isVisible else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds,to:nil))
        return rect.isEmpty ? nil : rect
    }

    private func boundary() -> MenuBarBoundary? {
        guard let anchor = frame(arrow), let screen = arrow?.button?.window?.screen,
              let primary = NSScreen.screens.first, let own = Bundle.main.bundleIdentifier else { return nil }
        let start = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
        let strip = CGRect(x:start,y:primary.frame.maxY - anchor.maxY,
                           width:screen.frame.maxX - start,height:anchor.height)
        guard strip.minX < anchor.midX, strip.maxX > anchor.midX else { return nil }
        return MenuBarBoundary(strip:strip,divider:anchor.midX,ownID:own)
    }

    func toggle(fromArrow: Bool = false) {
        guard enabled && master else { return }
        if folded || busy || reorderTimer != nil { expand(); return }
        collapse(fromArrow: fromArrow, retries: 1)
    }

    private func collapse(fromArrow: Bool, retries: Int) {
        guide?.close()
        notice = nil
        if let spacer {
            guard let line = frame(spacer), let anchor = frame(arrow), line.midX < anchor.midX else {
                return fail("按住 ⌘，把分隔线拖到箭头左侧。", fromArrow)
            }
            spacer.length = min(9990, (NSScreen.screens.map(\.frame.width).max() ?? 2048) + 256)
            folded = true
            paint()
            return
        }
        guard AXIsProcessTrusted() else { return fail("请允许 Dynamic Island for Mac 使用辅助功能来读取菜单栏位置。",fromArrow) }
        guard let region = boundary() else { return fail("未找到箭头，请先展开系统菜单栏。",fromArrow) }
        guard Bundle.main.bundleURL.path.hasPrefix("/Applications/") ||
              Bundle.main.bundleURL.path.hasPrefix(NSHomeDirectory()+"/Applications/") else {
            return fail("请从「应用程序」文件夹运行后再折叠。",fromArrow)
        }
        watchReorders()
        generation += 1
        let ticket = generation
        busy = true
        paint()
        timeout = Task { [weak self] in
            try? await Task.sleep(for:.seconds(6))
            guard !Task.isCancelled, let self, ticket == self.generation, self.busy else { return }
            self.fail("系统未能折叠菜单栏，已保持展开。",fromArrow)
        }
        request = Task { [weak self] in
            // Read a second time after layout has settled. A system-overflow
            // animation can move the hit targets while the arrow itself stays put.
            let outcome = await Task.detached(priority:.userInitiated) {
                var last = region.read()
                for _ in 0..<2 {
                    try? await Task.sleep(for:.milliseconds(65))
                    let next = region.read()
                    if next == last && next != .retry { return next }
                    last = next
                }
                return .retry
            }.value
            guard !Task.isCancelled, let self, ticket == generation else { return }
            guard let current = boundary(), region.matches(current), outcome != .retry else {
                if retries > 0 {
                    try? await Task.sleep(for: .milliseconds(140))
                    guard !Task.isCancelled, ticket == generation else { return }
                    timeout?.cancel()
                    return collapse(fromArrow: fromArrow, retries: retries - 1)
                }
                return fail("菜单栏位置已变动，请重试。",fromArrow)
            }
            switch outcome {
            case .unknownRight: fail("右侧有无法单独保留的图标，请将箭头拖到该图标右边。",fromArrow)
            case .retry: fail("菜单栏位置已变动，请重试。",fromArrow)
            case .keep(let apps, let mainOnRight):
                if folded && apps == allowed {
                    // Reorder of our own groups needs no new process filter.
                    timeout?.cancel()
                    busy = false
                    hidesMainMenu = !mainOnRight
                    onFoldBoundary?(region.divider)
                    lastDivider = region.divider
                    paint()
                    return
                }
                AtollRequestBar(apps, apps.contains(MenuBarBoundary.inputHost)) { [weak self] handle in
                    MainActor.assumeIsolated {
                        guard let self, self.generation == ticket, self.busy else {
                            AtollReleaseBar(handle)
                            return
                        }
                        guard let handle else { return self.fail("系统未能折叠菜单栏，已保持展开。",fromArrow) }
                        self.timeout?.cancel()
                        // Keep the previous layout active until the replacement
                        // is ready, avoiding a flash of all the folded icons.
                        let previous = self.token
                        self.token = handle as AnyObject
                        self.allowed = apps
                        self.lastDivider = region.divider
                        if let previous { AtollReleaseBar(previous) }
                        self.hidesMainMenu = !mainOnRight
                        self.onFoldBoundary?(region.divider)
                        self.folded = true
                        self.busy = false
                        self.paint()
                        self.request = Task { [weak self] in
                            // The system can report duplicate or missing owners while
                            // the overflow section and our own menu extra reflow.
                            // Require two stable observations before reverting a click.
                            var missing = Set<String>()
                            var absent = 0
                            for delay in [450, 280, 420] {
                                try? await Task.sleep(for:.milliseconds(delay))
                                guard !Task.isCancelled, let self, ticket == self.generation else { return }
                                guard let after = self.boundary() else {
                                    absent += 1
                                    if absent == 3 { self.fail("未找到箭头，请先展开系统菜单栏。",false) }
                                    continue
                                }
                                absent = 0
                                let observed = await Task.detached(priority:.utility) { after.read() }.value
                                guard !Task.isCancelled, ticket == self.generation else { return }
                                guard case .keep(let now, _) = observed else { continue }
                                let lost = Set(apps).subtracting(now)
                                if lost.isEmpty { return }
                                if lost == missing {
                                    self.fail("右侧有图标无法保留，已自动展开。",fromArrow)
                                    return
                                }
                                missing = lost
                            }
                        }
                    }
                }
            }
        }
    }

    private func expand() {
        generation += 1
        request?.cancel()
        timeout?.cancel()
        screenNotice?.cancel()
        stopWatching()
        allowed = []
        guide?.close()
        guide = nil
        notice = nil
        if let token { AtollReleaseBar(token) }
        token = nil
        hidesMainMenu = false
        onFoldBoundary?(nil)
        spacer?.length = 10
        folded = false
        busy = false
        paint()
    }

    private func fail(_ key: String, _ anchored: Bool) {
        expand()
        notice = key
        paint()
        guard anchored, let button = arrow?.button else { return }
        let hint = NSTextField(wrappingLabelWithString:menuText(key))
        hint.font = .systemFont(ofSize:12)
        hint.preferredMaxLayoutWidth = 230
        let content = NSViewController()
        let height = ceil(hint.intrinsicContentSize.height)
        content.view = NSView(frame:NSRect(x:0,y:0,width:258,height:height + 24))
        hint.frame = NSRect(x:14,y:12,width:230,height:height)
        content.view.addSubview(hint)
        let popover = NSPopover()
        popover.contentViewController = content
        popover.behavior = .transient
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        guide = popover
    }
}
