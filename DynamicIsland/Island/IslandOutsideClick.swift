// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
import AppKit
import SwiftUI

/// Geometry only. SwiftUI may detach this view during layout or a transition.
/// The monitors live on the owning panel for its entire lifetime.
struct IslandOutsideClick: NSViewRepresentable {
    let shape: AnyShape
    let isCompact: Bool

    func makeNSView(context: Context) -> Boundary { Boundary() }
    func updateNSView(_ view: Boundary, context: Context) {
        view.shape = shape
        view.isCompact = isCompact
        if isCompact { view.notifyCompactLayout() }
    }

    final class Boundary: NSView {
        var shape = AnyShape(Rectangle())
        var isCompact = false
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let panel = window as? DynamicIslandWindow, panel.islandBoundary === self {
                panel.islandBoundary = nil
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            (window as? DynamicIslandWindow)?.islandBoundary = self
            if isCompact { notifyCompactLayout() }
        }

        func notifyCompactLayout() {
            (window?.contentView as? IslandSurface)?.compactBoundaryMounted(self)
        }

        func containsScreenPoint(_ point: CGPoint) -> Bool {
            guard let window else { return false }
            let local = convert(window.convertPoint(fromScreen: point), from: nil)
            return shape.path(in: bounds).contains(local)
        }
    }
}
