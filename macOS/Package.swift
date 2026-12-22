// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "Ovo",
    platforms: [
        .macOS(.v12),
    ],
    products: [
        .executable(name: "Ovo", targets: ["Ovo"]),
        .executable(name: "OvoPortService", targets: ["OvoPortService"]),
        .library(name: "OvoCore", targets: ["OvoCore"]),
    ],
    targets: [
        .target(
            name: "OvoLocalDNS"
        ),
        .target(
            name: "OvoCore",
            dependencies: ["OvoLocalDNS"],
            linkerSettings: [
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Ovo",
            dependencies: ["OvoCore", "OvoLocalDNS"],
            exclude: [
                "CertificatesView.swift",
                "CleanMenuWorkspace.swift",
                "HostsView.swift",
                "InspectorView.swift",
                "OverviewView.swift",
                "RootView.swift",
                "RulesView.swift",
                "TrafficWorkspaceView.swift",
                "WindowConfigurator.swift",
            ],
            resources: [
                .process("Resources"),
            ]
        ),
        .executableTarget(
            name: "OvoPortService",
            dependencies: ["OvoLocalDNS"]
        ),
        .testTarget(
            name: "OvoLocalDNSTests",
            dependencies: ["OvoLocalDNS"]
        ),
        .testTarget(
            name: "OvoCoreTests",
            dependencies: ["OvoCore"]
        ),
        .testTarget(
            name: "OvoAppTests",
            dependencies: ["Ovo", "OvoLocalDNS"]
        ),
    ]
)
