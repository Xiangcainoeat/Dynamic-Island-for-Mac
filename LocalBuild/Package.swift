// swift-tools-version: 5.9
import PackageDescription
let package = Package(name:"Local",defaultLocalization:"en",platforms:[.macOS(.v14)],targets:[
 .target(name:"SwiftTerm",path:"swiftterm/Sources/SwiftTerm",exclude:["iOS","Mac/README.md"],resources:[.copy("Apple/Metal/Shaders.metal")]),
 .target(name:"KeyboardShortcuts",path:"keyboardshortcuts/Sources/KeyboardShortcuts",resources:[.process("Localization")]),
 .target(name:"LaunchAtLogin",path:"launchatlogin-modern/Sources/LaunchAtLogin"),
 .target(name:"Defaults",path:"defaults/Sources/Defaults",resources:[.copy("PrivacyInfo.xcprivacy")]),
 .target(name:"AtollExtensionKit",path:"atollextensionkit/Sources/AtollExtensionKit"),
 .target(name:"MacroVisionKit",path:"macrovisionkit/Sources/MacroVisionKit"),
 .target(name:"SwiftUIIntrospect",path:"swiftui-introspect/Sources"),
 .target(name:"SkyLightWindow",path:"skylightwindow/Sources/SkyLightWindow"),
 .target(name:"InternalCollectionsUtilities",path:"swift-collections/Sources/InternalCollectionsUtilities"),
 .target(name:"OrderedCollections",dependencies:["InternalCollectionsUtilities"],path:"swift-collections/Sources/OrderedCollections")
])
