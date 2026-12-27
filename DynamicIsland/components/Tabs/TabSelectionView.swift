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

import AtollExtensionKit
import SwiftUI
import Defaults
import AppKit

struct TabModel: Identifiable {
    let id: String
    let label: String
    let icon: String
    let view: NotchViews
    var exitKey: String { IslandClosePolicy.key(view, extensionID: experienceID) }
    let experienceID: String?
    let accentColor: Color?

    init(label: String, icon: String, view: NotchViews, experienceID: String? = nil, accentColor: Color? = nil) {
        self.id = experienceID.map { "extension-\($0)" } ?? "system-\(view)-\(label)"
        self.label = label
        self.icon = icon
        self.view = view
        self.experienceID = experienceID
        self.accentColor = accentColor
    }
}

@MainActor
struct IslandTabs: DynamicProperty {
    @ObservedObject private var extensionNotchExperienceManager = ExtensionNotchExperienceManager.shared
    @Default(.enableTimerFeature) var enableTimerFeature
    @Default(.enableStatsFeature) var enableStatsFeature
    @Default(.enableColorPickerFeature) var enableColorPickerFeature
    @Default(.timerDisplayMode) var timerDisplayMode
    @Default(.enableThirdPartyExtensions) private var enableThirdPartyExtensions
    @Default(.enableExtensionNotchExperiences) private var enableExtensionNotchExperiences
    @Default(.enableExtensionNotchTabs) private var enableExtensionNotchTabs
    @Default(.showCalendar) private var showCalendar
    @Default(.showMirror) private var showMirror
    @Default(.showStandardMediaControls) private var showStandardMediaControls
    @Default(.enableMinimalisticUI) private var enableMinimalisticUI
    @Default(.enableIslandTranslate) private var translation
    @Default(.enableIslandWeather) private var weather
    @Default(.enableClipboardManager) private var clipboard
    @Default(.enableTerminalFeature) private var terminal
    @Default(.dynamicShelf) private var shelf
    @Default(.enableNotes) private var notes
    @Default(.enableLLMUsageFeature) private var usage
    @Default(.enableIslandCapture) private var capture
    
    var tabs: [TabModel] {
        var tabsArray: [TabModel] = []

        if homeTabVisible {
            tabsArray.append(TabModel(label: "音乐", icon: "music.note", view: .home))
        }
        if weather { tabsArray.append(TabModel(label: "天气", icon: "cloud.sun.fill", view: .weather)) }
        if showCalendar { tabsArray.append(TabModel(label: "日历", icon: "calendar", view: .calendar)) }
        if usage { tabsArray.append(TabModel(label: "用量", icon: "chart.bar.doc.horizontal", view: .llmUsage)) }
        if capture { tabsArray.append(TabModel(label: "截屏与录屏", icon: "camera.viewfinder", view: .capture)) }
        if enableStatsFeature { tabsArray.append(TabModel(label: "系统监控", icon: "chart.xyaxis.line", view: .stats)) }
        if terminal { tabsArray.append(TabModel(label: "终端", icon: "apple.terminal", view: .terminal)) }
        if translation { tabsArray.append(TabModel(label: "翻译与朗读", icon: "translate", view: .translate)) }
        if clipboard { tabsArray.append(TabModel(label: "剪贴板", icon: "doc.on.clipboard", view: .clipboard)) }
        if shelf { tabsArray.append(TabModel(label: "文件投放", icon: "tray.fill", view: .shelf)) }
        if enableTimerFeature && timerDisplayMode == .tab {
            tabsArray.append(TabModel(label: "倒计时", icon: "timer", view: .timer))
        }

        if notes { tabsArray.append(TabModel(label: "笔记", icon: "note.text", view: .notes)) }
        if extensionTabsEnabled {
            for payload in extensionTabPayloads {
                guard let tab = payload.descriptor.tab else { continue }
                let accent = payload.descriptor.accentColor.swiftUIColor
                let iconName = tab.iconSymbolName ?? "puzzlepiece.extension"
                tabsArray.append(
                    TabModel(
                        label: tab.title,
                        icon: iconName,
                        view: .extensionExperience,
                        experienceID: payload.descriptor.id,
                        accentColor: accent
                    )
                )
            }
        }
        return tabsArray
    }
    private var extensionTabsEnabled: Bool {
        enableThirdPartyExtensions && enableExtensionNotchExperiences && enableExtensionNotchTabs
    }

