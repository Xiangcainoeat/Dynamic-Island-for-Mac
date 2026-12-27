// Modified for Dynamic Island for Mac 1.3.6, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import ApplicationServices
import AppKit

enum MenuDockBadges {
    static func value(_ raw: String) -> Int? {
        let digits = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        if digits == "99+" { return 100 }
        guard digits.allSatisfy(\.isNumber), let number = Int(digits), number > 0 else { return nil }
        return min(number, 999999)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    private static func items() -> [AXUIElement]? {
        guard AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        else { return nil }
        let dock = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(dock, 0.25)
        guard let children = attribute(dock, kAXChildrenAttribute) as? [AXUIElement],
              let list = children.first(where: { attribute($0, kAXRoleAttribute) as? String == kAXListRole }) else { return nil }
        return attribute(list, kAXChildrenAttribute) as? [AXUIElement]
    }

    static func runningIDs(_ config: MenuGroupsConfig) -> Set<String> {
        let configured = Set(config.groups.compactMap { $0.app?.id })
        return Set(NSWorkspace.shared.runningApplications.compactMap {
            $0.isTerminated ? nil : $0.bundleIdentifier
        }).intersection(configured)
    }

    static func read(_ config: MenuGroupsConfig) -> MenuActivity {
        var state = MenuActivity()
        guard config.enabled else { return state }
        let active = config.children(nil).reduce(into: Set<UUID>()) { $0.formUnion(config.subtree($1.id, enabledOnly: true)) }
        let monitored = config.groups.filter { active.contains($0.id) }
        let ids = Set(monitored.compactMap { $0.app?.id })
        state.running = runningIDs(config)
        let wantsTrash = monitored.contains(where: \.trash)
        guard (config.unread && !ids.isEmpty) || wantsTrash, let entries = items() else { return state }
        state.available = true
        for item in entries {
            let kind = attribute(item, kAXSubroleAttribute) as? String
            if kind == kAXTrashDockItemSubrole, wantsTrash {
                if let full = attribute(item, "AXIsTrashFull") as? Bool ?? attribute(item, "AXIsFull") as? Bool {
                    state.trashFull = full
                } else if let empty = attribute(item, "AXIsTrashEmpty") as? Bool ?? attribute(item, "AXIsEmpty") as? Bool {
                    state.trashFull = !empty
                } else if let label = attribute(item, kAXDescriptionAttribute) as? String {
                    if ["空废纸篓", "废纸篓为空", "empty trash", "trash empty"].contains(label.lowercased()) { state.trashFull = false }
                    if ["满废纸篓", "废纸篓已满", "full trash", "trash full"].contains(label.lowercased()) { state.trashFull = true }
                }
            }
            guard config.unread, kind == kAXApplicationDockItemSubrole,
                  let url = attribute(item, kAXURLAttribute) as? URL, url.isFileURL,
                  let id = Bundle(url: url)?.bundleIdentifier, ids.contains(id),
                  let label = attribute(item, "AXStatusLabel") as? String else { continue }
            if let amount = value(label) { state.counts[id] = amount }
            else if ["•", "●", "·", "◉", "!"].contains(label) { state.dots.insert(id) }
        }
        return state
    }

    // Only invoked by an explicit user action. Let the Dock own the operation and its confirmation.
    static func trash(empty: Bool) async -> Bool {
        guard let item = items()?.first(where: { attribute($0, kAXSubroleAttribute) as? String == kAXTrashDockItemSubrole })
        else { return false }
        if !empty { return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success }
        guard AXUIElementPerformAction(item, kAXShowMenuAction as CFString) == .success else { return false }
        let labels = ["清倒废纸篓", "清空废纸篓", "清倒垃圾桶", "清空垃圾桶", "Empty Trash", "Empty Bin", "Empty Wastebasket"]
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(80))
            guard let menu = (attribute(item, kAXChildrenAttribute) as? [AXUIElement])?.first,
                  let options = attribute(menu, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            for option in options {
                guard let label = attribute(option, kAXTitleAttribute) as? String,
                      labels.contains(label.trimmingCharacters(in: CharacterSet(charactersIn: "…."))),
                      attribute(option, kAXEnabledAttribute) as? Bool == true else { continue }
                return AXUIElementPerformAction(option, kAXPressAction as CFString) == .success
            }
            _ = AXUIElementPerformAction(menu, kAXCancelAction as CFString)
            break
        }
        return false
    }
}

struct MenuIconPlacement {
    // Allows wide glyphs to extend into the bar's existing side margins.
    static let horizontalBleed: CGFloat = 3
    let box: NSRect
    let slot: CGFloat
    let percent: Int
    let maxPercent: Int
    let steps: Int
    let maxSteps: Int

    init(_ node: MenuAppGroup, size: MenuIconSize, source: NSSize) {
        let side = size.points
        slot = side + 2 * Self.horizontalBleed
        let unit = side / max(1, source.width, source.height)
        let height = max(0.01, source.height * unit)
        maxPercent = min(130, Int((2200 / height).rounded(.down)))
        percent = min(maxPercent, max(60, node.customScalePercent ?? 100))
        let manual = node.customPNG != nil
        let fit = node.glyph.opticalFit
        let scale = manual ? CGFloat(percent) / 100 : node.original ? 1 : fit.scale
        let w = source.width * unit * scale
        let h = source.height * unit * scale
        maxSteps = min(6, max(0, Int((22 - h + 0.0001).rounded(.down))))
        let desired = manual ? node.customRiseSteps ?? 0 : node.original ? 0 :
            Int((fit.rise * 2 * side / MenuIconSize.normal.points).rounded())
        steps = min(maxSteps, max(-maxSteps, desired))
        box = NSRect(x: (slot-w)/2, y: (22-h+CGFloat(steps))/2, width: w, height: h)
    }
}

