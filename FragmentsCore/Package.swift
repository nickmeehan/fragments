// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FragmentsCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "FragmentsCore", targets: ["FragmentsCore"])],
    targets: [
        .target(name: "FragmentsAction"),
        .target(name: "FragmentsCore", dependencies: ["FragmentsAction"]),
        .executableTarget(
            name: "Cowork", dependencies: ["FragmentsAction"], path: "Actions", sources: ["Cowork.swift"]),
        .executableTarget(name: "Rex", dependencies: ["FragmentsAction"], path: "Actions", sources: ["Rex.swift"]),
        .executableTarget(
            name: "T3Code", dependencies: ["FragmentsAction"], path: "Actions", sources: ["T3Code.swift"]),
        .executableTarget(
            name: "WisprFlow", dependencies: ["FragmentsAction"], path: "Dictation", sources: ["WisprFlow.swift"]),
        .testTarget(
            name: "FragmentsCoreTests",
            dependencies: ["FragmentsCore", "FragmentsAction", "Cowork", "Rex", "T3Code", "WisprFlow"]),
    ]
)
