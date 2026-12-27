// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import AppKit
import Defaults
import SwiftUI

extension Defaults.Keys {
    static let closeIslandOnPointerExit = Key<Bool>("closeIslandOnPointerExit", default: false)
    static let islandPointerExitExceptions = Key<Set<String>>("islandPointerExitExceptions", default: [])
}

/// Clicks outside always dismiss. These preferences only govern pointer exits.
enum IslandClosePolicy {
    static func key(_ tab: NotchViews, extensionID: String?) -> String {
        if tab == .extensionExperience, let extensionID { return "extension.\(extensionID)" }
        return String(describing: tab)
    }

    static func closesOnExit(_ key: String) -> Bool {
        Defaults[.closeIslandOnPointerExit] && !Defaults[.islandPointerExitExceptions].contains(key)
    }
}

struct IslandDismissalSettings: View {
    @Default(.closeIslandOnPointerExit) private var onExit
    @Default(.islandPointerExitExceptions) private var exceptions
    @State private var showExceptions = false
    let highlightID: String
    var catalog = IslandTabs()

    var body: some View {
        Section {
            LabeledContent {
                Label("始终开启", systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.secondary)
            } label: {
                Label("点击卡片外收起", systemImage: "cursorarrow.click.2")
            }
            .settingsHighlight(id: highlightID)
            Toggle(isOn: $onExit) {
                Label("鼠标移出卡片时收起", systemImage: "rectangle.portrait.and.arrow.right")
            }
            if onExit {
                let tabs = catalog.tabs
                let kept = tabs.filter { exceptions.contains($0.exitKey) }
                LabeledContent {
                    Button(kept.isEmpty ? "选择组件…" : "已选 \(kept.count) 个…") {
                        showExceptions = true
                    }
                    .popover(isPresented: $showExceptions, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("移出后保持展开").font(.headline)
                                Spacer()
                                Button("清除例外") { exceptions = [] }
                                    .buttonStyle(.link).disabled(exceptions.isEmpty)
                            }
                            Divider()
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2),
                                      alignment: .leading, spacing: 12) {
                                ForEach(tabs) { tab in
                                    Toggle(isOn: binding(for: tab.exitKey)) {
                                        Label(tab.label, systemImage: tab.icon)
                                            .lineLimit(1)
                                    }.toggleStyle(.checkbox)
                                }
                            }
                        }
                        .padding(18).frame(width: 360)
                    }
                } label: {
                    Label("移出后保持展开", systemImage: "pin")
                    Text(kept.isEmpty ? "可为单个组件添加例外" : kept.map(\.label).joined(separator: "、"))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text("灵动岛收起方式")
        } footer: {
            if onExit { Text("例外组件在鼠标移出后保持展开，点击卡片外仍会收起。") }
        }
    }

    private func binding(for key: String) -> Binding<Bool> {
        Binding(
            get: { exceptions.contains(key) },
            set: { keep in
                if keep { exceptions.insert(key) } else { exceptions.remove(key) }
            }
        )
    }
}

/// A layer-backed wrapper isolates the island animation from SwiftUI and from
/// the settings window's event-tracking loop. No screenshot or bitmap copy.
final class IslandSurface: NSView {
    private var activeMask: CAShapeLayer?
    private var waitingForCompactLayout = false
    var isCollapsing: Bool { activeMask != nil }

    init(hosting: NSView) {
        super.init(frame: hosting.frame)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func cancelCollapse() {
        guard let activeMask else { return }
        self.activeMask = nil
        waitingForCompactLayout = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeMask.removeAllAnimations()
        layer?.mask = nil
        CATransaction.commit()
    }

    /// Keep the final clip over the outgoing view until the new SwiftUI
    /// subtree has received a layout pass. A clock alone cannot tell us this.
    func prepareCompactLayout() -> Bool {
        guard let activeMask, !waitingForCompactLayout else { return false }
        waitingForCompactLayout = true
        activeMask.removeAnimation(forKey: "island.collapse")
        return true
    }

    func compactBoundaryMounted(_ boundary: IslandOutsideClick.Boundary) {
        guard waitingForCompactLayout, let mask = activeMask else { return }
        // AppKit mounts representables from a SwiftUI update. Finish outside
        // that update so forcing layout cannot reenter SwiftUI.
        DispatchQueue.main.async { [weak self, weak mask, weak boundary] in
            guard let self, let mask, self.activeMask === mask,
                  let boundary, let panel = self.window as? DynamicIslandWindow,
                  panel.islandModel?.notchState == .closed,
                  panel.islandBoundary === boundary else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.layoutSubtreeIfNeeded()
            self.displayIfNeeded()
            if self.activeMask === mask, panel.islandBoundary === boundary {
                self.cancelCollapse()
            }
            CATransaction.commit()
        }
    }

    func collapse(from rect: CGRect, to size: CGSize, completion: @escaping () -> Void) {
        guard let layer, !rect.isEmpty, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            completion()
            return
        }
        guard !isCollapsing else { return }
        let target = CGRect(x: rect.midX - size.width / 2, y: rect.maxY - size.height,
                            width: size.width, height: size.height)
        let mask = CAShapeLayer()
        let path = CABasicAnimation(keyPath: "path")
        path.fromValue = CGPath(roundedRect: rect.insetBy(dx: -6, dy: -6),
                                cornerWidth: 19, cornerHeight: 19, transform: nil)
        let radius = min(12, size.height / 2)
        let end = CGPath(roundedRect: target, cornerWidth: radius, cornerHeight: radius, transform: nil)
        path.toValue = end
        path.duration = 0.21
        path.timingFunction = CAMediaTimingFunction(controlPoints: 0.24, 0.70, 0.24, 1.0)
        activeMask = mask

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = bounds
        mask.path = end
        layer.mask = mask
        mask.add(path, forKey: "island.collapse")
        CATransaction.commit()

        // Start the state change after the motion. The mask's model path
        // remains at the compact size until the replacement view is ready.
        DispatchQueue.main.asyncAfter(deadline: .now() + path.duration) { [weak self, weak mask] in
            guard let self, let mask, self.activeMask === mask, !self.waitingForCompactLayout else { return }
            completion()
        }
    }
}
