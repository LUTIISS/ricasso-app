// swift-tools-version: 6.2
import PackageDescription

// A public class with an `isolated deinit` says `@MainActor` all the same: in optimized builds the compiler of Xcode 26 forgets the
// default as soon as another module uses the class.
let mainActorByDefault: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "Ricasso",
    platforms: [.macOS("26.0")],
    targets: [
        // Rules and state. Knows nothing about macOS services: they come in through protocols.
        .target(name: "RicassoCore", swiftSettings: mainActorByDefault),
        // The macOS side of those protocols: power, sound, pasteboard, hotkeys.
        .target(name: "RicassoSystem", dependencies: ["RicassoCore"], swiftSettings: mainActorByDefault),
        // Everything visible.
        .target(name: "RicassoUI", dependencies: ["RicassoCore"], swiftSettings: mainActorByDefault),
        // Made-up macOS services for the tests and the pictures. Not a part of the app.
        .target(name: "RicassoStandIns", dependencies: ["RicassoCore", "RicassoUI"], swiftSettings: mainActorByDefault),
        .executableTarget(name: "RicassoStage", dependencies: ["RicassoCore", "RicassoUI", "RicassoStandIns"], swiftSettings: mainActorByDefault),
        .executableTarget(name: "Ricasso", dependencies: ["RicassoCore", "RicassoSystem", "RicassoUI"], swiftSettings: mainActorByDefault),
        .testTarget(name: "RicassoCoreTests", dependencies: ["RicassoCore", "RicassoStandIns"], swiftSettings: mainActorByDefault),
        .testTarget(name: "RicassoSystemTests", dependencies: ["RicassoCore", "RicassoStandIns", "RicassoSystem"], swiftSettings: mainActorByDefault),
        .testTarget(name: "RicassoTests", dependencies: ["Ricasso", "RicassoCore", "RicassoUI", "RicassoStandIns"], swiftSettings: mainActorByDefault),
        .testTarget(name: "RicassoUITests", dependencies: ["RicassoCore", "RicassoUI", "RicassoStandIns"], swiftSettings: mainActorByDefault),
        // Apart from the others, because the language is one for the whole process.
        .testTarget(name: "RicassoEnglishTests", dependencies: ["RicassoCore", "RicassoUI", "RicassoStandIns"], swiftSettings: mainActorByDefault),
    ]
)
