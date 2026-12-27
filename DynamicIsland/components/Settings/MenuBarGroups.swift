// Modified for Dynamic Island for Mac 1.3.6, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import SwiftUI
import ImageIO

struct MenuGroupApp: Codable, Identifiable, Equatable {
    let id: String
    let path: String
    let name: String

    init?(_ url: URL) {
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let identifier = bundle.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else { return nil }
        id = identifier
        path = url.path
        let fileName = FileManager.default.displayName(atPath: path)
        let names = ["com.apple.mail": "邮件", "com.apple.Notes": "备忘录", "com.apple.MobileSMS": "信息",
                     "com.apple.Music": "音乐", "com.tencent.xinWeChat": "微信", "com.apple.iCal": "日历"]
        name = names[identifier] ?? (fileName.hasSuffix(".app") ? String(fileName.dropLast(4)) : fileName)
    }

    var url: URL? {
        let original = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path), Bundle(url: original)?.bundleIdentifier == id {
            return original
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    var icon: NSImage { NSWorkspace.shared.icon(forFile: url?.path ?? path) }
}

enum MenuGroupGlyph: String, CaseIterable, Codable {
    case chat, agent, browser, code, work, design, media, reading, games, tools, favorite

    var info: (name: String, symbol: String) {
        switch self {
        case .chat:     return ("聊天", "bubble.left.and.bubble.right.fill")
        case .agent:    return ("Agent", "sparkles")
        case .browser:  return ("浏览器", "safari.fill")
        case .code:     return ("开发", "chevron.left.forwardslash.chevron.right")
        case .work:     return ("办公", "briefcase.fill")
        case .design:   return ("设计", "paintbrush.pointed.fill")
        case .media:    return ("影音", "play.rectangle.fill")
        case .reading:  return ("阅读", "book.fill")
        case .games:    return ("游戏", "gamecontroller.fill")
        case .tools:    return ("工具", "wrench.and.screwdriver.fill")
        case .favorite: return ("收藏", "star.fill")
        }
    }

    // Scale the silhouette without distorting its aspect ratio. Offsets
    // are AppKit points at the standard size (positive is upwards).
    var opticalFit: (scale: CGFloat, rise: CGFloat) {
        switch self {
        case .browser:  return (1.00,  0)
        case .games:    return (1.225, 0)
        case .agent:    return (1.00,  1)
        case .chat:     return (1.10, -0.5)
        case .work:     return (1.05,  0.5)
        case .code:     return (1.16,  0)
        case .media:    return (1.08,  0)
        case .reading:  return (1.06,  0)
        case .design:   return (1.05,  0.5)
        case .tools:    return (1.06,  0)
        case .favorite: return (1.05,  0)
        }
    }

    var image: NSImage {
        Self.artwork[self] ?? Self.agentImage
    }

    // Symbols include typographic side bearings and baseline padding. Cache
    // the visible ink, then centre that, not the source canvas, in every slot.
    private static let artwork = Dictionary(uniqueKeysWithValues: allCases.map { glyph in
        (glyph, trimmed(glyph.sourceImage))
    })

    fileprivate static func trimmed(_ source: NSImage) -> NSImage {
        let n = 112
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32),
              let ctx = NSGraphicsContext(bitmapImageRep: bitmap), let data = bitmap.bitmapData else { return source }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.cgContext.clear(CGRect(x: 0, y: 0, width: n, height: n))
        let scale = CGFloat(n-8) / max(1, source.size.width, source.size.height)
        ctx.cgContext.scaleBy(x: scale, y: scale)
        source.draw(at: CGPoint(x: 4/scale, y: 4/scale), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        var left = n, right = -1, top = n, bottom = -1
        for y in 0..<n {
            for x in 0..<n where data[(y*n+x)*4 + 3] > 16 {
                left = min(left,x); right = max(right,x)
                top = min(top,y); bottom = max(bottom,y)
            }
        }
        guard right >= left, bottom >= top else { return source }
        let rect = CGRect(x: left, y: top, width: right-left+1, height: bottom-top+1)
        guard let ink = bitmap.cgImage?.cropping(to: rect) else { return source }
        let result = NSImage(cgImage: ink, size: NSSize(width: rect.width/scale, height: rect.height/scale))
        result.isTemplate = true
        return result
    }

    private var sourceImage: NSImage {
        if self == .agent { return Self.agentImage }
        let base = NSImage(systemSymbolName: info.symbol, accessibilityDescription: info.name)
        let result = base?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) ?? NSImage()
        result.isTemplate = true
        return result
    }

