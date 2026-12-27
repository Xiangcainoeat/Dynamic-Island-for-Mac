// Added for Dynamic Island for Mac 1.3.9, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import ApplicationServices

// Classic's menu is owned by a standalone executable with no bundle ID.
// MenuBarAgent hides it even when its parent app and signing ID are allowed.
// Keep the native item whenever possible. Only bridge the missing priority item.
@MainActor final class ClassicStatus: NSObject, NSMenuDelegate {
    static let host = "com.openai.chat"
    static let helper = "ChatGPTHelper"
    static let owners: Set<String> = [host, helper]
    static let title = "ChatGPT Classic"
    let owner: NSRunningApplication
    let image: NSImage
    private let hostURL: URL
    private let barItem: AXUIElement

    static func requested(first: Set<String>, right: Set<String>) -> Bool {
        first.isSuperset(of:owners) && right.isDisjoint(with:owners)
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success else { return nil }
        return value
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element,kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func missingItem(_ app: NSRunningApplication) -> AXUIElement? {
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
        if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(),Float(rect.midX),
                Float(rect.midY),&hit) == .success, let hit,
           AXUIElementGetPid(hit,&pid) == .success, pid == app.processIdentifier { return nil }
        return item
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
        guard let item = missingItem(app) else { return nil }
        if let old, old.owner == app, CFEqual(old.barItem,item) { return old }
        guard let path = app.executableURL,
              let bundle = Bundle(url:path.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()),
              bundle.bundleIdentifier == host,
              bundle.resourceURL?.appendingPathComponent(helper).standardizedFileURL == path.standardizedFileURL,
              let icon = bundle.image(forResource:"MenuBarIcon")?.copy() as? NSImage else { return nil }
        icon.isTemplate = true
        icon.size = NSSize(width:18,height:17)
        return ClassicStatus(app,item,icon,bundle.bundleURL)
    }

    private init(_ app: NSRunningApplication, _ item: AXUIElement, _ icon: NSImage, _ url: URL) {
        owner = app
        barItem = item
        image = icon
        hostURL = url
        super.init()
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu(title:Self.title)
        menu.delegate = self
        return menu
    }

    // A press on the hidden extra itself succeeds without opening a menu.
    // Build only on demand from the helper's actual menu. No menu contents
    // are persisted and no actions are sent until the user chooses a row.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        if !owner.isTerminated, let source = Self.children(barItem).first(where:{
            Self.attribute($0,kAXRoleAttribute) as? String == kAXMenuRole
        }) { populate(menu,from:source,depth:0) }
        if menu.items.isEmpty {
            let row = menu.addItem(withTitle:Self.title,action:#selector(openHost),keyEquivalent:"")
            row.target = self
        }
    }

    private static let labels = [
        "Open ChatGPT Window":"打开 ChatGPT 窗口", "Open Chat Bar":"打开聊天栏",
        "Settings…":"设置…", "Check for updates…":"检查更新…",
        "Show in Menu Bar":"在菜单栏显示", "Always":"始终显示",
        "When app is running":"仅在应用运行时显示", "Never":"从不显示", "Quit":"退出 ChatGPT Classic"
    ]

    private func populate(_ menu: NSMenu, from element: AXUIElement, depth: Int) {
        guard depth < 3 else { return }
        menu.autoenablesItems = false
        for item in Self.children(element).prefix(40) {
            guard Self.attribute(item,kAXRoleAttribute) as? String == kAXMenuItemRole,
                  let title = Self.attribute(item,kAXTitleAttribute) as? String else { continue }
            if title.isEmpty { menu.addItem(.separator()); continue }
            let label = Self.labels[title].map { menuText($0) } ?? title
            let row = menu.addItem(withTitle:label,action:#selector(choose(_:)),keyEquivalent:"")
            row.isEnabled = Self.attribute(item,kAXEnabledAttribute) as? Bool == true
            if let mark = Self.attribute(item,kAXMenuItemMarkCharAttribute) as? String, !mark.isEmpty {
                row.state = .on
            }
            if let sub = Self.children(item).first(where:{
                Self.attribute($0,kAXRoleAttribute) as? String == kAXMenuRole
            }) {
                let child = NSMenu(title:label)
                populate(child,from:sub,depth:depth+1)
                row.submenu = child
            } else {
                row.target = self
                row.representedObject = Choice(element:item,title:title)
            }
        }
    }

    private struct Choice {
        let element: AXUIElement
        let title: String
    }
    @objc private func openHost() { NSWorkspace.shared.open(hostURL) }

    @objc private func choose(_ sender: NSMenuItem) {
        var pid: pid_t = 0
        guard let choice = sender.representedObject as? Choice, !owner.isTerminated,
              AXUIElementGetPid(choice.element,&pid) == .success, pid == owner.processIdentifier,
              Self.attribute(choice.element,kAXTitleAttribute) as? String == choice.title,
              Self.attribute(choice.element,kAXEnabledAttribute) as? Bool == true else { return }
        let result = AXUIElementPerformAction(choice.element,kAXPressAction as CFString)
        if result != .success && choice.title == "Open ChatGPT Window" { openHost() }
    }
}
