// Modified for Dynamic Island for Mac 1.3.9, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers
import KeyboardShortcuts

private struct MenuSettingSwitch: View {
    let title: String
    @Binding var enabled: Bool
    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _enabled = isOn
    }
    var body: some View {
        HStack {
            Text(title).font(.body)
            Spacer()
            Toggle(title, isOn: $enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
    }
}

struct MenuGroupsSettings: View {
    @Environment(\.colorScheme) private var appearance
    @ObservedObject var store: MenuGroupsStore
    @State private var page = 0
    @State private var editor: MenuAppGroup?
    @State private var message: String?
    @State private var restore = false
    @State private var imported: Data?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "menubar.rectangle")
                    .font(.system(size: 25, weight: .medium)).foregroundStyle(.primary)
                    .frame(width: 34, height: 37)
                VStack(alignment: .leading, spacing: 3) {
                    Text(menuText("菜单栏分组")).font(.headline)
                    Text(menuText("仅在系统菜单栏显示，关闭后保留配置")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(menuText("启用菜单栏分组"), isOn: $store.config.enabled).labelsHidden().toggleStyle(.switch)
            }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 13)
            Picker(menuText("菜单栏设置"), selection: $page) {
                Text(menuText("通用")).tag(0)
                Text(menuText("高级")).tag(1)
                Text(menuText("数据")).tag(2)
            }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 20).padding(.bottom, 5)
            if page == 0 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(spacing: 9) {
                            MenuSettingSwitch(menuText("悬停展开分组，移出收起"), isOn: $store.config.hover)
                            if store.config.hover {
                                HStack(spacing: 12) {
                                    Text(menuText("悬停延迟"))
                                    Spacer()
                                    Slider(value: Binding(get: { Double(store.config.hoverDelay) },
                                        set: { store.config.hoverDelayMS = Int(($0 / 10).rounded()) * 10 }),
                                        in: 0...1000)
                                        .accessibilityLabel(menuText("悬停延迟")).frame(maxWidth: 204)
                                    Text(store.config.hoverDelay == 0 ? menuText("立即") :
                                            String(store.config.hoverDelay) + " " + menuText("毫秒"))
                                        .monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 64, alignment: .trailing)
                                }
                            }
                            Divider()
                            MenuSettingSwitch(menuText("读取程序坞未读角标"), isOn: $store.config.unread)
                            Divider()
                            MenuFoldSettings(groupsEnabled: store.config.enabled)
                        }.toggleStyle(.switch).controlSize(.small).padding(12).menuCard()
                        if store.config.unread || store.config.groups.contains(where: \.trash) {
                            MenuAccessHint()
                        }
                        if store.iconsMissing {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(menuText("菜单栏找不到图标？"), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                                Text(menuText("请检查系统是否允许 Dynamic Island for Mac 显示菜单栏项目，并确认有足够的显示空间。"))
                                    .font(.caption).foregroundStyle(.secondary)
                                Button(menuText("打开系统菜单栏设置…")) {
                                    if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                                        NSWorkspace.shared.open(url)
                                    }
                                }.controlSize(.small)
                            }.padding(10).menuCard()
                        }
                        MenuGroupList(store: store, parent: nil) { editor = $0 }
                        Text(menuText("按住 ⇧ 多选后点文件夹图标即可组建分组。按住 ⌘ 拖动菜单栏图标可调整顺序。"))
                            .foregroundStyle(.secondary).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }.padding(.horizontal, 20).padding(.vertical, 12)
                }
            } else if page == 1 { advanced }
            else { dataPage }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            // Match the grouped settings form, including the header and empty area below the list.
            Color(nsColor: appearance == .dark ? .underPageBackgroundColor : .windowBackgroundColor)
                .ignoresSafeArea()
        }
        .navigationTitle(menuText("菜单栏分组"))
        .onAppear { store.prepareSettings() }
        .sheet(item: $editor) { group in MenuGroupEditor(store: store, root: group.id) }
        .alert(menuText("菜单栏分组"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(menuText("好")) {}
        } message: { Text(message ?? "") }
        .alert(menuText("恢复菜单栏配置？"), isPresented: $restore) {
            Button(menuText("取消"), role: .cancel) { imported = nil }
            Button(menuText("恢复")) {
                do { try store.restore(imported); message = menuText("已恢复分组与偏好，之前的配置已备份。") }
                catch { message = menuText("无法读取备份。当前配置已保留。") }
                imported = nil
            }
        } message: { Text(menuText("仅替换菜单栏分组、图标与相关偏好。恢复前会备份当前配置。")) }
    }

    private var advanced: some View {
        Form {
            Section(menuText("启动与交互")) {
                Picker(menuText("语言"), selection: Binding(get: { store.config.language ?? .chinese }, set: { store.config.language = $0 })) {
                    ForEach(MenuGroupLanguage.allCases, id: \.self) { language in
                        Text(language == .system ? menuText("跟随系统") : language.rawValue).tag(language)
                    }
                }
                Toggle(menuText("启动时打开分组设置"), isOn: $store.config.showOnLaunch)
                KeyboardShortcuts.Recorder(menuText("打开分组设置"), name: .localMenuGroups)
                    .disabled(!store.config.enabled).help(menuText("启用菜单栏分组及全局快捷键后可用"))
                Toggle(menuText("再次点按前台应用时隐藏窗口"), isOn: $store.config.hideOnRepeat)
                Toggle(menuText("显示运行指示点"), isOn: $store.config.runningDot)
            }
            Section(menuText("图标与通知")) {
                Picker(menuText("默认图标大小"), selection: $store.config.size) {
                    ForEach(MenuIconSize.allCases, id: \.self) { Text(menuText($0.rawValue)).tag($0) }
                }
                Picker(menuText("刷新间隔"), selection: $store.config.refresh) {
                    Text(menuText("仅在交互时")).tag(0)
                    ForEach([1,3,5,10,30,60], id: \.self) { Text(String($0) + " " + menuText("秒")).tag($0) }
                }
                Picker(menuText("新未读提醒"), selection: $store.config.attention) {
                    ForEach(MenuAttention.allCases, id: \.self) { Text(menuText($0.rawValue)).tag($0) }
                }
                Picker(menuText("没有未读时"), selection: $store.config.noUnread) {
                    ForEach(MenuVisibility.allCases, id: \.self) { Text(menuText($0.rawValue)).tag($0) }
                }
                Picker(menuText("独立应用未运行时"), selection: $store.config.stopped) {
                    ForEach(MenuVisibility.allCases, id: \.self) { Text(menuText($0.rawValue)).tag($0) }
                }
            }
            Section(menuText("菜单栏找不到图标？")) {
                Button(menuText("打开系统菜单栏设置…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Text(menuText("请检查系统是否允许 Dynamic Island for Mac 显示菜单栏项目，并确认有足够的显示空间。"))
                    .foregroundStyle(.secondary).font(.caption)
            }
        }.formStyle(.grouped)
    }

    private var dataPage: some View {
        Form {
            Section(menuText("配置备份")) {
                if store.recovered { Text(menuText("上次配置无法读取，已载入可用的备份或预设。")).foregroundStyle(.orange) }
                Button(menuText("导出配置…")) {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.json]
                    panel.nameFieldStringValue = "菜单栏分组.json"
                    if panel.runModal() == .OK, let url = panel.url {
                        do { try JSONEncoder().encode(store.config).write(to: url, options: .atomic) }
                        catch { message = menuText("导出失败，请选择可写入的位置。") }
                    }
                }
                Button(menuText("导入配置…")) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.json]
                    if panel.runModal() == .OK, let url = panel.url {
                        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 20_000_000,
                              let data = try? Data(contentsOf: url), (try? MenuGroupsConfig.decode(data)) != nil else {
                            message = menuText("文件格式不兼容或已损坏，未覆盖当前配置。"); return
                        }
                        imported = data; restore = true
                    }
                }
                Button(menuText("恢复上一次自动备份…")) { imported = nil; restore = true }.disabled(!store.hasBackup)
                Text(menuText("每次启动后首次修改前、移除项目或导入前自动备份。导出文件含应用及文件夹路径、自定义图标，不含未读数。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(menuText("只读命令行")) {
                Text(menuText("查看项目列表与未读状态")).font(.headline)
                if let path = Bundle.main.executablePath {
                    Text("\"\(path)\" list\n\"\(path)\" status --id com.apple.MobileSMS")
                        .font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                }
            }
        }.formStyle(.grouped)
    }
}