    // Cut the eyes out of a single silhouette so they remain crisp on either menu bar appearance.
    private static let agentImage: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            let path = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 17, height: 12), xRadius: 4.6, yRadius: 4.6)
            path.windingRule = .evenOdd
            for x in [5.5, 11.5] {
                path.append(NSBezierPath(roundedRect: NSRect(x: x, y: 5, width: 2, height: 4), xRadius: 1, yRadius: 1))
            }
            path.fill()
            NSBezierPath(roundedRect: NSRect(x: 8.7, y: 12, width: 1.6, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
            NSBezierPath(ovalIn: NSRect(x: 7.8, y: 14.5, width: 3.4, height: 3.4)).fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    // Store only a bounded thumbnail. Moving the original file can't break a group.
    static func thumbnail(_ url: URL) -> Data? {
        if url.pathExtension.lowercased() == "svg" {
            guard let data = try? Data(contentsOf: url), data.count < 4_000_000,
                  let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
            let fit = 96 / max(image.size.width, image.size.height)
            let size = NSSize(width: image.size.width * fit, height: image.size.height * fit)
            let canvas = NSImage(size: size)
            canvas.lockFocus()
            image.draw(in: NSRect(origin: .zero, size: size))
            canvas.unlockFocus()
            guard let tiff = canvas.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
            return bitmap.representation(using: .png, properties: [:])
        }
        guard url.isFileURL, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 96
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }
}

enum MenuIconSize: String, Codable, CaseIterable { case small = "小", normal = "标准", large = "大"
    var points: CGFloat { self == .small ? 14 : self == .normal ? 17 : 20 }
}
enum MenuVisibility: String, Codable, CaseIterable { case show = "始终显示", dim = "淡化", hide = "隐藏" }
enum MenuBadgeStyle: String, Codable, CaseIterable { case text = "数字", dot = "圆点", circle = "圆形" }
enum MenuAttention: String, Codable, CaseIterable { case off = "无", pulse = "轻柔呼吸", blink = "闪烁", twice = "双闪" }

struct MenuAppGroup: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var glyph: MenuGroupGlyph
    var parent: UUID?
    var customPNG: Data?
    var app: MenuGroupApp?
    var folder: String?
    var trash = false
    var enabled = true
    var pinned = false
    var original = false
    var adaptive = true
    var size: MenuIconSize?
    // Optional for backwards compatibility. A half-point is one Retina pixel.
    var customScalePercent: Int?
    var customRiseSteps: Int?

    mutating func resetPlacement() {
        customScalePercent = nil
        customRiseSteps = nil
    }
    var badge: MenuBadgeStyle = .text
    var showCount = true
    var color: [Double]?
    var noUnread: MenuVisibility?
    var stopped: MenuVisibility?
    var includeDots = true
    var isGroup: Bool { app == nil && folder == nil && !trash }
    var isShortcut: Bool { folder != nil || trash }

    static func shortcut(_ app: MenuGroupApp, parent: UUID?) -> Self {
        let id = app.id.lowercased()
        let glyph: MenuGroupGlyph
        if ["chat", "claude", "codex", "cursor", "openai"].contains(where: id.contains) && !id.contains("wechat") { glyph = .agent }
        else if ["slack", "discord", "tencent", "telegram", "mobilesms"].contains(where: id.contains) { glyph = .chat }
        else if ["safari", "chrome", "firefox", "edgemac", "brave.browser", "company.thebrowser", "vivaldi", "opera"].contains(where: id.contains) { glyph = .browser }
        else if id.contains("code") || id.contains("terminal") { glyph = .code }
        else if id.contains("music") { glyph = .media }
        else { glyph = .work }
        return Self(name: app.name, glyph: glyph, parent: parent, app: app, original: true)
    }

    var title: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名" : trimmed
    }

    var image: NSImage {
        if let customPNG, let icon = NSImage(data: customPNG) {
            return adaptive ? MenuMonochromeIcon.render(icon, fallback: glyph.image) : icon
        }
        if original, let app { return adaptive ? MenuMonochromeIcon.appIcon(app, glyph: glyph) : app.icon }
        if original, let folder {
            if !adaptive { return NSWorkspace.shared.icon(forFile: folder) }
            return NSImage(systemSymbolName: "folder.fill", accessibilityDescription: title) ?? glyph.image
        }
        if original && trash { return NSImage(systemSymbolName: "trash", accessibilityDescription: "废纸篓") ?? glyph.image }
        return glyph.image
    }

    var highlight: NSColor? {
        guard let color, color.count == 3 else { return nil }
        return NSColor(srgbRed: color[0], green: color[1], blue: color[2], alpha: 1)
    }
}

