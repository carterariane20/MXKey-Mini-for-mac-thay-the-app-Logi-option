# FKeys

Menu bar app replacing Logi Options+ for the MX Keys Mini for Mac (BLE, 046D:B36A) on macOS 15.

- Build + install to /Applications: `./build.sh [--open]`
- Tests: `swift test --scratch-path ~/Library/Developer/FKeys/test-build`
- Probe CLI: `swift run --scratch-path ~/Library/Developer/FKeys/build fkeys-probe`
- Swift 6.1 (Command Line Tools, no Xcode), Swift 6 language mode, macOS 15 APIs only.

Modules
- `FKeysKit`: pure logic, no AppKit/IOKit. `KeyAction.swift` is the shared contract; do not change without the main session.
- `FKeysHID`: IOKit HID + HID++ 2.0 (device I/O, ReprogControls 0x1B04, Backlight 0x1982, Battery 0x1004/0x1000).
- `FKeys`: the app (menu bar, Settings, actions, Caps Lock HUD).
- `fkeys-probe`: CLI for inspecting the keyboard.

Every task: `swift build` passes with no new warnings and `swift test` passes. Log with `os.Logger(subsystem: "com.huytam.fkeys", category: ...)`.
