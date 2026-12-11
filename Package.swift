// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "IherkTerminal",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "IherkTerminal", targets: ["IherkTerminal"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.5")
    ],
    targets: [
        .executableTarget(
            name: "IherkTerminal",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ],
            path: "Sources/IherkTerminal",
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "IherkTerminalTests",
            dependencies: ["IherkTerminal"],
            path: "Tests/IherkTerminalTests"
        )
    ]
)
