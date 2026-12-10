// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HabitGate",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "HabitGate",
            path: "Sources/HabitGate",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
