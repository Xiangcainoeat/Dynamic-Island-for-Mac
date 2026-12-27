// Dynamic Island for Mac (Atoll Local 1.2.5), 2026-12-27. GPL-3.0. See NOTICE.
#if compiler(<6.2)
import SwiftUI
// macOS 15 SDK compatibility when compiling with the standalone Command Line Tools.
struct IslandMaterial {
    var color: Color = .clear
    static let clear = IslandMaterial()
    func tint(_ color: Color) -> Self { .init(color: color) }
    func interactive() -> Self { self }
}
extension View {
    func glassEffect<S: Shape>(_ material: IslandMaterial, in shape: S) -> some View {
        background(.ultraThinMaterial, in: shape).background(material.color, in: shape)
    }
}
#endif
