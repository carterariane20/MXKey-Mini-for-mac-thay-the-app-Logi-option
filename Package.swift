// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "MXKeyMini",
    platforms: [.macOS(.v15)],
    products: [
        // The app ships as "MXKey Mini"; the binary (process name) is MXKeyMini.
        .executable(name: "MXKeyMini", targets: ["MXKeyMini"]),
        .executable(name: "mxkey-probe", targets: ["mxkey-probe"]),
    ],
    targets: [
        // Pure logic (HID++ packets, key map, battery rules). No AppKit, testable.
        .target(name: "MXKeyKit"),
        // Device I/O over IOKit HID, shared by the app and the probe CLI.
        .target(name: "MXKeyHID", dependencies: ["MXKeyKit"]),
        .executableTarget(name: "MXKeyMini", dependencies: ["MXKeyKit", "MXKeyHID"]),
        .executableTarget(name: "mxkey-probe", dependencies: ["MXKeyKit", "MXKeyHID"]),
        .testTarget(name: "MXKeyKitTests", dependencies: ["MXKeyKit"]),
    ]
)
