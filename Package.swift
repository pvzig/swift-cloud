// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "swift-cloud",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "Cloud", targets: ["Cloud"]),
        .library(name: "CloudAWS", targets: ["CloudAWS"]),
        .library(name: "CloudCloudflare", targets: ["CloudCloudflare"]),
        .library(name: "CloudCore", targets: ["CloudCore"]),
        .library(name: "CloudDigitalOcean", targets: ["CloudDigitalOcean"]),
        .library(name: "CloudFastly", targets: ["CloudFastly"]),
        .library(name: "CloudGCP", targets: ["CloudGCP"]),
        .library(name: "CloudSDK", targets: ["CloudSDK"]),
        .library(name: "PubSubRuntime", targets: ["PubSubRuntime"]),
        .library(name: "StorageRuntime", targets: ["StorageRuntime"]),
        .library(name: "TasksRuntime", targets: ["TasksRuntime"]),
        .library(name: "SecretsRuntime", targets: ["SecretsRuntime"]),
        .library(name: "RunRuntime", targets: ["RunRuntime"]),
        .executable(name: "gcp", targets: ["GCPCommand"]),
        .library(name: "CloudVercel", targets: ["CloudVercel"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.0.0"),
        .package(url: "https://github.com/apple/swift-crypto", "1.0.0"..<"5.0.0"),
        .package(url: "https://github.com/soto-project/soto-core", from: "7.0.0"),
        .package(url: "https://github.com/swift-cloud/Command", from: "0.14.0"),
        .package(url: "https://github.com/swift-server/async-http-client", from: "1.0.0"),
        .package(url: "https://github.com/swiftlang/swift-subprocess", from: "0.2.1"),
        .package(url: "https://github.com/vapor/console-kit", from: "4.0.0"),
        .package(url: "https://github.com/pvzig/google-cloud-swift", from: "0.1.0"),
        .package(url: "https://github.com/googleapis/swift-google-cloud-storage", from: "0.4.0"),
        .package(url: "https://github.com/googleapis/swift-google-cloud-tasks-v2", from: "0.4.0"),
        .package(url: "https://github.com/googleapis/swift-google-cloud-secretmanager-v1", from: "0.4.0"),
        .package(url: "https://github.com/googleapis/swift-google-cloud-run-v2", from: "0.4.0"),
        .package(url: "https://github.com/googleapis/swift-google-gax", from: "0.4.0"),
        .package(url: "https://github.com/googleapis/swift-google-wkt", from: "0.4.0"),
        .package(url: "https://github.com/googleapis/swift-google-longrunning", from: "0.4.0"),
    ],
    targets: [
        .target(
            name: "Cloud",
            dependencies: [
                "CloudAWS",
                "CloudCloudflare",
                "CloudCore",
                "CloudDigitalOcean",
                "CloudFastly",
                "CloudGCP",
                "CloudVercel",
            ]
        ),
        .target(
            name: "CloudAWS",
            dependencies: ["CloudCore"]
        ),
        .target(
            name: "CloudCloudflare",
            dependencies: ["CloudCore"]
        ),
        .target(
            name: "CloudCore",
            dependencies: [
                .product(name: "SotoCore", package: "soto-core"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "Command", package: "Command"),
                .product(name: "ConsoleKitTerminal", package: "console-kit"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "Subprocess", package: "swift-subprocess"),
            ]
        ),
        .target(
            name: "CloudDigitalOcean",
            dependencies: ["CloudCore"]
        ),
        .target(
            name: "CloudFastly",
            dependencies: ["CloudCore"]
        ),
        .target(
            name: "CloudGCP",
            dependencies: [
                "CloudCore",
                .product(name: "GoogleCloudStorage", package: "swift-google-cloud-storage"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
            ]
        ),
        .target(
            name: "CloudSDK",
            exclude: ["_Resources"],
            plugins: ["ResourceAccessors"]
        ),
        .plugin(name: "ResourceAccessors", capability: .buildTool()),
        .target(
            name: "PubSubRuntime",
            dependencies: ["CloudSDK", .product(name: "PubSub", package: "google-cloud-swift")]
        ),
        .target(
            name: "StorageRuntime",
            dependencies: ["CloudSDK", .product(name: "GoogleCloudStorage", package: "swift-google-cloud-storage")]
        ),
        .target(
            name: "TasksRuntime",
            dependencies: [
                "CloudSDK",
                .product(name: "GoogleCloudTasksV2", package: "swift-google-cloud-tasks-v2"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
                .product(name: "GoogleWKT", package: "swift-google-wkt"),
            ]
        ),
        .target(
            name: "SecretsRuntime",
            dependencies: [
                "CloudSDK",
                .product(name: "GoogleCloudSecretManagerV1", package: "swift-google-cloud-secretmanager-v1"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
            ]
        ),
        .target(
            name: "RunRuntime",
            dependencies: [
                "CloudSDK",
                .product(name: "GoogleCloudRunV2", package: "swift-google-cloud-run-v2"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
                .product(name: "GoogleLongRunning", package: "swift-google-longrunning"),
            ]
        ),
        .executableTarget(name: "GCPCommand", dependencies: ["GCPOperations"]),
        .target(
            name: "GCPOperations",
            dependencies: [
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "GoogleCloudRunV2", package: "swift-google-cloud-run-v2"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
            ]
        ),
        .target(
            name: "CloudVercel",
            dependencies: ["CloudCore"]
        ),
        .testTarget(
            name: "CloudAWSTests",
            dependencies: [
                "CloudAWS",
                "CloudCore",
                .product(name: "SotoCore", package: "soto-core"),
            ]
        ),
        .testTarget(
            name: "CloudCloudflareTests",
            dependencies: ["CloudCloudflare", "CloudCore"]
        ),
        .testTarget(
            name: "CloudCoreTests",
            dependencies: ["CloudCore", "CloudDigitalOcean", "CloudFastly"]
        ),
        .testTarget(
            name: "CloudGCPTests",
            dependencies: [
                "CloudCore", "CloudCloudflare", "CloudGCP",
                .product(name: "GoogleCloudStorage", package: "swift-google-cloud-storage"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
            ]
        ),
        .testTarget(name: "CloudSDKTests", dependencies: ["CloudSDK"]),
        .testTarget(
            name: "GCPOperationsTests",
            dependencies: [
                "GCPOperations",
                .product(name: "GoogleCloudRunV2", package: "swift-google-cloud-run-v2"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
            ]
        ),
        .testTarget(
            name: "RuntimeTests",
            dependencies: [
                "CloudSDK", "PubSubRuntime", "StorageRuntime", "TasksRuntime", "SecretsRuntime", "RunRuntime",
                .product(name: "PubSub", package: "google-cloud-swift"),
                .product(name: "GoogleCloudStorage", package: "swift-google-cloud-storage"),
                .product(name: "GoogleCloudTasksV2", package: "swift-google-cloud-tasks-v2"),
                .product(name: "GoogleCloudSecretManagerV1", package: "swift-google-cloud-secretmanager-v1"),
                .product(name: "GoogleCloudRunV2", package: "swift-google-cloud-run-v2"),
                .product(name: "GoogleGax", package: "swift-google-gax"),
                .product(name: "GoogleWKT", package: "swift-google-wkt"),
                .product(name: "GoogleLongRunning", package: "swift-google-longrunning"),
            ]
        ),
    ]
)
