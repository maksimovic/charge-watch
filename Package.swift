// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ChargeWatch",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "ChargeWatch",
            path: "Sources/ChargeWatch",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
            ]
        ),
        .testTarget(
            name: "ChargeWatchTests",
            dependencies: ["ChargeWatch"],
            path: "Tests/ChargeWatchTests"
        ),
    ]
)