enum MenuBadgeArt {
    static func statusImage(_ node: MenuAppGroup, state: MenuItemStatus, config: MenuGroupsConfig) -> NSImage {
        let image = draw(node, state: state, config: config)
        // AppKit already adds the status button margins. Keep the original
        // layout width plus any unread badge, with the full canvas for drawing.
        image.alignmentRect = NSRect(origin: .zero, size: image.size)
            .insetBy(dx: MenuIconPlacement.horizontalBleed, dy: 0)
        return image
    }

    static func draw(_ node: MenuAppGroup, state: MenuItemStatus, config: MenuGroupsConfig) -> NSImage {
        let base = node.image
        let layout = MenuIconPlacement(node, size: node.size ?? config.size, source: base.size)
        let side = layout.slot
        let box = layout.box
        let hasUnread = state.count > 0 || state.dot
        let number = state.count > 0 && node.showCount
        let style: MenuBadgeStyle = state.count == 0 && state.dot ? .dot : node.badge
        let text = state.count > 99 ? "99+" : String(state.count)
        let width: CGFloat = !hasUnread ? 0 : style == .dot ? 8 :
            style == .circle ? 5 : number ? CGFloat(text.count * 8 + 3) : 0
        let running = state.running && config.runningDot
        let highlight = node.highlight
        let image = NSImage(size: NSSize(width: side + width, height: 22), flipped: false) { _ in
            base.draw(in: box)
            if base.isTemplate {
                NSColor.labelColor.setFill()
                box.fill(using: .sourceIn)
            }
            if running {
                NSColor.labelColor.setFill()
                // At large sizes the bottom edge may meet the icon. Clear a
                // fine outline around the indicator without moving the image.
                let mark = NSRect(x: side/2-1.25, y: 0, width: 2.5, height: 2.5)
                if box.minY < 3 {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
                    NSBezierPath(ovalIn: mark.insetBy(dx: -0.5, dy: -0.5)).fill()
                    NSGraphicsContext.restoreGraphicsState()
                }
                NSBezierPath(ovalIn: mark).fill()
            }
            if !hasUnread { return true }
            let color = highlight ?? (style == .circle ? .systemRed : .labelColor)
            color.setFill()
            switch style {
            case .dot:
                NSBezierPath(ovalIn: NSRect(x: side+3, y: 8.5, width: 5, height: 5)).fill()
            case .circle:
                let d: CGFloat = number ? 13 : 9
                let frame = NSRect(x: side+5-d, y: 22-d, width: d, height: d)
                NSBezierPath(ovalIn: frame).fill()
                if number {
                    let str = String(min(99, state.count)) as NSString
                    let rgb = color.usingColorSpace(.sRGB) ?? .systemRed
                    let bright = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent
                    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.5, weight: .bold),
                        .foregroundColor: bright > 0.65 ? NSColor.black : NSColor.white]
                    let size = str.size(withAttributes: attrs)
                    str.draw(at: NSPoint(x: frame.midX-size.width/2, y: frame.midY-size.height/2), withAttributes: attrs)
                }
            case .text:
                if number {
                    (text as NSString).draw(at: NSPoint(x: side+2, y: 3.5),
                                            withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: color])
                }
            }
            return true
        }
        image.isTemplate = base.isTemplate && (!hasUnread || (highlight == nil && style != .circle))
        return image
    }
}

// The CLI is read-only and exits before the application delegate or any island window is constructed.
@main
enum AtollLocalEntry {
    @MainActor static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first, ["list", "status", "--help"].contains(command) else {
            DynamicNotchApp.main()
            return
        }
        if command == "--help" { print("AtollLocal list\nAtollLocal status --id <应用标识符或分组标识符>"); return }
        let config = MenuGroupsStore.shared.config
        let status = command == "status" ? MenuDockBadges.read(config) : MenuActivity()
        let response = payload(arguments, config, status)
        let data = try! JSONSerialization.data(withJSONObject: response, options: [.sortedKeys])
        let ok = response["success"] as? Bool == true
        (ok ? FileHandle.standardOutput : FileHandle.standardError).write(data + Data([10]))
        if !ok { exit(1) }
    }

    static func payload(_ arguments: [String], _ config: MenuGroupsConfig, _ state: MenuActivity) -> [String: Any] {
        let roots = config.children(nil)
        let active = roots.reduce(into: Set<UUID>()) { $0.formUnion(config.subtree($1.id, enabledOnly: true)) }
        let rows = (roots + config.groups.filter { $0.parent != nil }).map { node -> [String: Any] in
            let s = state.status(node, config)
            let enabled = config.enabled && active.contains(node.id)
            let id = node.app?.id ?? node.id.uuidString
            let type = node.isGroup ? "group" : node.trash ? "trash" : node.folder != nil ? "folder" : "app"
            return ["id": id, "itemID": node.id.uuidString, "type": type, "name": node.title,
                    "enabled": enabled, "isRunning": s.running, "unread": s.count,
                    "shown": enabled && node.parent == nil && s.visibility != .hide,
                    "statusLabel": s.count > 0 ? String(s.count) : s.dot ? "•" : ""]
        }
        if arguments.first == "list" {
            return ["success": true, "data": rows.map { $0.filter { ["id","itemID","name","type","enabled"].contains($0.key) } }]
        }
        guard arguments.count == 3, arguments[1] == "--id",
              let item = rows.first(where: { ($0["id"] as? String) == arguments[2] || ($0["itemID"] as? String) == arguments[2] })
        else { return ["success": false, "error": ["code": "NOT_FOUND", "message": "未找到该应用或分组"]] }
        return ["success": true, "data": item]
    }
}