    private var extensionTabPayloads: [ExtensionNotchExperiencePayload] {
        extensionNotchExperienceManager.activeExperiences.filter { $0.descriptor.tab != nil }
    }

    private var homeTabVisible: Bool {
        if enableMinimalisticUI {
            return true
        }
        return showStandardMediaControls || showMirror
    }

}

struct TabSelectionView: View {
    @ObservedObject var coordinator = DynamicIslandViewCoordinator.shared
    var catalog = IslandTabs()
    enum Side { case media, tools }
    var side: Side = .media
    let selection: NotchViews
    var body: some View {
        let all = catalog.tabs
        let group = all.filter { $0.view.usesCompactIslandWidth == (side == .media) }
        ViewThatFits(in: .horizontal) {
            row(group, limit: group.count)
            row(group, limit: 5)
            row(group, limit: 3)
            row(group, limit: 1)
        }
        .onChange(of: all.map(\.id)) { _, _ in
            if side == .media { ensureValidSelection(with: all) }
        }
        .onAppear {
            if side == .media { ensureValidSelection(with: all) }
        }
    }

    private func select(_ tab: TabModel) {
        if tab.view == .extensionExperience { coordinator.selectedExtensionExperienceID = tab.experienceID }
        guard coordinator.currentView != tab.view else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { coordinator.currentView = tab.view }
    }

    @ViewBuilder private func row(_ group: [TabModel], limit: Int) -> some View {
        let count = group.count > limit ? max(0, limit - 1) : group.count
        let extra = Array(group.dropFirst(count))
        if !group.isEmpty {
            HStack(spacing: 2) {
                ForEach(Array(group.prefix(count))) { tab in
                    let active = isSelected(tab)
                    let accent = tab.accentColor ?? (tab.view == .capture ? Color.orange : .mint)
                    TabButton(label: tab.label, icon: tab.icon, selected: active, compact: true) { select(tab) }
                        .foregroundStyle(active ? accent : .white.opacity(0.74))
                        .background(active ? accent.opacity(0.20) : .clear, in: RoundedRectangle(cornerRadius: 8))
                }
                if !extra.isEmpty {
                    Menu {
                        ForEach(extra) { tab in
                            Button { select(tab) } label: { Label(tab.label, systemImage: tab.icon) }
                        }
                    } label: {
                        Image(systemName: extra.first(where: isSelected)?.icon ?? "ellipsis")
                            .foregroundStyle(extra.contains(where: isSelected) ? Color.mint : Color.white)
                            .frame(width: 26, height: 25)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多工具")
                }
            }
            .padding(3)
            .background(.black.opacity(0.33), in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.10)).allowsHitTesting(false) }
            .fixedSize()
        }
    }

    private func isSelected(_ tab: TabModel) -> Bool {
        if tab.view == .extensionExperience {
            return selection == .extensionExperience
                && coordinator.selectedExtensionExperienceID == tab.experienceID
        }
        return selection == tab.view
    }

    private func ensureValidSelection(with tabs: [TabModel]) {
        guard !tabs.isEmpty else { return }
        // Validation can run after another click. Use the latest committed
        // selection here, while both tab rows render the parent's snapshot.
        if tabs.contains(where: { $0.view == coordinator.currentView &&
            ($0.view != .extensionExperience || $0.experienceID == coordinator.selectedExtensionExperienceID) }) {
            return
        }
        guard let first = tabs.first else { return }
        if first.view == .extensionExperience {
            coordinator.selectedExtensionExperienceID = first.experienceID
        } else {
            coordinator.selectedExtensionExperienceID = nil
        }
        coordinator.currentView = first.view
    }
}

#Preview {
    DynamicIslandHeader().environmentObject(DynamicIslandViewModel())
}
