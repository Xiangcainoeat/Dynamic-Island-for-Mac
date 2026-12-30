// Added for Dynamic Island for Mac 1.3.9, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import ApplicationServices
import os.log

// Classic's menu is owned by a standalone executable with no bundle ID.
// MenuBarAgent hides it even when its parent app and signing ID are allowed.
// Keep the native item whenever possible. Bridge only missing priority or pinned items.
@MainActor final class ClassicStatus {
    private static let log = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "Atoll", category:"ClassicStatus")
    static let host = "com.openai.chat"
    static let helper = "ChatGPTHelper"
    static let owners: Set<String> = [host, helper]
    static let title = "ChatGPT Classic"
    let owner: NSRunningApplication
    let image: NSImage
    private let barItem: AXUIElement

    static func requested(stage: MenuBarStage, first: Set<String>, right: Set<String>, pinned: Bool) -> Bool {
        guard stage != .all else { return false }
        return pinned || right.contains(helper) || (stage == .priority && first.isSuperset(of:owners))
    }

    static func hit(at point: CGPoint) -> Bool {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first else { return false }
        var element: AXUIElement?
        var pid: pid_t = 0
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),
                  Float(point.x), Float(primary.frame.maxY - point.y), &element) == .success,
              let element, AXUIElementGetPid(element, &pid) == .success else { return false }
        return NSRunningApplication(processIdentifier:pid)?.executableURL?.lastPathComponent == helper
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else { return nil }
        return value
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func nativeItem(_ app: NSRunningApplication) -> (item: AXUIElement, frame: CGRect, visible: Bool)? {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(ax,0.09)
        guard let bar = attribute(ax,kAXExtrasMenuBarAttribute),
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return nil }
        let items = children(bar as! AXUIElement)
        guard items.count == 1, let item = items.first,
              attribute(item,kAXRoleAttribute) as? String == kAXMenuBarItemRole,
              attribute(item,kAXEnabledAttribute) as? Bool == true,
              let value = attribute(item,"AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue,.cgRect,&rect), !rect.isEmpty else { return nil }
        // Hidden menu extras retain their old AX frames. A live hit on the
        // helper itself at that position proves the system already shows it.
        var hit: AXUIElement?
        var pid: pid_t = 0
        let visible = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),
            Float(rect.midX), Float(rect.midY), &hit) == .success && hit.map {
                AXUIElementGetPid($0, &pid) == .success && pid == app.processIdentifier &&
                CFEqual($0, item)
            } == true
        return (item, rect, visible)
    }

    static func replacement(reusing old: ClassicStatus?) -> ClassicStatus? {
        guard AXIsProcessTrusted() else { return nil }
        let app: NSRunningApplication
        if let old, !old.owner.isTerminated { app = old.owner }
        else {
            guard let running = NSWorkspace.shared.runningApplications.first(where:{
                $0.bundleIdentifier == nil && $0.executableURL?.lastPathComponent == helper &&
                !$0.isTerminated
            }) else { return nil }
            app = running
        }
        guard let native = nativeItem(app), !native.visible else { return nil }
        let item = native.item
        if let old, old.owner == app, CFEqual(old.barItem,item) { return old }
        guard let path = app.executableURL,
              let bundle = Bundle(url:path.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()),
              bundle.bundleIdentifier == host,
              bundle.resourceURL?.appendingPathComponent(helper).standardizedFileURL == path.standardizedFileURL,
              let icon = bundle.image(forResource:"MenuBarIcon")?.copy() as? NSImage else { return nil }
        icon.isTemplate = true
        icon.size = NSSize(width:18,height:17)
        return ClassicStatus(app, item, icon)
    }

    private init(_ app: NSRunningApplication, _ item: AXUIElement, _ icon: NSImage) {
        owner = app
        barItem = item
        image = icon
    }

    // Once the helper has built its own menu it can run this native
    // command even when macOS has taken its status item off screen.
    func openChatBar() -> Bool {
        guard !owner.isTerminated, AXIsProcessTrusted(),
              let item = Self.nativeItem(owner)?.item,
              let menu = Self.children(item).first(where: {
                  Self.attribute($0,kAXRoleAttribute) as? String == kAXMenuRole
              }) else { return false }
        let labels: Set<String> = ["Open Chat Bar", "打开聊天栏", "打開聊天列"]
        for action in Self.children(menu) {
            var pid: pid_t = 0
            guard Self.attribute(action,kAXRoleAttribute) as? String == kAXMenuItemRole,
                  let label = Self.attribute(action,kAXTitleAttribute) as? String,
                  labels.contains(label), Self.attribute(action,kAXEnabledAttribute) as? Bool == true,
                  AXUIElementGetPid(action,&pid) == .success, pid == owner.processIdentifier else { continue }
            // A timeout is ambiguous. Don't replay an action already sent.
            let result = AXUIElementPerformAction(action,kAXPressAction as CFString)
            return result == .success || result == .cannotComplete
        }
        return false
    }

    // The status bar can deliver the original mouse-up action before the
    // global button mask changes. Let that same button finish releasing.
    static func finishedClick(rightClick: Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(450)
        let original = rightClick ? 2 : 1
        while !Task.isCancelled {
            let pressed = NSEvent.pressedMouseButtons
            if pressed == 0 { return true }
            guard pressed == original, ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for:.milliseconds(12))
        }
        return false
    }

    // Classic handles left and right clicks differently. AXPress reports success
    // without opening its chat bar. Let the real status item handle the mouse
    // gesture, only after two live hits on the same item at the same position.
    func clickNativeItem(rightClick: Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(1300)
        var ready = deadline
        var previous: CGRect?
        while !Task.isCancelled, !owner.isTerminated, ContinuousClock.now < deadline {
            guard NSEvent.pressedMouseButtons == 0 else {
                os_log("Cancelled native click due to a new mouse gesture",log:Self.log)
                return false
            }
            if let current = Self.nativeItem(owner), current.visible {
                // The hit test becomes valid before the menu-bar scene
                // accepts events. Let its animation settle, then revalidate.
                if previous != current.frame {
                    ready = ContinuousClock.now + .milliseconds(150)
                } else if ContinuousClock.now >= ready {
                    let point = CGPoint(x:current.frame.midX, y:current.frame.midY)
                    return await click(point, item:current.item, rightClick:rightClick)
                }
                previous = current.frame
            } else { previous = nil }
            try? await Task.sleep(for:.milliseconds(18))
        }
        if !Task.isCancelled { os_log("Native item not available after reveal",log:Self.log) }
        return false
    }

    private func click(_ point: CGPoint, item: AXUIElement, rightClick: Bool) async -> Bool {
        let source = CGEventSource(stateID:.privateState)
        let button: CGMouseButton = rightClick ? .right : .left
        guard let down = CGEvent(mouseEventSource:source, mouseType:rightClick ? .rightMouseDown : .leftMouseDown,
                                 mouseCursorPosition:point, mouseButton:button),
              let up = CGEvent(mouseEventSource:source, mouseType:rightClick ? .rightMouseUp : .leftMouseUp,
                               mouseCursorPosition:point, mouseButton:button),
              let origin = CGEvent(source:nil)?.location,
              !Task.isCancelled, !owner.isTerminated else { return false }
        for event in [down, up] {
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value:1)
        }
        guard let live = Self.nativeItem(owner), live.visible, CFEqual(live.item,item),
              live.frame.contains(point), NSEvent.pressedMouseButtons == 0 else { return false }
        down.post(tap:.cghidEventTap)
        try? await Task.sleep(for:.milliseconds(45))
        up.post(tap:.cghidEventTap)
        try? await Task.sleep(for:.milliseconds(32))
        // Never move the cursor back if the user has already moved on.
        if let cursor = CGEvent(source:nil)?.location, abs(cursor.x - point.x) < 1,
           abs(cursor.y - point.y) < 1, NSEvent.pressedMouseButtons == 0 {
            CGWarpMouseCursorPosition(origin)
        }
        // Applying the filter while Classic tracks its menu dismisses it.
        // Wait only for that native menu, without copying labels or actions.
        if rightClick {
            var opened = false
            let deadline = ContinuousClock.now + .milliseconds(600)
            while !Task.isCancelled, !owner.isTerminated {
                let tracking = Self.attribute(item,kAXSelectedAttribute) as? Bool == true ||
                    Self.children(item).contains { menu in
                        guard Self.attribute(menu,kAXRoleAttribute) as? String == kAXMenuRole,
                              let frame = Self.attribute(menu,"AXFrame"),
                              CFGetTypeID(frame) == AXValueGetTypeID() else { return false }
                        var rect = CGRect.zero
                        return AXValueGetValue(frame as! AXValue,.cgRect,&rect) && !rect.isEmpty
                    }
                if tracking && !opened {
                    opened = true
                    os_log("Native context menu opened",log:Self.log)
                } else if !tracking && (opened || ContinuousClock.now >= deadline) { break }
                try? await Task.sleep(for:.milliseconds(opened ? 140 : 45))
            }
            if !opened && !Task.isCancelled { os_log("Native context menu did not stay open",log:Self.log) }
            return opened
        }
        return true
    }
}