private struct MenuFoldSettings: View {
    let groupsEnabled: Bool
    @ObservedObject private var fold = MenuBarFold.shared
    @ObservedObject private var permission = AccessibilityPermissionStore.shared

    private var autoHideDuration: some View {
        let title = menuText(fold.twoLevels ? "一级自动收起" : "自动收起")
        let seconds = Binding(get: { fold.autoHideSeconds },
                              set: { fold.setAutoHideSeconds(min(600, max(1, $0))) })
        return HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body)
                Text(menuText(fold.twoLevels
                    ? "仅常用区自动收起。展开全部后保持显示。"
                    : "点箭头展开图标后开始计时。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            TextField(title, value: seconds, format: .number.grouping(.never))
                .labelsHidden().textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 48)
                .accessibilityLabel(title + " (" + menuText("秒") + ")")
            Text(menuText("秒")).foregroundStyle(.secondary)
            Stepper(title, value: seconds, in: 1...600).labelsHidden()
        }
        .help("1–600 " + menuText("秒"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            MenuSettingSwitch(menuText("折叠菜单栏图标"),
                              isOn: Binding(get: { fold.enabled }, set: { fold.setEnabled($0) }))
            if fold.enabled && groupsEnabled {
                if MenuBarFold.native {
                    MenuSettingSwitch(menuText("二级折叠"),
                                      isOn:Binding(get:{ fold.twoLevels },set:{ fold.setTwoLevels($0) }))
                }
                autoHideDuration
                if fold.twoLevels {
                    HStack(spacing: 9) {
                        Text(menuText("二级")).foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius:1).frame(width:1.5,height:13)
                        Text(menuText("常用")).foregroundStyle(Color.accentColor)
                        Image(systemName:fold.folded ? "chevron.left" : "chevron.right").fontWeight(.semibold)
                        Text(menuText("常驻"))
                        Spacer(minLength:0)
                    }.font(.caption.weight(.medium)).padding(.vertical, 3)
                    Text(menuText("点竖线显示全部。按住 ⌘，把常用图标拖到竖线和箭头之间。再点竖线只看常用。"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                } else {
                    Text(menuText(MenuBarFold.native
                        ? "按住 ⌘ 拖动图标。单箭头收起左侧和系统双箭头中的图标，右侧保留。"
                        : "按住 ⌘ 将图标拖到分隔线左侧，点箭头收起或展开。"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                HStack(spacing: 8) {
                    if MenuBarFold.native && !permission.isAuthorized {
                        Button(menuText("前往设置")) {
                            permission.requestAuthorizationPrompt()
                            permission.openSystemSettings()
                        }
                    } else {
                        Button(menuText(fold.arrowTitle)) { fold.toggle() }
                        if fold.twoLevels {
                            Button(menuText(fold.lineTitle)) { fold.toggleSecondary() }
                        }
                        if fold.busy { ProgressView().controlSize(.mini) }
                    }
                }.disabled(fold.busy)
                if !fold.capture.isEmpty {
                    Label(fold.capture.descriptions.map(menuText).joined(separator:" · "), systemImage:"circle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                if MenuBarFold.native && !permission.isAuthorized {
                    Text(menuText("请允许 Dynamic Island for Mac 使用辅助功能来读取菜单栏位置。"))
                        .font(.caption).foregroundStyle(.secondary)
                } else if let notice = fold.notice {
                    Text(menuText(notice)).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal:false,vertical:true)
                }
            }
        }
        .onAppear { permission.refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            permission.refreshStatus()
        }
    }
}

private struct MenuAccessHint: View {
    @ObservedObject private var permission = AccessibilityPermissionStore.shared
    @State private var help = false
    var body: some View {
        HStack {
            Image(systemName: permission.isAuthorized ? "checkmark.shield" : "lock.shield")
                .foregroundStyle(permission.isAuthorized ? Color.green : Color.orange)
            Text(permission.isAuthorized ? menuText("只读取程序坞提供的角标，不读取消息内容。") : menuText("未读角标与废纸篓需要辅助功能权限。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if !permission.isAuthorized {
                Button(menuText("如何开启")) { help = true }.controlSize(.small)
                    .popover(isPresented: $help) {
                        VStack(alignment: .leading, spacing: 11) {
                            Text(menuText("允许辅助功能")).font(.headline)
                            Text(menuText("系统设置 → 隐私与安全性 → 辅助功能 → 打开 Dynamic Island for Mac，按系统提示确认后返回。"))
                                .lineSpacing(5).frame(width: 275, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                            HStack {
                                Button(menuText("检查权限")) { permission.refreshStatus(); if permission.isAuthorized { help = false } }
                                Button(menuText("前往设置")) { permission.requestAuthorizationPrompt(); permission.openSystemSettings() }
                                    .buttonStyle(.borderedProminent)
                            }
                        }.padding(18)
                    }
            }
        }
        .onAppear { permission.refreshStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permission.refreshStatus() }
    }
}

private extension View {
    func menuCard() -> some View {
        self.frame(maxWidth: .infinity)
            .background(Color.primary.opacity(0.037), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.085), lineWidth: 0.7))
    }
}

private struct MenuGroupList: View {
    @ObservedObject var store: MenuGroupsStore
    let parent: UUID?
    let edit: (MenuAppGroup) -> Void
    @State private var selection = Set<UUID>()
    @State private var anchor: UUID?
    @State private var confirmDelete = false
    @State private var invalid = false
    @State private var moving: UUID?
    private var rows: [MenuAppGroup] { store.config.children(parent) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(parent == nil ? menuText("菜单栏图标") : menuText("组内项目")).font(.headline)
                Text("\(rows.filter(\.enabled).count) / \(rows.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button { addApps() } label: { Label(menuText("添加应用"), systemImage: "plus") }.controlSize(.small)
            }
            VStack(spacing: 0) {
                if rows.isEmpty {
                    VStack(spacing: 7) {
                        Image(systemName: "square.stack.3d.up").font(.title2)
                        Text(menuText("添加应用或将应用拖到这里")).font(.callout)
                    }.foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 110)
                }
                ForEach(rows) { node in
                    row(node)
                    Divider().padding(.leading, 11)
                }
                toolbar
            }
            .menuCard().dropDestination(for: URL.self) { urls, _ in insert(urls) }
        }
        .onChange(of: rows.map(\.id)) { _, current in
            selection.formIntersection(Set(current))
        }
        .alert(menuText("移除选中的项目？"), isPresented: $confirmDelete) {
            Button(menuText("取消"), role: .cancel) {}
            Button(menuText("移除"), role: .destructive) {
                store.saveBackup(store.config)
                var next = store.config
                for id in selection.intersection(Set(rows.map(\.id))) { next.remove(id) }
                store.config = next
                selection.removeAll()
            }
        } message: { Text(menuText("会移除分组中的子项。磁盘上的应用、文件夹和文件均会保留。")) }
        .alert(menuText("请选择有效的 Mac 应用"), isPresented: $invalid) { Button(menuText("好")) {} }
    }

    private func row(_ node: MenuAppGroup) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "circle.grid.2x2.fill").font(.system(size: 10)).foregroundStyle(.tertiary)
                .frame(width: 15, height: 34).contentShape(Rectangle())
                .onDrag { moving = node.id; return NSItemProvider(object: node.id.uuidString as NSString) }
                .help(menuText("拖动调整顺序"))
            MenuGroupTile(group: node, size: 26)
            Text(node.title).lineLimit(1)
            Spacer(minLength: 2)
            if node.pinned && parent == nil { Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary) }
            if node.isGroup {
                Text(String(store.config.children(node.id).count) + " " + menuText("项")).font(.caption).foregroundStyle(.secondary)
            }
            Button { edit(node) } label: {
                Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).help(menuText("编辑") + " " + node.title).accessibilityLabel(menuText("编辑") + " " + node.title)
            Toggle(menuText("启用") + " " + node.title, isOn: store.binding(node).enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 12).frame(height: 43)
        .background(selection.contains(node.id) ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { edit(node) }
        .onTapGesture {
            let flags = NSEvent.modifierFlags
            if flags.contains(.shift), let start = rows.firstIndex(where: { $0.id == anchor }),
               let end = rows.firstIndex(where: { $0.id == node.id }) {
                selection = Set(rows[min(start,end)...max(start,end)].map(\.id))
            } else if flags.contains(.command) {
                if !selection.insert(node.id).inserted { selection.remove(node.id) }
            } else { selection = [node.id] }
            anchor = node.id
        }
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            guard let moving, rows.contains(where: { $0.id == moving }) else { return false }
            self.moving = nil
            store.config.reorder(moving, before: node.id)
            return true
        }
        .contextMenu {
            Button(menuText("编辑…")) { edit(node) }
            if parent == nil { Button(node.pinned ? menuText("取消固定") : menuText("固定到菜单栏")) { store.config.edit(node.id) { $0.pinned.toggle() } } }
            Menu(menuText("移到")) {
                if parent != nil { Button(menuText("菜单栏顶层")) { store.config.move(node.id, to: nil) } }
                ForEach(store.config.groups.filter { $0.isGroup && $0.id != parent && !store.config.subtree(node.id).contains($0.id) }) { group in
                    Button(group.title) { store.config.move(node.id, to: group.id) }
                }
            }
            Divider()
            Button(menuText("移除…"), role: .destructive) { selection = [node.id]; confirmDelete = true }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Menu {
                Button(menuText("添加应用…")) { addApps() }
                Button(menuText("添加文件夹…")) { addFolder() }
                Button(menuText("添加废纸篓")) {
                    store.config.groups.append(MenuAppGroup(name: menuText("废纸篓"), glyph: .tools, parent: parent, trash: true, original: true))
                }.disabled(store.config.groups.contains(where: \.trash))
            } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(menuText("添加项目"))
            Divider().frame(height: 14)
            Button { confirmDelete = true } label: { Image(systemName: "minus") }
                .disabled(selection.isEmpty).help(menuText("移除项目"))
            Divider().frame(height: 14)
            Button {
                var config = store.config
                let node = MenuAppGroup(name: parent == nil ? menuText("新分组") : menuText("新子组"), glyph: .favorite, parent: parent)
                config.groups.append(node)
                for item in rows where selection.contains(item.id) { config.move(item.id, to: node.id) }
                store.config = config
                selection.removeAll()
                edit(node)
            } label: { Image(systemName: "folder.badge.plus") }.help(menuText("新建分组或将选中项目编组"))
            Spacer()
            if !selection.isEmpty {
                Button { selection.removeAll() } label: { Image(systemName: "xmark.circle.fill") }.help(menuText("取消选择"))
            }
            if !selection.isEmpty { Text(menuText("已选") + " " + String(selection.count)).font(.caption).foregroundStyle(.secondary) }
        }.buttonStyle(.plain).padding(.horizontal, 13).frame(height: 32)
    }

    private func addApps() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = menuText("添加")
        if panel.runModal() == .OK && !insert(panel.urls) { invalid = true }
    }
    private func insert(_ urls: [URL]) -> Bool {
        let apps = urls.compactMap(MenuGroupApp.init)
        guard !apps.isEmpty else { return false }
        store.config.add(apps, to: parent)
        return true
    }
    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = menuText("添加")
        if panel.runModal() == .OK, let url = panel.url {
            let node = MenuAppGroup(name: url.lastPathComponent, glyph: .work, parent: parent, folder: url.path, original: true)
            store.config.groups.append(node)
        }
    }
}

