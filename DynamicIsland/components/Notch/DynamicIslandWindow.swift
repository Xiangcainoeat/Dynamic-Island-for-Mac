// Modified for Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. See NOTICE.
/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import Cocoa
import SwiftTerm
import SwiftUI

class DynamicIslandWindow: NSPanel {
    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: backing,
            defer: flag
        )
        
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        isMovable = false
        
        collectionBehavior = [
            .fullScreenAuxiliary,
            .canJoinAllSpaces,
            .ignoresCycle,
            .stationary,
        ]
        
        isReleasedWhenClosed = false
        level = .mainMenu + 3
        hasShadow = false

        ScreenCaptureVisibilityManager.shared.register(self, scope: .entireInterface)
    }
    
    weak var islandModel: DynamicIslandViewModel?
    weak var islandBoundary: IslandOutsideClick.Boundary?
    private var clickMonitors: [Any] = []

    func observeOutsideClicks(for model: DynamicIslandViewModel) {
        islandModel = model
        model.islandWindow = self
        guard clickMonitors.isEmpty else { return }
        let buttons: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: buttons, handler: { [weak self] event in
            self?.handleMouseDown(event, local: true)
            return event
        }) { clickMonitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: buttons, handler: { [weak self] event in
            self?.handleMouseDown(event, local: false)
        }) { clickMonitors.append(monitor) }
        NotificationCenter.default.addObserver(self, selector: #selector(menuBegan(_:)), name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuEnded(_:)), name: NSMenu.didEndTrackingNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(frontApplicationChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
    }

    @objc private func frontApplicationChanged(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.activationPolicy == .regular, isVisible else { return }
        dismissIsland()
    }

    func handleMouseDown(_ event: NSEvent, local: Bool) {
        guard islandModel?.notchState == .open else { return }
        // A global event was delivered to another process. Its window number
        // and coordinates cannot be interpreted as a local NSWindow hit.
        if local {
            if let hit = event.window, hit !== self {
                if hit.parent === self || hit.sheetParent === self || hit.level == .popUpMenu { return }
            } else {
                let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
                if let boundary = islandBoundary, boundary.window === self, !boundary.bounds.isEmpty {
                    if boundary.containsScreenPoint(point) { cancelCollapse(); return }
                } else if frame.contains(point) {
                    // During a brief remount, do not dismiss a tab being clicked.
                    return
                }
            }
        }
        dismissIsland(beforeLocalClick: local)
    }

    private var trackingMenus = Set<ObjectIdentifier>()
    private var collapsingAfterExit = false

    @objc private func menuBegan(_ notification: Notification) {
        if let menu = notification.object as? NSMenu {
            trackingMenus.insert(ObjectIdentifier(menu))
        }
    }

    @objc private func menuEnded(_ notification: Notification) {
        if let menu = notification.object as? NSMenu {
            trackingMenus.remove(ObjectIdentifier(menu))
        }
    }

    var activeCardKey: String? {
        guard let model = islandModel, model.notchState == .open else { return nil }
        return IslandClosePolicy.key(model.coordinator.currentView, extensionID: model.coordinator.selectedExtensionExperienceID)
    }

    func dismissAfterExit(from key: String, point: NSPoint = NSEvent.mouseLocation,
                          buttons: Int = NSEvent.pressedMouseButtons) {
        guard let model = islandModel, activeCardKey == key, IslandClosePolicy.closesOnExit(key),
              let edge = islandBoundary, edge.window === self, !edge.bounds.isEmpty,
              !edge.containsScreenPoint(point), buttons == 0, trackingMenus.isEmpty,
              attachedSheet == nil, !(childWindows ?? []).contains(where: { $0.isVisible }),
              !model.coordinator.firstLaunch, !model.anyDropZoneTargeting, !model.isAutoCloseSuppressed,
              !model.isBatteryPopoverActive, !model.isClipboardPopoverActive, !model.isColorPickerPopoverActive,
              !model.isStatsPopoverActive, !model.isTimerPopoverActive, !model.isMediaOutputPopoverActive,
              !model.isReminderPopoverActive, !SharingStateManager.shared.preventNotchClose else { return }
        dismissIsland(afterExit: true)
    }

    func pointerReturned(at point: NSPoint = NSEvent.mouseLocation) {
        // A tracking-area remount can synthesize hover without real re-entry.
        guard islandBoundary?.containsScreenPoint(point) == true else { return }
        cancelPointerExitCollapse()
    }

    func prepareCompactLayout() -> Bool {
        collapsingAfterExit = false
        return (contentView as? IslandSurface)?.prepareCompactLayout() == true
    }

    func cancelPointerExitCollapse() {
        if collapsingAfterExit { cancelCollapse() }
    }

    func cancelCollapse() {
        collapsingAfterExit = false
        (contentView as? IslandSurface)?.cancelCollapse()
    }

    func dismissIsland(beforeLocalClick: Bool = false, afterExit: Bool = false) {
        guard let model = islandModel, model.notchState == .open else { return }
        let surface = contentView as? IslandSurface
        if surface?.isCollapsing == true {
            // Clicking e.g. a settings toggle can also remove the current tab.
            // That must not cancel an explicit click-outside dismissal.
            if !afterExit { collapsingAfterExit = false }
            return
        }
        collapsingAfterExit = afterExit
        model.coordinator.suppressHoverOpen(for: 0.55)
        if !afterExit && (firstResponder is LocalProcessTerminalView || firstResponder is NSTextView) {
            makeFirstResponder(nil)
        }
        guard let surface, let boundary = islandBoundary, boundary.window === self else {
            model.close()
            return
        }
        let rect = surface.convert(boundary.bounds, from: boundary)
        let size = CGSize(width: model.closedNotchSize.width, height: max(1, model.effectiveClosedNotchHeight))
        surface.collapse(from: rect, to: size) { [weak self, weak model] in
            guard let self, let model, model.notchState == .open else { return }
            if self.firstResponder is LocalProcessTerminalView || self.firstResponder is NSTextView {
                self.makeFirstResponder(nil)
            }
            var tx = Transaction(animation: nil)
            tx.disablesAnimations = true
            withTransaction(tx) { model.close() }
        }
        // Submit the mask before a sidebar navigation or slider starts tracking
        // on this app's main thread. The original event is still delivered once.
        if beforeLocalClick, surface.isCollapsing { CATransaction.flush() }
    }

    static func dismissOpenIslands() {
        for case let panel as DynamicIslandWindow in NSApp.windows {
            panel.dismissIsland(beforeLocalClick: true)
        }
    }

    override func close() {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors.removeAll()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self, name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSMenu.didEndTrackingNotification, object: nil)
        trackingMenus.removeAll()
        cancelCollapse()
        if islandModel?.islandWindow === self { islandModel?.islandWindow = nil }
        islandModel = nil
        super.close()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
           event.charactersIgnoringModifiers?.lowercased() == "c",
           let terminal = firstResponder as? LocalProcessTerminalView {
            // SwiftTerm clears the pasteboard even without a selection. Consume
            // Cmd+C locally and leave Ctrl+C to the running shell.
            if terminal.selectionActive, let text = terminal.getSelection(), !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override var canBecomeKey: Bool {
        true
    }
    
    override var canBecomeMain: Bool {
        true
    }

}