struct MenuGroupsConfig: Codable, Equatable {
    var language: MenuGroupLanguage?
    var enabled = false
    var hover = true
    // Optional so configurations exported before 1.3.5 remain decodable.
    var hoverDelayMS: Int? = 80
    var hoverDelay: Int { min(1000, max(0, hoverDelayMS ?? 80)) }
    var unread = false
    var showOnLaunch = false
    var hideOnRepeat = true
    var runningDot = false
    var size = MenuIconSize.normal
    var attention = MenuAttention.off
    var refresh = 5
    var noUnread = MenuVisibility.show
    var stopped = MenuVisibility.show
    var groups: [MenuAppGroup] = []

    static func presets() -> Self {
        var result = Self()
        func group(_ glyph: MenuGroupGlyph, _ identifiers: [String]) {
            let node = MenuAppGroup(name: glyph.info.name, glyph: glyph)
            result.groups.append(node)
            let apps = identifiers.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
                .compactMap(MenuGroupApp.init)
            result.add(apps, to: node.id)
        }
        group(.chat, ["com.tencent.xinWeChat", "com.tencent.qq", "com.apple.MobileSMS", "ru.keepcoder.Telegram"])
        group(.agent, ["com.openai.codex", "com.openai.chat", "com.anthropic.claudefordesktop", "com.todesktop.230313mzl4w4u92"])
        return result
    }

    func group(_ id: UUID?) -> MenuAppGroup? { groups.first { $0.id == id } }
    func children(_ id: UUID?) -> [MenuAppGroup] { groups.filter { $0.parent == id } }

    func subtree(_ id: UUID, enabledOnly: Bool = false) -> Set<UUID> {
        var pending = [id], visited = Set<UUID>()
        while let next = pending.popLast() {
            if enabledOnly && group(next)?.enabled != true { continue }
            if visited.insert(next).inserted { pending += children(next).map(\.id) }
        }
        return visited
    }

    func appIDs(in id: UUID, enabledOnly: Bool = true) -> Set<String> {
        let members = subtree(id, enabledOnly: enabledOnly)
        return Set(groups.filter { members.contains($0.id) }.compactMap { $0.app?.id })
    }

    mutating func add(_ apps: [MenuGroupApp], to parent: UUID?) {
        for app in apps {
            if let index = groups.firstIndex(where: { $0.parent == parent && $0.app?.id == app.id }) {
                groups[index].app = app
            } else { groups.append(.shortcut(app, parent: parent)) }
        }
    }

    mutating func edit(_ id: UUID, _ change: (inout MenuAppGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&groups[index])
    }

    mutating func move(_ id: UUID, to parent: UUID?) {
        if let parent, group(parent)?.isGroup != true || subtree(id).contains(parent) { return }
        edit(id) { $0.parent = parent }
    }

    mutating func remove(_ id: UUID) {
        let removed = subtree(id)
        groups.removeAll { removed.contains($0.id) }
    }

    mutating func reorder(_ id: UUID, before target: UUID) {
        guard id != target, let from = groups.firstIndex(where: { $0.id == id }),
              let to = groups.firstIndex(where: { $0.id == target }), groups[from].parent == groups[to].parent else { return }
        groups.insert(groups.remove(at: from), at: to)
    }

    static func decode(_ data: Data) throws -> Self {
        var config = try JSONDecoder().decode(Self.self, from: data)
        if config.hoverDelayMS == nil {
            for i in config.groups.indices {
                let item = config.groups[i]
                if item.isGroup, item.glyph == .reading, item.customPNG == nil,
                   ["浏览器", "瀏覽器", "browser"].contains(item.title.lowercased()) {
                    config.groups[i].glyph = .browser
                }
            }
        }
        config.hoverDelayMS = config.hoverDelay
        guard [0, 1, 3, 5, 10, 30, 60].contains(config.refresh),
              Set(config.groups.map(\.id)).count == config.groups.count else { throw CocoaError(.fileReadCorruptFile) }
        for group in config.groups {
            var seen = Set([group.id])
            var parent = group.parent
            while let id = parent {
                guard seen.insert(id).inserted, let ancestor = config.group(id), ancestor.isGroup else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                parent = ancestor.parent
            }
            if let icon = group.customPNG, icon.count > 500_000 || NSImage(data: icon) == nil { throw CocoaError(.fileReadCorruptFile) }
            if let folder = group.folder, !folder.hasPrefix("/") { throw CocoaError(.fileReadCorruptFile) }
            if let app = group.app, !app.path.hasSuffix(".app") || !app.path.hasPrefix("/") { throw CocoaError(.fileReadCorruptFile) }
        }
        return config
    }
}