struct MenuGroupTile: View {
    let group: MenuAppGroup
    let size: CGFloat
    var body: some View {
        let image = group.image
        let layout = MenuIconPlacement(group, size: group.size ?? .normal, source: image.size)
        let ratio = size / max(22, layout.slot)
        Image(nsImage: image).resizable().scaledToFit()
            .frame(width: layout.box.width * ratio, height: layout.box.height * ratio)
            .foregroundStyle(.primary)
            .offset(y: (11 - layout.box.midY) * ratio)
            .frame(width: size, height: size)
    }
}

struct MenuGroupEditor: View {
    @ObservedObject var store: MenuGroupsStore
    let root: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID] = []
    @State private var apps = false
    @State private var showIcons = false
    @State private var error = false

    var body: some View {
        VStack(spacing: 0) {
            if let item = store.config.group(path.last ?? root) {
                let node = store.binding(item)
                HStack(spacing: 11) {
                    if !path.isEmpty {
                        Button { path.removeLast(); apps = true } label: { Image(systemName: "chevron.left") }.help(menuText("返回上一级"))
                    }
                    MenuGroupTile(group: item, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        TextField(menuText("名称"), text: node.name).textFieldStyle(.plain).font(.system(size: 16, weight: .semibold))
                        Text(item.isGroup ? menuText("应用分组") : item.isShortcut ? menuText("快捷入口") : menuText("应用图标"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if item.isGroup {
                        Picker(menuText("分组选项"), selection: $apps) { Text(menuText("设置")).tag(false); Text(menuText("应用")).tag(true) }
                            .labelsHidden().pickerStyle(.segmented).frame(width: store.config.language?.resolved == .german ? 180 : 145)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 14)
                Divider()
                if item.isGroup && apps {
                    ScrollView {
                        MenuGroupList(store: store, parent: item.id) { child in path.append(child.id); apps = false }
                            .padding(20)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 14) {
                            VStack(spacing: 9) {
                                if item.parent == nil {
                                    MenuSettingSwitch(menuText("固定到菜单栏"), isOn: node.pinned)
                                    if item.isGroup {
                                        Text(menuText("未固定时，组内所有应用退出后自动隐藏。"))
                                            .font(.caption).foregroundStyle(.secondary)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    Divider()
                                }
                                HStack {
                                    Text(menuText("菜单栏图标"))
                                    Spacer()
                                    Button { showIcons = true } label: {
                                        HStack {
                                            MenuGroupTile(group: item, size: 20)
                                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                                        }
                                    }.popover(isPresented: $showIcons) { iconPicker(node) }
                                    Button(menuText("上传…")) { upload(node) }
                                }
                                Divider()
                                HStack {
                                    Text(menuText("图标大小"))
                                    Spacer()
                                    Picker(menuText("图标大小"), selection: node.size) {
                                        Text(menuText("跟随全局")).tag(MenuIconSize?.none)
                                        ForEach(MenuIconSize.allCases, id: \.self) { Text(menuText($0.rawValue)).tag(Optional($0)) }
                                    }.labelsHidden().fixedSize()
                                }
                                if item.customPNG != nil || (item.original && !item.trash) {
                                    Divider()
                                    MenuSettingSwitch(menuText("透明底单色图标"), isOn: node.adaptive)
                                }
                            }.padding(13).menuCard()
                            if item.customPNG != nil {
                                MenuIconAdjustment(node: node, defaultSize: store.config.size)
                            }
                            if !item.isShortcut { badgeSettings(node) }
                            if !item.isShortcut || item.trash {
                                VStack(spacing: 10) {
                                    if item.trash {
                                        MenuSettingSwitch(menuText("为空时淡化图标"), isOn: Binding(get: { item.noUnread == .dim },
                                            set: { node.wrappedValue.noUnread = $0 ? .dim : .show }))
                                    } else {
                                        rule(menuText("没有未读时"), node.noUnread)
                                        if !item.isGroup {
                                            Divider()
                                            rule(menuText("未运行时"), node.stopped)
                                        }
                                    }
                                }.padding(13).menuCard()
                            }
                        }.toggleStyle(.switch).controlSize(.small).padding(18)
                    }.id(item.id)
                }
                Divider()
                HStack {
                    Text(menuText("更改自动保存")).foregroundStyle(.secondary).font(.caption)
                    Spacer()
                    Button(menuText("完成")) { dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }.padding(.horizontal, 20).padding(.vertical, 12)
            }
        }.frame(width: 468, height: 552)
        .alert(menuText("无法使用该图标"), isPresented: $error) { Button(menuText("好")) {} }
            message: { Text(menuText("请选择有效的 SVG、PNG、JPEG、TIFF 或 ICNS 图像。")) }
    }

    private func rule(_ name: String, _ value: Binding<MenuVisibility?>) -> some View {
        HStack {
            Text(name)
            Spacer()
            Picker(name, selection: value) {
                Text(menuText("跟随全局")).tag(MenuVisibility?.none)
                ForEach(MenuVisibility.allCases, id: \.self) { Text(menuText($0.rawValue)).tag(Optional($0)) }
            }.labelsHidden().fixedSize()
        }
    }

    private func badgeSettings(_ node: Binding<MenuAppGroup>) -> some View {
        let item = node.wrappedValue
        return VStack(spacing: 10) {
            HStack {
                Text(menuText("角标样式"))
                Spacer()
                Text(menuText("效果预览")).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(MenuBadgeStyle.allCases, id: \.self) { style in
                    let selected = item.badge == style
                    let preview = previewImage(item, style)
                    Button { node.wrappedValue.badge = style } label: {
                        VStack(spacing: 5) {
                            Image(nsImage: preview).frame(height: 23)
                            Text(menuText(style.rawValue)).font(.caption.weight(.medium))
                        }.frame(maxWidth: .infinity).padding(.vertical, 7)
                            .background(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
                                        in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 1.3))
                    }.buttonStyle(.plain)
                }
            }
            if item.badge != .dot { MenuSettingSwitch(menuText("显示未读数量"), isOn: node.showCount) }
            Divider()
            HStack(spacing: 8) {
                Text(menuText("强调色"))
                Spacer()
                Button { node.wrappedValue.color = nil } label: {
                    Image(systemName: "circle.lefthalf.filled").font(.system(size: 17)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).help(menuText("跟随系统"))
                ForEach([NSColor.systemRed, .systemOrange, .systemGreen, .systemBlue, .systemPurple, .systemPink], id: \.self) { color in
                    Button { setColor(Color(nsColor: color), node) } label: {
                        Circle().fill(Color(nsColor: color)).frame(width: 17, height: 17)
                            .overlay {
                                if let a = item.highlight, let b = color.usingColorSpace(.sRGB),
                                   abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent) +
                                      abs(a.blueComponent - b.blueComponent) < 0.03 {
                                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                }
                            }
                    }.buttonStyle(.plain)
                }
                ColorPicker(menuText("自选颜色"), selection: Binding(get: { Color(nsColor: item.highlight ?? .systemRed) },
                    set: { setColor($0, node) }), supportsOpacity: false).labelsHidden().frame(width: 17, height: 17).clipShape(Circle())
                    .overlay(Circle().fill(AngularGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .blue, .purple, .pink], center: .center)).allowsHitTesting(false)).help(menuText("自选颜色"))
            }
            if let id = item.app?.id.lowercased(), id.contains("slack") || id.contains("discord") {
                Divider()
                MenuSettingSwitch(menuText("显示无数字的未读圆点"), isOn: node.includeDots)
            }
        }.padding(13).menuCard()
    }

    private func setColor(_ color: Color, _ node: Binding<MenuAppGroup>) {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
        node.wrappedValue.color = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
    }

    private func previewImage(_ item: MenuAppGroup, _ style: MenuBadgeStyle) -> NSImage {
        var copy = item
        copy.badge = style
        let status = MenuItemStatus(count: 3, dot: false, running: true, visibility: .show)
        return MenuBadgeArt.draw(copy, state: status, config: store.config)
    }

    private func iconPicker(_ node: Binding<MenuAppGroup>) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(menuText("推荐图标")).font(.headline)
                Spacer()
                if !node.wrappedValue.isGroup {
                    Button(menuText("原始图标")) {
                        var item = node.wrappedValue
                        item.resetPlacement(); item.customPNG = nil; item.original = true; item.adaptive = false
                        node.wrappedValue = item; showIcons = false
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                ForEach(MenuGroupGlyph.allCases, id: \.self) { glyph in
                    Button {
                        var next = node.wrappedValue
                        next.resetPlacement(); next.customPNG = nil; next.glyph = glyph; next.original = false
                        node.wrappedValue = next; showIcons = false
                    } label: {
                        VStack(spacing: 5) {
                            MenuGroupTile(group: MenuAppGroup(name: glyph.info.name, glyph: glyph), size: 34)
                            Text(menuText(glyph.info.name)).font(.caption)
                        }
                    }.buttonStyle(.plain)
                }
                Button { showIcons = false; upload(node) } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 19)).frame(width: 34, height: 34)
                        Text(menuText("上传…")).font(.caption)
                    }.foregroundStyle(Color.accentColor)
                }.buttonStyle(.plain).help(menuText("上传自定义图标…"))
            }
        }.padding(16).frame(width: 322)
    }

    private func upload(_ node: Binding<MenuAppGroup>) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.svg, .png, .jpeg, .tiff, .icns]
        panel.prompt = menuText("使用图标")
        if panel.runModal() == .OK, let url = panel.url {
            guard let png = MenuGroupGlyph.thumbnail(url) else { error = true; return }
            var next = node.wrappedValue
            next.resetPlacement(); next.customPNG = png; next.adaptive = true
            node.wrappedValue = next
        }
    }
}

