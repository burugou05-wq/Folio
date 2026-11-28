// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Folio",
    defaultLocalization: "ja",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "Folio", targets: ["Folio"]),
        .library(name: "FolioCore", targets: ["FolioCore"])
    ],
    targets: [
        .target(
            name: "FolioCore",
            path: "Sources/FolioCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "Folio",
            dependencies: ["FolioCore"],
            path: "Sources/Folio",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .executableTarget(
            name: "FolioVerify",
            dependencies: ["FolioCore"],
            path: "Sources/FolioVerify",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
