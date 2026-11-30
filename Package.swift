// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "FKeys",
    platforms: [.macOS(.v15)],
    products: [
        // The app ships as "MXKey Mini"; the binary (process name) is MXKeyMini.
        .executable(name: "MXKeyMini", targets: ["FKeys"]),
        .executable(name: "fkeys-probe", targets: ["fkeys-probe"]),
    ],
    targets: [
        // Pure logic (HID++ packets, key map, battery rules). No AppKit, testable.
        .target(name: "FKeysKit"),
        // Device I/O over IOKit HID, shared by the app and the probe CLI.
        .target(name: "FKeysHID", dependencies: ["FKeysKit"]),
        .executableTarget(name: "FKeys", dependencies: ["FKeysKit", "FKeysHID"]),
        .executableTarget(name: "fkeys-probe", dependencies: ["FKeysKit", "FKeysHID"]),
        .testTarget(name: "FKeysKitTests", dependencies: ["FKeysKit"]),
    ]
)
