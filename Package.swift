// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ThermalGuard",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SMC", linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "CPUSpeed", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation"),
                                                   .linkedLibrary("IOReport")]),
        .target(name: "PortChips", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .target(name: "ThermalGuardCore", dependencies: ["SMC", "CPUSpeed", "PortChips"]),
        .executableTarget(name: "ThermalGuard", dependencies: ["ThermalGuardCore"]),
        .executableTarget(name: "tg-helper", dependencies: ["ThermalGuardCore"]),
        .executableTarget(name: "tg-probe", dependencies: ["SMC"]),
        .testTarget(name: "ThermalGuardCoreTests", dependencies: ["ThermalGuardCore"]),
    ]
)
