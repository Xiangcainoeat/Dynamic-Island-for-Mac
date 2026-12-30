// Modified for Dynamic Island for Mac 1.3.9, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import ApplicationServices
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let localMenuGroups = Self("localMenuGroups")
}

extension Notification.Name {
    static let openMenuGroups = Notification.Name("AtollLocal.openMenuGroups")
}

@MainActor
final class MenuBarGroupController: NSObject, NSMenuDelegate {
    static let shared = MenuBarGroupController()
    private let store = MenuGroupsStore.shared
    private var items: [UUID: NSStatusItem] = [:]
    private var tracking: [UUID: NSTrackingArea] = [:]
    private var order: [UUID] = []
    private var last: [UUID: MenuItemStatus] = [:]
    private var watchTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var menu: NSMenu?
    private var hoverMenu: NSMenu?
    private var hoverExitTimer: Timer?
    private let fold = MenuBarFold.shared
    private var foldedItems = Set<UUID>()
    private var refreshPending = false
    private var shortcutEnabled = false

    func start() {
        KeyboardShortcuts.onKeyDown(for: .localMenuGroups) { [weak self] in
            guard let self, self.store.config.enabled else { return }
            self.settings()
        }
        KeyboardShortcuts.disable(.localMenuGroups)
        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            events.addObserver(self, selector: #selector(runningChanged(_:)), name: name, object: nil)
        }
        fold.groupPositions = { [weak self] in
            guard let self else { return [:] }
            var positions: [UUID: CGFloat] = [:]
            for (id, item) in self.items where item.isVisible {
                let rect = self.frame(id)
                if !rect.isEmpty { positions[id] = rect.midX }
            }
            return positions
        }
        fold.onFoldBoundary = { [weak self] layout in
            guard let self else { return }
            // Our groups share a bundle ID. Keep their individual membership
            // by stable group ID, including groups that have no window now.
            let key = MenuBarFold.key + ".priorityGroups"
            var first = Set(UserDefaults.standard.stringArray(forKey:key) ?? [])
            let original = first
            let hidden = Set(self.items.keys.filter { id in
                guard let layout else { return false }
                let position = layout.groupPositions[id]
                if let x = position, layout.learn, let line = layout.line {
                    if x > line && x < layout.arrow { first.insert(id.uuidString) }
                    else { first.remove(id.uuidString) }
                }
                if layout.stage == .all { return false }
                if let x = position, x >= layout.arrow { return false }
                if layout.stage == .priority && first.contains(id.uuidString) { return false }
                // No frame means the window may be mid-reflow. Preserve its
                // last fold decision rather than hiding a visible pinned group.
                return position != nil || self.foldedItems.contains(id)
            })
            if first != original { UserDefaults.standard.set(first.sorted(),forKey:key) }
            guard hidden != self.foldedItems else { return }
            self.foldedItems = hidden
            self.render(force:true)
        }
        store.onUpdate = { [weak self] in self?.reconcile() }
        reconcile()
        fold.resumeAfterUpdate()
        if store.config.enabled && store.config.showOnLaunch {
            DispatchQueue.main.async { self.settings() }
        }
    }

