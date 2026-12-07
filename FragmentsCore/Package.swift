// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FragmentsCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FragmentsCore", targets: ["FragmentsCore"])],
    targets: [
        // What every action imports. Zero dependencies, Foundation only: the app ships it as source and compiles it
        // with the user's swiftc, so it must build alone.
        .target(name: "FragmentsAction"),
        .target(name: "FragmentsCore", dependencies: ["FragmentsAction"]),
        // The bundled actions and dictation tools, one file each, exactly as yours in ~/.fragments/actions and
        // ~/.fragments/dictation look.
        .executableTarget(name: "Cowork", dependencies: ["FragmentsAction"], path: "Actions", sources: ["Cowork.swift"]),
        .executableTarget(name: "Rex", dependencies: ["FragmentsAction"], path: "Actions", sources: ["Rex.swift"]),
        .executableTarget(
            name: "WisprFlow", dependencies: ["FragmentsAction"], path: "Dictation", sources: ["WisprFlow.swift"]),
        .testTarget(
            name: "FragmentsCoreTests", dependencies: ["FragmentsCore", "FragmentsAction", "Cowork", "Rex", "WisprFlow"]),
    ]
)