private struct MenuIconAdjustment: View {
    @Binding var node: MenuAppGroup
    let defaultSize: MenuIconSize

    private func preview(_ glyph: MenuGroupGlyph?) -> NSImage {
        var sample = glyph.map { MenuAppGroup(name: "", glyph: $0) } ?? node
        sample.size = node.size ?? defaultSize
        return MenuBadgeArt.draw(sample, state: MenuItemStatus(count: 0, dot: false, running: false, visibility: .show),
                                 config: MenuGroupsConfig())
    }

    var body: some View {
        let size = node.size ?? defaultSize
        let source = node.image.size
        let layout = MenuIconPlacement(node, size: size, source: source)
        let scale = Binding<Double>(get: { Double(layout.percent) }, set: { value in
            var copy = node
            copy.customScalePercent = Int(value.rounded())
            copy.customRiseSteps = MenuIconPlacement(copy, size: size, source: source).steps
            node = copy
        })
        let offset = Binding<Double>(get: { Double(layout.steps) }, set: { value in
            node.customRiseSteps = Int(value.rounded())
        })
        let limit = Double(max(1, layout.maxSteps))
        VStack(spacing: 10) {
            HStack {
                Text(menuText("图标微调")).fontWeight(.medium)
                Spacer()
                HStack(spacing: 10) {
                    Image(nsImage: preview(.browser)).opacity(0.6)
                    Image(nsImage: preview(nil))
                    Image(nsImage: preview(.work)).opacity(0.6)
                }.padding(.horizontal, 8).frame(height: 30)
                    .background(.primary.opacity(0.06), in: Capsule())
                    .accessibilityLabel(menuText("效果预览"))
                Spacer()
                Button(menuText("重置")) { node.resetPlacement() }
                    .disabled(layout.percent == 100 && layout.steps == 0)
            }
            HStack {
                Text(menuText("缩放")).frame(minWidth: 64, alignment: .leading)
                Slider(value: scale, in: 60...Double(layout.maxPercent))
                    .accessibilityLabel(menuText("缩放"))
                Text(String(layout.percent) + "%").monospacedDigit().frame(width: 64, alignment: .trailing)
            }
            HStack {
                Text(menuText("上下位置")).frame(minWidth: 64, alignment: .leading)
                Slider(value: offset, in: -limit...limit)
                    .disabled(layout.maxSteps == 0)
                    .accessibilityLabel(menuText("上下位置"))
                HStack(spacing: 3) {
                    if layout.steps != 0 {
                        Image(systemName: layout.steps > 0 ? "arrow.up" : "arrow.down")
                        Text(String(format: "%.1f", Double(abs(layout.steps)) / 2) + " " + menuText("点"))
                    } else { Text(menuText("居中")) }
                }.monospacedDigit().frame(minWidth: 64, alignment: .trailing)
            }
        }.padding(13).menuCard()
    }
}
