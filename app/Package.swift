// swift-tools-version:5.9
import PackageDescription
import Foundation

// Ghostty's terminal (libghostty), when scripts/ghostty-kit.sh has built it
// into Vendor/ AND the build asks for it with COLDFALL_GHOSTTY=1. Optional
// twice over on purpose: it's 140 MB, built with Zig and Apple's Metal
// toolchain, so it isn't in the repo; and while it is being brought in, a
// plain `swift build` (and so every release) stays the SwiftTerm app it
// was, whether or not the library happens to be on this Mac. Code that
// uses it checks `#if COLDFALL_GHOSTTY`, a flag set here, not
// `canImport`: a build folder that once held the module still answers yes
// to that after the library is no longer linked, and the link then fails.
let ghosttyKit = Context.packageDirectory + "/Vendor/GhosttyKit.xcframework"
let hasGhostty = ProcessInfo.processInfo.environment["COLDFALL_GHOSTTY"] == "1"
    && FileManager.default.fileExists(atPath: ghosttyKit)

// Shortcuts and Siri find an app's actions (Intents.swift) in a
// Metadata.appintents folder inside the bundle. Xcode makes it from constants
// the compiler writes out on the side; these flags ask for them, and
// scripts/build-app.sh hands them to Xcode's tool. They change nothing in the
// binary, and a build without Xcode just has no actions to offer.
let intentFlags: [SwiftSetting] = [.unsafeFlags(["-emit-const-values", "-Xfrontend", "-const-gather-protocols-file",
                                                 "-Xfrontend", Context.packageDirectory + "/Support/appintents-protocols.json"])]

// Two targets on purpose. ColdfallCore must not import AppKit — that boundary
// is what keeps a future Linux or Windows front end a UI project rather than a
// rewrite. Roughly a third of the code lives below the line and is already
// nothing but file reads and CLI invocations.
let package = Package(
    name: "ProjectColdfall",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ColdfallCore", targets: ["ColdfallCore"]),
        .executable(name: "Coldfall", targets: ["Coldfall"]),
        .executable(name: "coldfall-cli", targets: ["ColdfallCLI"]),
        .executable(name: "coldfall-holder", targets: ["ColdfallHolder"]),
        .executable(name: "coldfall-hub", targets: ["ColdfallHub"]),
        .executable(name: "coldfall-keeper", targets: ["ColdfallKeeper"]),
        .executable(name: "coldfall-test", targets: ["ColdfallTests"]),
    ],
    dependencies: [
        // Pinned to one commit, not tracking main. CI failed on its first run
        // because main had moved to a Swift tools version newer than the
        // runner's — a build that breaks with no change on our side is not a
        // dependency, it is a liability.
        //
        // From a fork, for one line: SwiftTerm 1.20 lists its Metal shader as
        // a processed resource, and Swift 6.4's SwiftPM (macOS 27's Command
        // Line Tools) compiles that with the Metal toolchain, which CLT does not
        // include, so a source build failed with "unable to spawn process
        // metal". The fork is v1.20.0 plus that file moved to the exclude list;
        // the renderer, which Coldfall never turns on, loads the shader source
        // at runtime anyway. Upstream did the same after its 2.0 API break, so
        // this goes away when Coldfall moves to SwiftTerm 2.
        .package(url: "https://github.com/anthonyproctor/SwiftTerm", revision: "969ef554bc4f3746bbe7385032abacff27c82a3a"),
        // Apple's open-source CryptoKit, for Linux only (the mini PC's
        // coldfall-hub: the phone page's notifications and Face ID). A Mac
        // build uses the system's CryptoKit and links none of it. Pinned to
        // 5.2.0's commit, for the same reason as SwiftTerm.
        .package(url: "https://github.com/apple/swift-crypto", revision: "b0b1963823fe828065ef49c09c8c9489f43cf7be"),
    ],
    targets: [
        // No platform UI dependency of any kind.
        .target(name: "ColdfallCore",
                dependencies: [.product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))]),
        // The macOS front end.
        .executableTarget(name: "Coldfall",
                          dependencies: ["ColdfallCore", "SwiftTerm"] + (hasGhostty ? ["GhosttyKit"] : []),
                          swiftSettings: (hasGhostty ? [.define("COLDFALL_GHOSTTY")] : []) + intentFlags,
                          linkerSettings: hasGhostty ? [
                              .linkedFramework("Carbon"), .linkedFramework("Metal"), .linkedFramework("QuartzCore"),
                              .linkedFramework("CoreText"), .linkedFramework("IOSurface"), .linkedLibrary("c++"),
                          ] : []),
        // Proves the core is genuinely headless, and gives a front end in any
        // language something to shell out to.
        .executableTarget(name: "ColdfallCLI", dependencies: ["ColdfallCore"]),
        // Keeps a desk's agent running when the app quits (see Holder). Core
        // only: it runs outside the app and draws nothing.
        .executableTarget(name: "ColdfallHolder", dependencies: ["ColdfallCore"]),
        // What held desks answer to instead of the app, so an update doesn't
        // cut them off from the home network (see Keeper).
        .executableTarget(name: "ColdfallKeeper", dependencies: ["ColdfallCore"]),
        // The phone page on an always-on machine (the mini PC): its own desks
        // in tmux, plus the Mac's while the Mac answers. Core only, for Linux.
        .executableTarget(name: "ColdfallHub", dependencies: ["ColdfallCore"]),
        // Plain executable, not XCTest. XCTest ships with Xcode, and the whole
        // point of this project building on Command Line Tools alone is that a
        // contributor needs no 15GB download — tests that break that promise
        // are worse than tests that are slightly less ergonomic.
        .executableTarget(name: "ColdfallTests", dependencies: ["ColdfallCore"]),
    ] + (hasGhostty ? [.binaryTarget(name: "GhosttyKit", path: "Vendor/GhosttyKit.xcframework")] : [])
)