struct MenuActivity: Equatable {
    var counts: [String: Int] = [:]
    var dots = Set<String>()
    var running = Set<String>()
    var trashFull: Bool?
    var available = false

    func status(_ node: MenuAppGroup, _ config: MenuGroupsConfig) -> MenuItemStatus {
        let ids = config.appIDs(in: node.id)
        let total = ids.reduce(0) { $0 + (counts[$1] ?? 0) }
        let running = !self.running.isDisjoint(with: ids)
        let members = config.subtree(node.id, enabledOnly: true)
        let hasDot = node.includeDots && !dots.isDisjoint(with: ids) && config.groups.contains {
            members.contains($0.id) && $0.includeDots && dots.contains($0.app?.id ?? "")
        }
        var visibility = MenuVisibility.show
        if node.trash {
            if available && trashFull == false { visibility = node.noUnread ?? .show }
        } else if !node.isShortcut && total == 0 && !hasDot {
            if config.unread && available { visibility = node.noUnread ?? config.noUnread }
            if !running {
                let rule = node.stopped ?? config.stopped
                if rule == .hide || visibility == .show { visibility = rule }
            }
        }
        if node.pinned {
            visibility = .show
        } else if node.isGroup && !running &&
                    (!ids.isEmpty || !config.groups.contains { members.contains($0.id) && $0.isShortcut }) {
            // Unread badges can outlive the process. Folder-only groups are launchers.
            visibility = .hide
        } else if config.refresh == 0 && visibility == .hide {
            visibility = .show
        }
        return MenuItemStatus(count: total, dot: hasDot, running: running, visibility: visibility)
    }
}

struct MenuItemStatus: Equatable {
    let count: Int
    let dot: Bool
    let running: Bool
    let visibility: MenuVisibility
}

@MainActor
final class MenuGroupsStore: ObservableObject {
    static let shared = MenuGroupsStore(defaults: .standard)
    private let defaults: UserDefaults?
    private static let key = "local.menuBarGroups.v1"
    private static let backup = key + ".previous"
    private var needsPresets: Bool
    private var backedUp = false
    var onUpdate: (() -> Void)?
    @Published var config: MenuGroupsConfig {
        didSet {
            guard oldValue != config else { return }
            if let defaults, let data = try? JSONEncoder().encode(config) {
                if !backedUp && !oldValue.groups.isEmpty { saveBackup(oldValue) }
                defaults.set(data, forKey: Self.key)
            }
            // Delay is read for each hover. No need to rebuild the bar while dragging the slider.
            var previous = oldValue
            previous.hoverDelayMS = config.hoverDelayMS
            if previous != config { onUpdate?() }
        }
    }
    @Published var activity = MenuActivity()
    @Published var hasBackup = false
    @Published var recovered = false
    @Published var iconsMissing = false

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        let saved = defaults?.data(forKey: Self.key)
        let valid = saved.flatMap { try? MenuGroupsConfig.decode($0) }
        let last = defaults?.data(forKey: Self.backup).flatMap { try? MenuGroupsConfig.decode($0) }
        config = valid ?? last ?? MenuGroupsConfig()
        needsPresets = valid == nil && last == nil
        hasBackup = last != nil
        recovered = saved != nil && valid == nil
    }

    func prepareSettings() {
        guard needsPresets else { return }
        needsPresets = false
        if config.groups.isEmpty { config = .presets() }
    }

    func saveBackup(_ value: MenuGroupsConfig) {
        guard let defaults, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: Self.backup)
        hasBackup = true
        backedUp = true
    }

    func restore(_ data: Data? = nil) throws {
        guard let source = data ?? defaults?.data(forKey: Self.backup), source.count < 20_000_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let next = try MenuGroupsConfig.decode(source)
        saveBackup(config)
        config = next
    }

    func binding(_ node: MenuAppGroup) -> Binding<MenuAppGroup> {
        Binding(get: { self.config.group(node.id) ?? node }, set: { value in self.config.edit(node.id) { $0 = value } })
    }
}