    @objc private func runningChanged(_ event: Notification) {
        guard store.config.enabled, let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let id = app.bundleIdentifier, store.config.groups.contains(where: { $0.app?.id == id }) else { return }
        var running = MenuDockBadges.runningIDs(store.config)
        if event.name == NSWorkspace.didLaunchApplicationNotification {
            running.insert(id)
        } else if !NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
            !$0.isTerminated && $0.processIdentifier != app.processIdentifier
        }) {
            running.remove(id)
        }
        if running != store.activity.running {
            store.activity.running = running
            render()
        }
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        KeyboardShortcuts.disable(.localMenuGroups)
        shortcutEnabled = false
        fold.stop()
        fold.onFoldBoundary = nil
        fold.groupPositions = nil
        store.onUpdate = nil
        watchTask?.cancel()
        watchTask = nil
        resetItems()
    }

    private func resetItems() {
        hoverExitTimer?.invalidate()
        hoverExitTimer = nil
        hoverMenu = nil
        menu?.cancelTracking()
        menu = nil
        hoverTask?.cancel()
        recoveryTask?.cancel()
        if store.iconsMissing { store.iconsMissing = false }
        for (id, item) in items {
            if let area = tracking[id] { item.button?.removeTrackingArea(area) }
            item.menu?.delegate = nil
            item.menu = nil
            NSStatusBar.system.removeStatusItem(item)
        }
        items.removeAll()
        tracking.removeAll()
        last.removeAll()
        order.removeAll()
    }

    private func reconcile() {
        hoverTask?.cancel()
        let config = store.config
        fold.update(groupsEnabled: config.enabled)
        watchTask?.cancel()
        watchTask = nil
        if shortcutEnabled != config.enabled {
            shortcutEnabled = config.enabled
            if config.enabled { KeyboardShortcuts.enable(.localMenuGroups) }
            else { KeyboardShortcuts.disable(.localMenuGroups) }
        }
        guard config.enabled else {
            resetItems()
            if store.activity != MenuActivity() { store.activity = MenuActivity() }
            return
        }
        let roots = config.children(nil).filter(\.enabled)
        if roots.map(\.id) != order { resetItems() }
        order = roots.map(\.id)
        for (index, node) in roots.enumerated().reversed() {
            let item: NSStatusItem
            if let saved = items[node.id] { item = saved }
            else {
                item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.autosaveName = NSStatusItem.AutosaveName("LocalMenuSlot-\(index)")
                items[node.id] = item
            }
            guard let button = item.button else { continue }
            if node.isGroup {
                // Bind the root menu to its status item. AppKit accounts for the actual menu
                // bar, the notch and the active display when tracking a status-bar menu.
                if item.menu == nil {
                    let popup = makeMenu(node)
                    popup.delegate = self
                    item.menu = popup
                }
            } else {
                button.target = self
                button.action = #selector(clicked(_:))
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            }
            button.toolTip = node.title
            button.setAccessibilityLabel(node.title)
            if (config.hover && node.isGroup || config.refresh == 0) && tracking[node.id] == nil {
                let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                          owner: self, userInfo: ["id": node.id])
                button.addTrackingArea(area)
                tracking[node.id] = area
            } else if config.refresh != 0 && (!config.hover || !node.isGroup), let area = tracking.removeValue(forKey: node.id) {
                button.removeTrackingArea(area)
            }
        }
        let running = MenuDockBadges.runningIDs(config)
        if store.activity.running != running { store.activity.running = running }
        if !config.unread { store.activity.counts = [:]; store.activity.dots = [] }
        render(force: true)
        guard !roots.isEmpty else { return }
        watchTask = Task { [weak self] in
            // Coalesce edits to a group name or its appearance.
            try? await Task.sleep(for: .milliseconds(180))
            while !Task.isCancelled {
                var state = await Task.detached(priority: .utility) { MenuDockBadges.read(config) }.value
                guard !Task.isCancelled, let self else { return }
                // A launch or quit may have happened while Dock was responding.
                state.running = self.store.activity.running
                if self.store.activity != state {
                    self.store.activity = state
                    self.render()
                }
                if config.refresh == 0 { return }
                try? await Task.sleep(for: .seconds(config.refresh))
            }
        }
    }

    private func checkVisibility() {
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.store.config.enabled else { return }
            let expected = self.order.filter { self.last[$0]?.visibility != .hide && !self.foldedItems.contains($0) }
            let missing = !expected.isEmpty && expected.allSatisfy { self.frame($0).isEmpty }
            if missing != self.store.iconsMissing { self.store.iconsMissing = missing }
        }
    }

    private func render(force: Bool = false) {
        guard menu == nil else { refreshPending = true; return }
        checkVisibility()
        let config = store.config
        var appeared = false
        for (id, item) in items {
            guard let button = item.button, let node = config.group(id) else { continue }
            let state = store.activity.status(node, config)
            let old = last[id]
            guard force || old != state else { continue }
            last[id] = state
            let visible = state.visibility != .hide && !foldedItems.contains(id)
            if visible && (old == nil || old?.visibility == .hide) { appeared = true }
            if item.isVisible != visible { item.isVisible = visible }
            button.imageScaling = .scaleNone
            button.image = MenuBadgeArt.statusImage(node, state: state, config: config)
            button.alphaValue = state.visibility == .dim ? 0.38 : 1
            button.wantsLayer = true
            button.layer?.removeAnimation(forKey: "menuAttention")
            if let old, state.count > old.count || (state.dot && !old.dot),
               config.attention != .off, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let pulse = CAKeyframeAnimation(keyPath: "opacity")
                pulse.values = config.attention == .twice ? [1, 0.15, 1, 0.15, 1] : [1, config.attention == .pulse ? 0.55 : 0.12, 1]
                pulse.duration = config.attention == .pulse ? 1.35 : 0.75
                pulse.repeatCount = 2
                pulse.calculationMode = .cubic
                button.layer?.add(pulse, forKey: "menuAttention")
            }
        }
        if appeared && fold.stage != .all && !fold.busy { fold.settleReorder() }
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        hoverTask?.cancel()
        guard let id = items.first(where: { $0.value.button === sender })?.key, let node = store.config.group(id) else { return }
        let event = NSApp.currentEvent
        let context = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if context, let item = items[id], item.menu == nil {
            let popup = makeMenu(node, context: true)
            popup.delegate = self
            item.menu = popup
            sender.performClick(nil)
            // Some system configurations decline menu tracking before menuWillOpen.
            if menu !== popup { restoreButton(item, menu: popup) }
        }
        else { open(node, toggle: store.config.hideOnRepeat) }
    }

    private func frame(_ id: UUID) -> NSRect {
        guard let button = items[id]?.button, let window = button.window, window.isVisible else { return .zero }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        guard let id = event.trackingArea?.userInfo?["id"] as? UUID, menu == nil else { return }
        if store.config.refresh == 0 { reconcile() }
        scheduleHover(id)
    }

    private func scheduleHover(_ id: UUID) {
        guard store.config.hover, store.config.group(id)?.isGroup == true,
              NSEvent.pressedMouseButtons == 0, !NSEvent.modifierFlags.contains(.command) else { return }
        let delay = store.config.hoverDelay
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled, let self, self.menu == nil, self.store.config.hover,
                  NSEvent.pressedMouseButtons == 0, !NSEvent.modifierFlags.contains(.command),
                  let node = self.store.config.group(id),
                  self.frame(id).contains(NSEvent.mouseLocation) else { return }
            guard let item = self.items[node.id], let popup = item.menu else { return }
            self.hoverMenu = popup
            item.button?.performClick(nil)
            if self.menu !== popup { self.hoverMenu = nil }
        }
    }
    @objc(mouseExited:) func mouseExited(with event: NSEvent) { hoverTask?.cancel() }

    private func restoreButton(_ item: NSStatusItem, menu: NSMenu) {
        guard item.menu === menu else { return }
        menu.delegate = nil
        item.menu = nil
        item.button?.target = self
        item.button?.action = #selector(clicked(_:))
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    func menuNeedsUpdate(_ popup: NSMenu) {
        guard menu !== popup, let id = items.first(where: { $0.value.menu === popup })?.key,
              let node = store.config.group(id), node.isGroup else { return }
        let event = NSApp.currentEvent
        let rightClick = event?.type == .rightMouseDown || event?.type == .rightMouseUp
        let context = hoverMenu !== popup && (rightClick || event?.modifierFlags.contains(.control) == true)
        let newMenu = makeMenu(node, context: context)
        popup.removeAllItems()
        for row in newMenu.items {
            newMenu.removeItem(row)
            popup.addItem(row)
        }
    }

    func menuWillOpen(_ popup: NSMenu) {
        guard let (id, item) = items.first(where: { $0.value.menu === popup }), let button = item.button,
              let node = store.config.group(id) else { return }
        hoverTask?.cancel()
        menu = popup
        if popup === hoverMenu {
            let anchor = frame(node.id)
            let size = popup.size
            let screen = button.window?.screen?.frame ?? anchor
            let bounds = NSRect(x: min(anchor.minX, screen.maxX - size.width - 6), y: anchor.minY-size.height-6,
                                width: size.width, height: size.height+6).insetBy(dx: -6, dy: -6)
            var outside = 0
            let tick = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let popup = self.menu else { return }
                    let point = NSEvent.mouseLocation
                    if !anchor.contains(point), let next = self.order.first(where: {
                        $0 != id && self.store.config.group($0)?.isGroup == true && self.frame($0).contains(point)
                    }) {
                        popup.cancelTracking()
                        DispatchQueue.main.async { [weak self] in self?.scheduleHover(next) }
                        return
                    }
                    // Submenus may open to either side depending on available screen space.
                    var region = bounds
                    var child = popup.highlightedItem?.submenu
                    while let submenu = child {
                        region = region.insetBy(dx: -submenu.size.width - 12, dy: -submenu.size.height)
                        child = submenu.highlightedItem?.submenu
                    }
                    outside = anchor.contains(point) || (point.y <= bounds.maxY && region.contains(point)) ? 0 : outside + 1
                    if outside >= 3 { popup.cancelTracking() }
                }
            }
            RunLoop.main.add(tick, forMode: .common)
            RunLoop.main.add(tick, forMode: .eventTracking)
            hoverExitTimer = tick
        }
    }

    func menuDidClose(_ popup: NSMenu) {
        guard popup === menu else { return }
        hoverExitTimer?.invalidate()
        hoverExitTimer = nil
        hoverMenu = nil
        menu = nil
        if let (id, item) = items.first(where: { $0.value.menu === popup }), store.config.group(id)?.isGroup == false {
            // Let AppKit deliver the chosen menu action before removing its temporary menu.
            DispatchQueue.main.async { [weak self] in self?.restoreButton(item, menu: popup) }
        }
        if refreshPending { refreshPending = false; render(force: true) }
    }

    private func makeMenu(_ node: MenuAppGroup, context: Bool = false, top: Bool = true) -> NSMenu {
        let result = NSMenu()
        result.autoenablesItems = false
        if top { result.minimumWidth = 162 }
        func add(_ text: String, _ action: Selector, _ value: UUID? = nil, key: String = "") -> NSMenuItem {
            let row = result.addItem(withTitle: text, action: action, keyEquivalent: key)
            row.target = self
            row.representedObject = value
            return row
        }
        if node.isGroup {
            for child in store.config.children(node.id).filter(\.enabled) {
                let state = store.activity.status(child, store.config)
                let needsDot = state.dot || (state.count > 0 && child.badge != .text)
                let title = state.count > 0 && child.showCount && child.badge != .dot
                    ? "\(child.title) (\(state.count))" : child.title + (needsDot ? "  •" : "")
                let row = add(title, #selector(openItem(_:)), child.id)
                // The menu row uses the app's actual Finder icon. Only the bar uses a template.
                let native = child.app?.icon ?? child.folder.map { NSWorkspace.shared.icon(forFile: $0) }
                let icon = (native ?? child.image).copy() as? NSImage
                if native != nil { icon?.isTemplate = false }
                icon?.size = NSSize(width: 16, height: 16)
                row.image = icon
                if child.isGroup { row.submenu = makeMenu(child, top: false) }
            }
            if result.items.isEmpty { _ = add(menuText("尚未添加应用"), #selector(settings)).isEnabled = false }
        } else if context {
            _ = add(menuText("打开"), #selector(openItem(_:)), node.id)
            if let app = node.app, let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.id).first {
                _ = add(running.isHidden ? menuText("显示") : menuText("隐藏"), #selector(toggleApp(_:)), node.id)
                _ = add(menuText("退出") + " " + node.title, #selector(quitApp(_:)), node.id)
            }
            if node.trash { _ = add(menuText("清倒废纸篓…"), #selector(emptyTrash)).isEnabled = store.activity.trashFull != false }
            else { _ = add(menuText("在访达中显示"), #selector(reveal(_:)), node.id) }
        }
        if top {
            result.addItem(.separator())
            if context {
                _ = add(node.pinned ? menuText("取消固定") : menuText("固定到菜单栏"), #selector(pin(_:)), node.id)
            }
            if context && !node.isShortcut {
                _ = add(store.config.unread ? menuText("关闭未读角标") : menuText("开启未读角标"), #selector(toggleUnread))
            }
            _ = add(menuText("设置") + "…", #selector(settings), key: ",")
            _ = add(menuText("关闭菜单栏分组"), #selector(disable))
        }
        return result
    }

    @objc private func settings() {
        SettingsWindowController.shared.showWindow()
        DispatchQueue.main.async { NotificationCenter.default.post(name: .openMenuGroups, object: nil) }
    }
    @objc private func toggleUnread() { store.config.unread.toggle() }
    @objc private func disable() { store.config.enabled = false }
    @objc private func pin(_ row: NSMenuItem) {
        if let id = row.representedObject as? UUID { store.config.edit(id) { $0.pinned.toggle() } }
    }
    @objc private func openItem(_ row: NSMenuItem) {
        if let node = store.config.group(row.representedObject as? UUID) { open(node, toggle: false) }
    }
    @objc private func reveal(_ row: NSMenuItem) {
        guard let node = store.config.group(row.representedObject as? UUID),
              let url = node.app?.url ?? node.folder.map({ URL(fileURLWithPath: $0) }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    @objc private func toggleApp(_ row: NSMenuItem) {
        guard let node = store.config.group(row.representedObject as? UUID), let id = node.app?.id,
              let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first else { return }
        if running.isHidden { open(node, toggle: false) } else { running.hide() }
    }
    @objc private func quitApp(_ row: NSMenuItem) {
        guard let id = store.config.group(row.representedObject as? UUID)?.app?.id else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.terminate()
    }
    private func open(_ node: MenuAppGroup, toggle: Bool) {
        if node.trash { performTrash(false); return }
        if let folder = node.folder {
            let url = URL(fileURLWithPath: folder)
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey,.isPackageKey]))?.isDirectory == true,
                  (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true,
                  NSWorkspace.shared.open(url) else { error(menuText("无法打开文件夹，请检查位置。")); return }
            return
        }
        guard let app = node.app, let url = app.url else { error(menuText("找不到应用，请重新添加。")); return }
        if toggle, let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.id).first,
           running.isActive { running.hide(); return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, failure in
            if failure != nil { self.error(menuText("打开失败，请检查应用是否可用。")) }
        }
    }

    @objc private func emptyTrash() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = menuText("清倒废纸篓？")
        alert.informativeText = menuText("此操作会永久删除废纸篓中的所有项目，无法撤销。")
        alert.addButton(withTitle: menuText("取消"))
        alert.addButton(withTitle: menuText("清倒废纸篓"))
        if alert.runModal() == .alertSecondButtonReturn { performTrash(true) }
    }
    private func performTrash(_ empty: Bool) {
        Task {
            if !(await MenuDockBadges.trash(empty: empty)) {
                error(menuText("请检查辅助功能权限，或在程序坞中打开废纸篓。"))
            }
        }
    }
    private func error(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }
}
