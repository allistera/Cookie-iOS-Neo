// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Cookie-iOS-Neo",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "CookieCore",
            targets: ["CookieCore"]
        )
    ],
    targets: [
        .target(
            name: "CookieCore",
            path: "Sources/CookieCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "CookieCoreTests",
            dependencies: ["CookieCore"],
            path: "Tests/CookieCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
    ]
)