// Use a template mask so AppKit chooses the contrast for each display's menu bar.
private enum MenuMonochromeIcon {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 96
        return cache
    }()

    static func appIcon(_ app: MenuGroupApp, glyph: MenuGroupGlyph) -> NSImage {
        let key = app.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        // Complex app artwork has no single foreground. Prefer simple, familiar shapes at 17 pt.
        let symbols = [
            "com.apple.mail": "envelope.fill", "com.apple.Notes": "note.text",
            "com.apple.MobileSMS": "message.fill", "com.apple.Music": "music.note",
            "com.apple.iCal": "calendar", "com.apple.finder": "macwindow",
            "com.apple.Safari": "safari", "com.apple.Terminal": "terminal",
            "com.apple.systempreferences": "gearshape.fill", "com.apple.Photos": "photo.on.rectangle",
            "com.apple.calculator": "plus.forwardslash.minus", "com.apple.Preview": "photo",
            "com.apple.reminders": "list.bullet", "com.apple.Maps": "map.fill",
            "ru.keepcoder.Telegram": "paperplane.fill"
        ]
        let result: NSImage
        if let name = symbols[app.id], let symbol = NSImage(systemSymbolName: name, accessibilityDescription: app.name) {
            result = MenuGroupGlyph.trimmed(symbol.withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) ?? symbol)
            result.isTemplate = true
        } else {
            result = render(app.icon, fallback: glyph.image)
        }
        cache.setObject(result, forKey: key)
        return result
    }

    // Preserve transparent glyphs. For opaque app tiles use the surrounding colour to isolate
    // the foreground, then crop the result so the mark stays legible at menu bar sizes.
    static func render(_ image: NSImage, fallback: NSImage) -> NSImage {
        let n = 96
        guard image.size.width > 0, image.size.height > 0,
              let src = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 4*n,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return fallback }
        let scale = CGFloat(n) / max(image.size.width, image.size.height)
        let w = image.size.width * scale, h = image.size.height * scale
        ctx.interpolationQuality = .high
        ctx.draw(src, in: CGRect(x: (CGFloat(n)-w)/2, y: (CGFloat(n)-h)/2, width: w, height: h))
        var minX = n, minY = n, maxX = 0, maxY = 0, solid = 0
        for i in 0..<(n*n) where pixels[i*4+3] > 190 {
            minX = min(minX, i%n); maxX = max(maxX, i%n)
            minY = min(minY, i/n); maxY = max(maxY, i/n); solid += 1
        }
        guard minX < maxX, minY < maxY else { return fallback }
        let area = (maxX-minX+1)*(maxY-minY+1)
        let tiled = Double(solid)/Double(area) > 0.86
        var rgb = [Int](repeating: 0, count: 3)
        if tiled {
            var indices = [Int]()
            for y in minY...maxY {
                for x in minX...maxX where min(x-minX, maxX-x, y-minY, maxY-y) < 6 {
                    let i = (y*n+x)*4
                    if pixels[i+3] > 245 { indices.append(i) }
                }
            }
            guard !indices.isEmpty else { return fallback }
            for c in 0..<3 {
                let channel = indices.map { Int(pixels[$0+c]) }.sorted()
                rgb[c] = channel[channel.count/2]
            }
        }
        var left = n, right = 0, top = n, bottom = 0, ink = 0
        for i in 0..<(n*n) {
            let k = i*4
            var alpha = Int(pixels[k+3])
            if tiled {
                let distance = max(abs(Int(pixels[k])-rgb[0]), abs(Int(pixels[k+1])-rgb[1]), abs(Int(pixels[k+2])-rgb[2]))
                alpha = alpha > 242 ? min(255, max(0, (distance - 64)*3)) : 0
            }
            pixels[k] = 0; pixels[k+1] = 0; pixels[k+2] = 0
            pixels[k+3] = UInt8(alpha)
            if alpha > 100 {
                left = min(left, i%n); right = max(right, i%n)
                top = min(top, i/n); bottom = max(bottom, i/n); ink += 1
            }
        }
        guard ink > 32, ink < area*4/5, right > left, bottom > top,
              let mask = ctx.makeImage()?.cropping(to: CGRect(x: left, y: top, width: right-left+1, height: bottom-top+1))
        else { return fallback }
        let output = NSImage(cgImage: mask, size: NSSize(width: mask.width, height: mask.height))
        output.isTemplate = true
        return output
    }
}
