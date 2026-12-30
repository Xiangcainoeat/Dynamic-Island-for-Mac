// Modified for Dynamic Island for Mac 1.3.9, 2026-12-28. See NOTICE.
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
    var overflow = false
    var arrowLabel: String? = nil

    enum Outcome: Equatable {
        case keep([String], mainMenuOnRight: Bool), retry
    }

    static let inputHost = "com.apple.TextInputMenuAgent"
    static let systemHosts: Set<String> = [
        "com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver",
        "com.apple.WindowManager"
    ]

    struct VisibleSide {
        var right = Set<String>()
        var mainMenuOnRight = false
        mutating func add(_ identifier: String?) {
            guard let identifier, !identifier.isEmpty else { return }
            right.insert(identifier)
        }

        func resolve(own: String) -> Outcome {
            return .keep(right.union(systemHosts).union([own]).sorted(), mainMenuOnRight:mainMenuOnRight)
        }
    }

    // The status item can move vertically during an auto-hide animation.
    func matches(_ other: Self) -> Bool {
        ownID == other.ownID && abs(divider - other.divider) < 2 &&
        abs(strip.maxX - other.strip.maxX) < 2 && abs(strip.midY - other.strip.midY) < 2
    }

    @MainActor private static func attr(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success ? value : nil
    }

    // Some menu extras expose a button/image as the hit target. Only accept
    // descendants of a real status item, not an arbitrary window behind the bar.
    @MainActor private static func isStatusItem(_ hit: AXUIElement) -> Bool {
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

    // Menu helpers need not be registered applications. Use their own
    // identity when present, otherwise find the app that actually contains
    // this executable. Never infer an owner by comparing display names.
    static func ownerIDs(bundle: String?, executable: URL?) -> Set<String> {
        if let bundle, !bundle.isEmpty { return [bundle] }
        guard let executable, executable.isFileURL else { return [] }
        var ids = Set<String>()
        if !executable.lastPathComponent.isEmpty { ids.insert(executable.lastPathComponent) }
        var parent = executable.deletingLastPathComponent()
        while parent.path.count > 1 {
            if parent.pathExtension == "app", let host = Bundle(url:parent)?.bundleIdentifier {
                ids.insert(host)
                break
            }
            parent.deleteLastPathComponent()
        }
        return ids
    }

    // During capture the system can put both controls behind its own
    // chevron. The visible icons are then all to the right of the arrow.
    // Use only the accessibility identifier of the real system control,
    // never an arbitrary button or a guessed distance from the notch.
    @MainActor private static func isOverflow(_ item: AXUIElement, owner: pid_t) -> Bool {
        guard attr(item,kAXIdentifierAttribute) as? String == "menu-bar-overflow-indicator" else { return false }
        return NSRunningApplication(processIdentifier:owner)?.bundleIdentifier == "com.apple.MenuBarAgent"
    }

    // MenuBarAgent can keep a second, independent overflow collapsed after
    // the app's own filter has been released. Only an explicit "show all"
    // gesture may open it. We never click screen coordinates or toggle an
    // already expanded chevron.
    static func canReveal(_ description: String) -> Bool {
        switch description.lowercased() {
        case "显示隐藏菜单栏项目", "显示隐藏的菜单栏项目", "顯示隱藏的選單列項目",
             "顯示隱藏選單列項目", "show hidden menu bar items", "show hidden menu bar extras":
            return true
        default: return false
        }
    }

    // AX hit-testing may call the local NSStatusBarWindow synchronously
    // on the caller's thread. Keep all three scans on AppKit's main actor,
    // yielding between short batches so drags and cancellations can run.
    @MainActor static func overflowButton(in strip: CGRect) async -> AXUIElement? {
        guard AXIsProcessTrusted(), !strip.isEmpty else { return nil }
        let root = AXUIElementCreateSystemWide()
        let deadline = ProcessInfo.processInfo.systemUptime + 0.28
        for (index,x) in stride(from:strip.minX + 2, through:strip.maxX - 3, by:9).enumerated() {
            if index > 0 && index % 10 == 0 { await Task.yield() }
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline { return nil }
            var hit: AXUIElement?
            var pid: pid_t = 0
            guard AXUIElementCopyElementAtPosition(root,Float(x),Float(strip.midY),&hit) == .success,
                  let hit, AXUIElementGetPid(hit,&pid) == .success,
                  pid != getpid(), Self.isOverflow(hit,owner:pid) else { continue }
            return hit
        }
        return nil
    }

    @MainActor static func reveal(_ control: AXUIElement) -> Bool {
        var pid: pid_t = 0
        guard AXUIElementGetPid(control,&pid) == .success,
              isOverflow(control,owner:pid),
              attr(control,kAXRoleAttribute) as? String == kAXButtonRole,
              attr(control,kAXEnabledAttribute) as? Bool == true,
              let label = attr(control,kAXDescriptionAttribute) as? String,
              canReveal(label) else { return false }
        return AXUIElementPerformAction(control,kAXPressAction as CFString) == .success
    }

    @MainActor func resolvedArrow() async -> Self? {
        guard AXIsProcessTrusted() else { return nil }
        let root = AXUIElementCreateSystemWide()
        func at(_ x: CGFloat) -> (AXUIElement,pid_t)? {
            var element: AXUIElement?
            var pid: pid_t = 0
            guard AXUIElementCopyElementAtPosition(root,Float(x),Float(strip.midY),&element) == .success,
                  let element, AXUIElementGetPid(element,&pid) == .success else { return nil }
            return (element,pid)
        }
        if let (button,pid) = at(divider), pid == getpid(), Self.isStatusItem(button),
           arrowLabel.map({ (Self.attr(button,kAXHelpAttribute) as? String ?? "").hasPrefix($0) }) ?? true {
            return self
        }
        var system: CGFloat?
        var original: CGFloat?
        let deadline = ProcessInfo.processInfo.systemUptime + 1
        for (index,x) in stride(from:strip.maxX - 3, through:strip.minX, by:-7).enumerated() {
            if index > 0 && index % 10 == 0 { await Task.yield() }
            if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= deadline { return nil }
            guard let (item,pid) = at(x) else { continue }
            if pid == getpid(), Self.isStatusItem(item),
               let text = Self.attr(item,kAXHelpAttribute) as? String,
               let arrowLabel, text.hasPrefix(arrowLabel) {
                original = x
                break
            }
            if Self.isOverflow(item,owner:pid) { system = x; break }
        }
        guard let x = original ?? system else { return nil }
        return Self(strip:strip,divider:x,ownID:ownID,overflow:original == nil)
    }

    @MainActor func read() async -> Outcome {
        guard AXIsProcessTrusted(), strip.width > 0, strip.height > 0,
              divider > strip.minX, divider < strip.maxX else { return .retry }
        let root = AXUIElementCreateSystemWide()
        let deadline = ProcessInfo.processInfo.systemUptime + 2.5
        var visible = VisibleSide()
        var statusOwners = Set<pid_t>()
        var sawSystem = false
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
        func hasAnchor() -> Bool {
            guard let (item,pid) = hit(divider) else { return false }
            if overflow { return Self.isOverflow(item,owner:pid) }
            guard pid == getpid(), Self.isStatusItem(item) else { return false }
            guard let arrowLabel else { return true }
            return (Self.attr(item,kAXHelpAttribute) as? String ?? "").hasPrefix(arrowLabel)
        }
        guard hasAnchor() else { return .retry }
        for (index,x) in stride(from:divider + 6, to:strip.maxX, by:8).enumerated() {
            if index > 0 && index % 10 == 0 { await Task.yield() }
            guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline else { return .retry }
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
            let owner = NSRunningApplication(processIdentifier:pid)
            let id = owner?.bundleIdentifier
            if id == Self.inputHost {
                visible.add(id)
            } else if let id, Self.systemHosts.contains(id) {
                sawSystem = true
            } else {
                guard Self.isStatusItem(item) else { continue }
                let ids = Self.ownerIDs(bundle:id, executable:owner?.executableURL)
                // Ignore stale hit targets during overflow reflow. An
                // unidentified transient item must not block the whole bar.
                guard !ids.isEmpty else { continue }
                visible.right.formUnion(ids)
            }
            statusOwners.insert(pid)
            lastHit = x
        }
        guard sawSystem, strip.maxX - lastHit < 56, hasAnchor() else { return .retry }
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

enum MenuBarStage: Int {
    case closed, priority, all

    func arrow(twoLevels: Bool) -> Self {
        self == .closed ? (twoLevels ? .priority : .all) : .closed
    }
    var separator: Self { self == .all ? .priority : .all }
}

enum MenuAutoHide {
    static func seconds(_ value: Int?) -> Int { min(600, max(1, value ?? 10)) }

    static func eligible(_ stage: MenuBarStage, twoLevels: Bool) -> Bool {
        twoLevels ? stage == .priority : stage == .all
    }
}

// The system owns physical order. Only cache membership so opening the first
// section doesn't require briefly revealing the entire bar. Items added on a
// closed bar stay secondary until explicitly placed in the priority section.
struct MenuTierMemory: Codable, Equatable {
    var first = Set<String>()
    var main = false
    var deferred = Set<String>()
    // Optional for configurations saved before the order was pinned.
    var established: Bool? = nil
    // Optional so the old two-level configuration can be migrated on the first
    // observed layout. The old Classic item occupied the separator's slot.
    var classicPinned: Bool? = nil
    var classicUsesOldSlot: Bool? = nil

    mutating func learn(right: Set<String>, throughFirst: Set<String>,
                        mainRight: Bool, mainThroughFirst: Bool, deliberate: Bool) {
        guard deliberate || (established != true && first.isEmpty && !main) else { return }
        established = true
        let between = throughFirst.subtracting(right)
        if deliberate { deferred.subtract(between) }
        deferred.subtract(right)
        first = between.subtracting(deferred)
        main = mainThroughFirst && !mainRight
    }

    mutating func movedWhileClosed(previous: Set<String>, right: Set<String>) {
        established = true
        let added = previous.subtracting(right)
        deferred.formUnion(added)
        deferred.subtract(right)
        first.subtract(added.union(right))
    }

    func visible(_ stage: MenuBarStage, right: Set<String>) -> [String] {
        (stage == .priority ? right.union(first) : right).sorted()
    }
}

struct MenuFoldLayout {
    // These positions and the divider must come from the same pre-filter layout.
    // Applying a system filter can move every item before its callback arrives.
    let groupPositions: [UUID: CGFloat]
    let stage: MenuBarStage
    let arrow: CGFloat
    let line: CGFloat?
    let learn: Bool
}

@MainActor final class MenuBarFold: NSObject, ObservableObject {
    static let shared = MenuBarFold()
    static let key = "local.menuBarGroups.fold.v1"
    static let native = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    @Published private(set) var enabled = UserDefaults.standard.bool(forKey:key)
    private static let twoKey = key + ".twoLevels"
    private static let memoryKey = key + ".sections"
    private static let durationKey = key + ".autoHideSeconds"
    @Published private(set) var autoHideSeconds = MenuAutoHide.seconds(UserDefaults.standard.object(forKey: durationKey) as? Int)
    private var hideTask: Task<Void, Never>?
    private var timedOpening = false
    @Published private(set) var twoLevels = native && UserDefaults.standard.object(forKey:twoKey) as? Bool != false
    @Published private(set) var stage = MenuBarStage.all
    var folded: Bool { stage == .closed }
    private var restricted: Bool { stage != .all }
    private var memory = UserDefaults.standard.data(forKey:memoryKey).flatMap {
        try? JSONDecoder().decode(MenuTierMemory.self, from:$0)
    } ?? MenuTierMemory()
    private var goal = MenuBarStage.all
    private var rightSide = Set<String>()
    private var dragged = false
    private var dragStart: CGPoint?
    private var draggedNativeClassic = false
    var arrowTitle: String { folded ? (twoLevels ? "展开常用图标" : "展开图标") : "收起图标" }
    var lineTitle: String { stage == .all ? "只看常用图标" : "展开全部图标" }
    private var revealTask: Task<Void, Never>?

    @Published private(set) var busy = false
    @Published private(set) var notice: String?
    @Published private(set) var capture = MenuCapture()
    // The native allow-list works per bundle. Fold our own items separately,
    // without ever changing the stored preference for the main app menu.
    @Published private(set) var hidesMainMenu = false
    var groupPositions: (() -> [UUID: CGFloat])?
    var onFoldBoundary: ((MenuFoldLayout?) -> Void)?
    private var master = false
    private var arrow: NSStatusItem?
    private var spacer: NSStatusItem?
    private var classicSlot: NSStatusItem?
    private var classicTarget: ClassicStatus?
    private var classicWatch: Task<Void,Never>?
    private var forwardingClassic = false
    private var token: AnyObject?
    private var generation = 0
    private var request: Task<Void,Never>?
    private var timeout: Task<Void,Never>?
    private var screenNotice: Task<Void,Never>?
    private var subscriptions = Set<AnyCancellable>()
    private var reorder = MenuBarReorder()
    private var reorderTimer: Timer?
    private var mouseMonitors: [Any] = []
    private var settlement: Task<Void, Never>?
    private var allowed: [String] = []
    private var lastDivider: CGFloat?
    private var driftTicks = 0

    func setAutoHideSeconds(_ seconds: Int) {
        let value = MenuAutoHide.seconds(seconds)
        guard value != autoHideSeconds else { return }
        autoHideSeconds = value
        UserDefaults.standard.set(value, forKey: Self.durationKey)
        if timedOpening { startAutoHide(temporary:stage == .all) }
    }

    private func stopAutoHide() {
        hideTask?.cancel()
        hideTask = nil
        timedOpening = false
    }

    // A timer belongs to the opening, not to an individual asynchronous
    // measurement. A failed scan or interrupted animation must not consume it.
    private func startAutoHide(temporary: Bool = false) {
        stopAutoHide()
        guard enabled, master, temporary || MenuAutoHide.eligible(stage, twoLevels: twoLevels) else { return }
        timedOpening = true
        let seconds = autoHideSeconds
        hideTask = Task { [weak self] in
            var delay = Duration.seconds(seconds)
            var retry = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for:delay) } catch { return }
                guard let self, !Task.isCancelled, self.enabled, self.master, self.timedOpening,
                      !self.folded else { return }
                if self.busy || self.reorder.active || NSEvent.pressedMouseButtons != 0 {
                    delay = .milliseconds(200)
                    continue
                }
                // Keep the working restriction until the replacement succeeds.
                // A hidden menu bar or a transient AX failure may outlast a scan.
                self.transition(to:.closed, retries:0, refresh:true)
                retry = min(4, retry + 1)
                delay = .milliseconds(250 << retry)
            }
        }
    }

    private func revealTemporarily() {
        expand()
        if enabled && master { startAutoHide(temporary:true) }
    }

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
        guard reorderTimer != nil, !forwardingClassic else { return }
        // macOS can finish a reorder entirely in MenuBarAgent, with no
        // mouse-up delivered to the client. Detect a stable divider shift
        // locally; only rescan the bar after it stops moving. Replacing a
        // missing item changes only the separator. Its movement cannot change
        // the pinned side and is never a reason to supersede a click.
        if restricted && !busy && !pressed && !reorder.active, let lastDivider,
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
        if let start = dragStart, reorder.active, abs(start.x - point.x) > 4 { dragged = true }
        switch reorder.sample(pressed: pressed, command: NSEvent.modifierFlags.contains(.command), inBar: inBar) {
        case .none: break
        case .began:
            hideTask?.cancel()
            hideTask = nil
            revealTask?.cancel()
            dragStart = point
            draggedNativeClassic = stage == .all && ClassicStatus.hit(at: point)
            // The previous verification must never undo a new user drag.
            generation += 1
            request?.cancel()
            timeout?.cancel()
            settlement?.cancel()
            busy = false
            paint()
        case .dropped:
            dragStart = nil
            lastDivider = nil
            settleReorder()
            if timedOpening { startAutoHide(temporary:stage == .all) }
        }
    }

    func settleReorder() {
        guard Self.native, !reorder.active, restricted || busy || (twoLevels && dragged) else { return }
        settlement?.cancel()
        let ticket = generation
        settlement = Task { [weak self] in
            // Wait for the actual drop and for the arrow to settle. A later
            // click, drag or disable invalidates the pending snapshot.
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled, let self, self.generation == ticket, !self.reorder.active,
                  self.master && self.enabled else { return }
            self.transition(to: self.goal, retries: 2, refresh: true)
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
        dragged = false
        dragStart = nil
        draggedNativeClassic = false
        driftTicks = 0
    }

    // During an in-place update the launcher can hand off an already
    // folded bar. Never change the user's stored setting on a normal launch.
    func resumeAfterUpdate() {
        guard enabled, master else { return }
        // A normal launch is not an explicit "show all" gesture.
        startAutoHide(temporary:true)
        guard Self.native, CommandLine.arguments.contains("--resume-folded-menu") else { return }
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

    func setTwoLevels(_ flag: Bool) {
        guard Self.native, flag != twoLevels else { return }
        expand()
        twoLevels = flag
        UserDefaults.standard.set(flag,forKey:Self.twoKey)
        startAutoHide(temporary:true)
        configureSeparator()
        paint()
    }

    private func styleSeparator(_ line: NSStatusItem) {
        line.menu = nil
        line.length = 8
        let art = NSImage(size:NSSize(width:8,height:18),flipped:false) { _ in
            NSColor.black.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect:NSRect(x:3.25,y:1.5,width:1.5,height:15),
                         xRadius:0.75,yRadius:0.75).fill()
            return true
        }
        art.isTemplate = true
        line.button?.image = art
        line.button?.target = self
        line.button?.action = #selector(lineClicked)
    }

    private func configureSeparator() {
        guard Self.native else { return }
        guard twoLevels, enabled, master else {
            if let spacer { NSStatusBar.system.removeStatusItem(spacer) }
            spacer = nil
            if !restricted { stopWatching() }
            return
        }
        let name: NSStatusItem.AutosaveName = memory.classicUsesOldSlot == true
            ? "AtollPrioritySeparatorV2" : "AtollPrioritySeparator"
        if let current = spacer, current.autosaveName != name {
            NSStatusBar.system.removeStatusItem(current)
            spacer = nil
        }
        if spacer == nil {
            let line = NSStatusBar.system.statusItem(withLength: 8)
            line.autosaveName = name
            styleSeparator(line)
            spacer = line
        }
        if let spacer, spacer.isVisible == folded { spacer.isVisible = !folded }
        watchReorders()
    }

    // The Classic proxy has its own persistent status item. Never convert a
    // dragged icon back into a separator when collapsing either tier.
    private func setClassic(_ target: ClassicStatus?) {
        guard target !== classicTarget else { return }
        if let target {
            let item: NSStatusItem
            if let classicSlot { item = classicSlot }
            else {
                item = NSStatusBar.system.statusItem(withLength: 18)
                item.autosaveName = memory.classicUsesOldSlot == true
                    ? "AtollPrioritySeparator" : "AtollClassicProxy"
                classicSlot = item
            }
            if !item.isVisible { item.isVisible = true }
            item.button?.image = target.image
            item.button?.toolTip = ClassicStatus.title
            item.button?.setAccessibilityLabel(ClassicStatus.title)
            item.button?.target = self
            item.button?.action = #selector(classicClicked)
            item.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        } else if let item = classicSlot {
            item.menu = nil
            NSStatusBar.system.removeStatusItem(item)
            classicSlot = nil
        }
        classicTarget = target
    }

    @objc private func classicClicked() {
        guard let target = classicTarget, restricted, !busy, !reorder.active,
              NSApp.currentEvent?.modifierFlags.contains(.command) != true else { return }
        let event = NSApp.currentEvent
        let rightButton = event?.type == .rightMouseUp || event?.type == .rightMouseDown
        let rightClick = rightButton || event?.modifierFlags.contains(.control) == true
        if !rightClick && target.openChatBar() { return }

        // The helper has no bundle ID. Release just our current assertion so
        // macOS can host the real item. Keep both the tier and its deadline.
        guard token != nil else { return }
        cancelPending()
        let ticket = generation
        busy = true
        forwardingClassic = true
        request = Task { [weak self] in
            let ready = await ClassicStatus.finishedClick(rightClick:rightButton)
            guard !Task.isCancelled, let self, self.generation == ticket else { return }
            guard ready, let current = self.token else {
                self.retainStage()
                return
            }
            self.classicWatch?.cancel()
            self.setClassic(nil)
            self.token = nil
            AtollReleaseBar(current)
            _ = await target.clickNativeItem(rightClick:rightClick)
            guard !Task.isCancelled, self.generation == ticket else { return }
            let apps = self.allowed
            self.timeout = Task { [weak self] in
                try? await Task.sleep(for:.seconds(4))
                guard !Task.isCancelled, let self, self.generation == ticket, self.busy else { return }
                self.revealTemporarily()
            }
            AtollRequestBar(apps, apps.contains(MenuBarBoundary.inputHost)) { [weak self] handle in
                MainActor.assumeIsolated {
                    guard let self, self.generation == ticket, self.forwardingClassic else {
                        AtollReleaseBar(handle)
                        return
                    }
                    self.timeout?.cancel()
                    guard let handle else { return self.revealTemporarily() }
                    self.token = handle as AnyObject
                    self.forwardingClassic = false
                    self.busy = false
                    self.updateClassic()
                    self.paint()
                }
            }
        }
    }

    private func updateClassic() {
        classicWatch?.cancel()
        classicWatch = nil
        guard restricted, ClassicStatus.requested(stage:stage, first:memory.first,
                    right:rightSide, pinned:memory.classicPinned == true) else {
            setClassic(nil)
            return
        }
        classicWatch = Task { [weak self] in
            // The menu bar can retire the native item ~0.8 s after it
            // acknowledges the fold. Recheck during that handoff only.
            let settlingUntil = ContinuousClock.now + .milliseconds(1600)
            var delay = 75
            while !Task.isCancelled {
                try? await Task.sleep(for:.milliseconds(delay))
                guard !Task.isCancelled, let self, self.restricted else { return }
                if !self.busy && !self.reorder.active && NSEvent.pressedMouseButtons == 0 {
                    self.setClassic(ClassicStatus.replacement(reusing:self.classicTarget))
                }
                delay = self.classicTarget == nil && ContinuousClock.now < settlingUntil ? 75 : 2000
            }
        }
    }

    @objc private func lineClicked() {
        guard NSApp.currentEvent?.modifierFlags.contains(.command) != true else { return }
        toggleSecondary()
    }

    func setEnabled(_ flag: Bool) {
        enabled = flag
        UserDefaults.standard.set(flag,forKey:Self.key)
        update(groupsEnabled:master)
        if flag && stage == .all { startAutoHide(temporary:true) }
    }

    func update(groupsEnabled: Bool) {
        master = groupsEnabled
        guard groupsEnabled && enabled else { stop(); return }
        if arrow == nil {
            let status = NSStatusBar.system.statusItem(withLength: 19)
            status.autosaveName = "AtollFoldArrow"
            arrow = status
            if !status.isVisible { status.isVisible = true }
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
                .sink { [weak self] _ in
                    guard let self, self.restricted || self.timedOpening else { return }
                    self.revealTemporarily()
                }.store(in:&subscriptions)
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
                        if self.restricted && !started.intersection([.microphone, .camera]).isEmpty {
                            self.revealTemporarily()
                        } else {
                            self.paint()
                            // Single-frame screenshots also register as screen sharing.
                            // Mark them immediately, but only expand for sustained capture.
                            if self.restricted && started.contains(.screen) {
                                self.screenNotice = Task { [weak self] in
                                    try? await Task.sleep(for:.milliseconds(900))
                                    guard !Task.isCancelled, let self, self.restricted, self.capture.contains(.screen) else { return }
                                    self.revealTemporarily()
                                }
                            }
                        }
                    }.store(in:&subscriptions)
            }
        }
        configureSeparator()
        paint()
    }

    func stop() {
        expand()
        stopWatching()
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
        let title = menuText(arrowTitle)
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
        if Self.native {
            spacer?.button?.toolTip = menuText(lineTitle)
            spacer?.button?.setAccessibilityLabel(menuText(lineTitle))
        } else { spacer?.button?.title = folded ? "" : "│" }
    }

    @objc private func clicked() {
        guard NSApp.currentEvent?.modifierFlags.contains(.command) != true else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            SettingsWindowController.shared.showWindow()
            DispatchQueue.main.async { NotificationCenter.default.post(name:.openMenuGroups,object:nil) }
        } else if twoLevels && NSApp.currentEvent?.modifierFlags.contains(.option) == true {
            showAll()
        } else { toggle() }
    }

    private func frame(_ item: NSStatusItem?) -> NSRect? {
        guard let button = item?.button, let window = button.window, window.isVisible else { return nil }
        let rect = window.convertToScreen(button.convert(button.bounds,to:nil))
        return rect.isEmpty ? nil : rect
    }

    private func boundary() -> MenuBarBoundary? {
        guard let anchor = frame(arrow), let screen = arrow?.button?.window?.screen,
              let primary = NSScreen.screens.first, let own = Bundle.main.bundleIdentifier else { return nil }
        // The expanded system overflow can extend left of the camera.
        let start = screen.frame.minX
        let strip = CGRect(x:start,y:primary.frame.maxY - anchor.maxY,
                           width:screen.frame.maxX - start,height:anchor.height)
        guard strip.minX < anchor.midX, strip.maxX > anchor.midX else { return nil }
        return MenuBarBoundary(strip:strip,divider:anchor.midX,ownID:own,arrowLabel:menuText(arrowTitle))
    }

    private func separatorBoundary(_ region: MenuBarBoundary) -> MenuBarBoundary? {
        guard twoLevels, !folded, let line = frame(spacer),
              line.midX > region.strip.minX, line.midX < region.divider - 9 else { return nil }
        return MenuBarBoundary(strip:region.strip,divider:line.midX,ownID:region.ownID,arrowLabel:menuText(lineTitle))
    }

    func toggle() {
        guard enabled, master else { return }
        if forwardingClassic { return }
        if busy && goal != stage {
            // A second press while the close glyph is still showing repeats
            // the same request. Never release a pending collapse.
            if goal == .closed { return }
            if folded {
                // The first press hasn't finished opening the priority tier.
                // Invalidate its callback and keep the existing closed token.
                retainStage()
                return
            }
        }
        let next = stage.arrow(twoLevels:twoLevels)
        transition(to:next)
        if !twoLevels && next == .all { startAutoHide() }
    }

    func toggleSecondary() {
        guard enabled, master, twoLevels, !forwardingClassic else { return }
        if busy && goal != stage { return }
        if stage != .all { showAll(); return }
        transition(to:.priority)
    }

    func showAll() {
        guard enabled, master else { return }
        expand()
        guard Self.native, twoLevels, AXIsProcessTrusted(),
              let screen = arrow?.button?.window?.screen ?? NSScreen.screens.first,
              let primary = NSScreen.screens.first else { return }
        let start = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
        let strip = CGRect(x:start, y:primary.frame.maxY - screen.frame.maxY,
                           width:screen.frame.maxX-start,
                           height:max(NSStatusBar.system.thickness,screen.safeAreaInsets.top))
        let ticket = generation
        // Releasing the assertion is asynchronous. Wait for the actual
        // overflow control, then ask it to expand at most once per click.
        revealTask = Task { [weak self] in
            for delay in [95,110,160,220] {
                try? await Task.sleep(for:.milliseconds(delay))
                guard !Task.isCancelled, let self, self.enabled, self.master, self.twoLevels,
                      self.generation == ticket, self.stage == .all,
                      !self.reorder.active, NSEvent.pressedMouseButtons == 0 else { return }
                let button = await MenuBarBoundary.overflowButton(in:strip)
                guard !Task.isCancelled, self.generation == ticket, self.stage == .all,
                      !self.reorder.active, NSEvent.pressedMouseButtons == 0 else { return }
                guard let button else { continue }
                _ = MenuBarBoundary.reveal(button)
                return
            }
        }
    }

    private func cancelPending() {
        forwardingClassic = false
        revealTask?.cancel()
        generation += 1
        request?.cancel()
        timeout?.cancel()
        settlement?.cancel()
        busy = false
    }

    private func retainStage() {
        cancelPending()
        goal = stage
        paint()
    }

    private struct Reading: Equatable {
        let right: MenuBarBoundary.Outcome
        let first: MenuBarBoundary.Outcome?
        let anchor: MenuBarBoundary

        @MainActor static func sample(_ arrow: MenuBarBoundary, _ line: MenuBarBoundary?) async -> Reading? {
            var previous: Reading?
            for iteration in 0..<3 {
                if iteration != 0 { try? await Task.sleep(for:.milliseconds(65)) }
                guard !Task.isCancelled else { return nil }
                guard let actual = await arrow.resolvedArrow() else { previous = nil; continue }
                let right = await actual.read()
                guard !Task.isCancelled else { return nil }
                let through = actual.overflow ? nil : await line?.read()
                let next = Reading(right:right, first:through, anchor:actual)
                if previous == next, next.right != .retry { return next }
                previous = next
            }
            return nil
        }
    }

    private func transition(to next: MenuBarStage, retries: Int = 2, refresh: Bool = false) {
        guard master, enabled else { return }
        if next == .all && !refresh { expand(); return }
        let refresh = refresh || (next == .closed && timedOpening)
        cancelPending()
        notice = nil
        goal = next
        if !Self.native {
            guard let spacer, let line = frame(spacer), let anchor = frame(arrow), line.midX < anchor.midX else {
                if refresh { return retainStage() }
                return fail("按住 ⌘，把分隔线拖到箭头左侧。")
            }
            spacer.length = min(9990,(NSScreen.screens.map(\.frame.width).max() ?? 2048) + 256)
            stage = .closed
            stopAutoHide()
            paint()
            return
        }
        guard AXIsProcessTrusted() else {
            if refresh { return retainStage() }
            return fail("请允许 Dynamic Island for Mac 使用辅助功能来读取菜单栏位置。")
        }
        guard let region = boundary() else {
            if refresh { return retainStage() }
            return fail("未找到箭头，请先展开系统菜单栏。")
        }
        guard Bundle.main.bundleURL.path.hasPrefix("/Applications/") ||
              Bundle.main.bundleURL.path.hasPrefix(NSHomeDirectory()+"/Applications/") else {
            return fail("请从「应用程序」文件夹运行后再折叠。")
        }
        let initial = memory.established != true && memory.first.isEmpty && !memory.main
        let learn = twoLevels && (dragged || (initial && stage == .all))
        let line = learn ? separatorBoundary(region) : nil
        watchReorders()
        let ticket = generation
        busy = true
        paint()
        timeout = Task { [weak self] in
            try? await Task.sleep(for:.seconds(6))
            guard !Task.isCancelled, let self, ticket == self.generation, self.busy else { return }
            if refresh { return self.retainStage() }
            self.fail("系统未能折叠菜单栏，已保持展开。")
        }
        request = Task { [weak self] in
            let sample = await Reading.sample(region,line)
            guard !Task.isCancelled, let self, ticket == self.generation else { return }
            guard let current = self.boundary(), region.matches(current),
                  !learn || (self.separatorBoundary(current).map({ now in line?.matches(now) ?? false }) ?? (line == nil)),
                  let sample, case .keep(let pinned, let mainRight) = sample.right else {
                if retries > 0 {
                    try? await Task.sleep(for:.milliseconds(120))
                    guard !Task.isCancelled, ticket == self.generation else { return }
                    return self.transition(to:next,retries:retries-1,refresh:refresh)
                }
                if refresh { return self.retainStage() }
                return self.fail("菜单栏位置已变动，请重试。")
            }
            let wasDragged = self.dragged
            // A read of an already restricted bar can miss a helper or an
            // overflowed icon. Such a read must never shrink the allow-list.
            // A completed drag or a full, unobstructed scan can change sides.
            var right = Set(pinned)
            if !wasDragged && (self.restricted || sample.anchor.overflow) {
                right.formUnion(self.rightSide)
            }
            let positions = self.groupPositions?() ?? [:]
            self.dragged = false
            var saved = self.memory
            var learnedLine: CGFloat?
            let divider = sample.anchor.divider
            let proxyX = self.frame(self.classicSlot)?.midX
            let nativeOnRight = Set(pinned).contains(ClassicStatus.helper)
            if !sample.anchor.overflow {
                // Earlier builds reused AtollPrioritySeparator for Classic. A
                // separator to the right of the arrow is precisely the stored
                // position of a proxy dragged out of the favorites section.
                if saved.classicUsesOldSlot == nil, self.twoLevels,
                   self.stage == .all, let old = self.frame(self.spacer) {
                    let migrated = old.midX > divider && saved.first.contains(ClassicStatus.helper)
                    saved.classicUsesOldSlot = migrated
                    if migrated { saved.classicPinned = true }
                }
                if nativeOnRight {
                    saved.classicPinned = true
                } else if let proxyX, wasDragged || proxyX > divider {
                    saved.classicPinned = proxyX > divider
                } else if self.stage == .all && wasDragged && self.draggedNativeClassic {
                    saved.classicPinned = false
                }
            }
            self.draggedNativeClassic = false
            // Opening the OS overflow and switching stages repositions
            // unrelated items. Those moves are not a user reorder.
            if learn, let line,
               case .keep(let throughFirst, let throughMain)? = sample.first,
               right.isSubset(of:Set(throughFirst)) {
                var first = Set(throughFirst)
                // An Atoll-owned substitute cannot appear in a native owner
                // scan. A drag of a neighbouring icon must not evict Classic.
                if self.classicSlot != nil && saved.classicPinned != true,
                   let proxyX, proxyX > line.divider { first.formUnion(ClassicStatus.owners) }
                saved.learn(right:right,throughFirst:first,mainRight:mainRight,
                            mainThroughFirst:throughMain,deliberate:wasDragged)
                learnedLine = line.divider
            } else if self.twoLevels && self.folded && wasDragged {
                saved.movedWhileClosed(previous:self.rightSide,right:right)
            }
            if saved.classicPinned == true {
                saved.first.subtract(ClassicStatus.owners)
                saved.deferred.subtract(ClassicStatus.owners)
            } else if wasDragged, let proxyX, proxyX < divider, self.twoLevels,
                      let line, proxyX > line.divider {
                saved.first.formUnion(ClassicStatus.owners)
            }
            if saved != self.memory {
                self.memory = saved
                UserDefaults.standard.set(try? JSONEncoder().encode(saved),forKey:Self.memoryKey)
            }
            if next == .all {
                self.rightSide = right
                if let learnedLine {
                    self.onFoldBoundary?(MenuFoldLayout(groupPositions:positions,stage:.all,arrow:sample.anchor.divider,
                                                        line:learnedLine,learn:true))
                }
                self.timeout?.cancel()
                self.busy = false
                self.paint()
                return
            }
            let apps = saved.visible(next,right:right)
            let showMain = mainRight || (next == .priority && saved.main)
            let layout = MenuFoldLayout(groupPositions:positions,stage:next,arrow:sample.anchor.divider,line:learnedLine,
                                        learn:learnedLine != nil)
            if self.token != nil && self.allowed == apps {
                self.rightSide = right
                self.apply(layout,showMain:showMain)
                return
            }
            AtollRequestBar(apps, apps.contains(MenuBarBoundary.inputHost)) { [weak self] handle in
                MainActor.assumeIsolated {
                    guard let self, self.generation == ticket, self.busy else {
                        AtollReleaseBar(handle)
                        return
                    }
                    guard let handle else {
                        if refresh { return self.retainStage() }
                        return self.fail("系统未能折叠菜单栏，已保持展开。")
                    }
                    let previous = self.token
                    self.token = handle as AnyObject
                    self.allowed = apps
                    self.rightSide = right
                    if let previous { AtollReleaseBar(previous) }
                    self.apply(layout,showMain:showMain)
                    // Check only the pinned side. Priority items can be in
                    // native overflow or belong to a terminated application.
                    if !refresh { self.verify(right,ticket:ticket) }
                }
            }
        }
    }

    private func apply(_ layout: MenuFoldLayout, showMain: Bool) {
        timeout?.cancel()
        let openingFirst = layout.stage == .priority && stage != .priority
        stage = layout.stage
        if folded { stopAutoHide() }
        lastDivider = frame(arrow)?.midX ?? layout.arrow
        hidesMainMenu = !showMain
        onFoldBoundary?(layout)
        if twoLevels { configureSeparator() }
        updateClassic()
        busy = false
        paint()
        if openingFirst { startAutoHide() }
    }

    private func verify(_ pinned: Set<String>, ticket: Int) {
        request = Task { [weak self] in
            var missing = Set<String>()
            for delay in [450,300,440] {
                try? await Task.sleep(for:.milliseconds(delay))
                guard !Task.isCancelled, let self, ticket == self.generation else { return }
                guard let region = self.boundary() else { continue }
                guard let actual = await region.resolvedArrow() else { continue }
                let read = await actual.read()
                guard !Task.isCancelled, ticket == self.generation else { return }
                guard case .keep(let now, _) = read else { continue }
                let lost = pinned.subtracting(now)
                if lost.isEmpty { return }
                if lost == missing {
                    // A pinned app may have quit or moved into overflow
                    // since the click. A verification is not an open gesture.
                    // Refresh once against the new layout, retaining the
                    // last working restriction if the refresh fails.
                    if !self.busy && !self.reorder.active && self.restricted {
                        self.transition(to:self.stage,refresh:true)
                    }
                    return
                }
                missing = lost
            }
        }
    }

    private func expand() {
        stopAutoHide()
        cancelPending()
        screenNotice?.cancel()
        stopWatching()
        allowed = []
        notice = nil
        if let token { AtollReleaseBar(token) }
        token = nil
        hidesMainMenu = false
        stage = .all
        updateClassic()
        goal = .all
        onFoldBoundary?(nil)
        if Self.native {
            if enabled && master && twoLevels { configureSeparator() }
        } else { spacer?.length = 10 }
        paint()
    }

    private func fail(_ key: String) {
        expand()
        // Never cover another app's icon or interrupt an in-progress drag.
        notice = key
        paint()
    }
}
