// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VaultSyncCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "VaultSyncCore", targets: ["VaultSyncCore"]),
        .library(name: "VaultLink", targets: ["VaultLink"]),
        .executable(name: "vault-link", targets: ["vault-link"]),
    ],
    targets: [
        .target(name: "VaultSyncCore"),
        .target(name: "VaultLink"),
        .executableTarget(name: "vault-link", dependencies: ["VaultLink"]),
        .testTarget(name: "VaultSyncCoreTests", dependencies: ["VaultSyncCore"]),
        .testTarget(name: "VaultLinkTests", dependencies: ["VaultLink"]),
    ]
)
