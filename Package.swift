// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tagpane",
    platforms: [.macOS(.v14)],
    dependencies: [
        // D3: versão exata; o checksum do binário (dd26ba28…4912) vem do Package.swift da tag.
        .package(url: "https://github.com/stasel/WebRTC.git", exact: "158.0.0"),
        // S06 (aprovado no S02): versões exatas. As transitivas (swift-certificates etc.) não são
        // fixadas aqui; ficam no Package.resolved versionado e no tag spike-encerrado (`git show spike-encerrado:reports/s06-dependencias.md`).
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.105.3"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", exact: "2.37.8"),
        .package(url: "https://github.com/apple/swift-atomics.git", exact: "1.3.1"),
        .package(url: "https://github.com/apple/swift-collections.git", exact: "1.7.7"),
        .package(url: "https://github.com/apple/swift-system.git", exact: "1.9.0"),
    ],
    targets: [
        .target(name: "MonitorCore"),
        // D8: único target que toca os tipos ObjC do WebRTC (não Sendable). Fica em Swift 5
        // só aqui; o resto do pacote segue em Swift 6.
        .target(
            name: "MonitorMedia",
            dependencies: ["MonitorCore", .product(name: "WebRTC", package: "WebRTC")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // S06: servidor HTTPS/WSS (SwiftNIO). Sem UI; Swift 6 estrito.
        .target(
            name: "MonitorNet",
            dependencies: [
                "MonitorCore",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
            ]
        ),
        // Executável separado para exercitar o servidor sem a UI (o app não depende dele).
        .executableTarget(name: "monitor-serve", dependencies: ["MonitorCore", "MonitorNet"]),
        // Host orchestration (HostController/HostSettings) behind thin protocols for the server and media engine.
        .target(name: "MonitorHost", dependencies: ["MonitorCore", "MonitorMedia", "MonitorNet"]),
        .executableTarget(name: "Tagpane", dependencies: ["MonitorCore", "MonitorMedia", "MonitorHost"]),
        // With only the Command Line Tools, SwiftPM cannot find the Swift Testing macro plugin;
        // Scripts/verify.sh passes -Xswiftc -plugin-path in that case (keeps the manifest free of unsafe flags).
        .testTarget(
            name: "MonitorCoreTests",
            dependencies: ["MonitorCore"]
        ),
        // S08b: conversão do pipeline, MediaEngine com peer falso e a offer real da libwebrtc.
        .testTarget(
            name: "MonitorMediaTests",
            dependencies: ["MonitorMedia", "MonitorCore", .product(name: "WebRTC", package: "WebRTC")]
        ),
        .testTarget(
            name: "MonitorHostTests",
            dependencies: ["MonitorHost", "MonitorCore", "MonitorMedia", "MonitorNet"]
        ),
        .testTarget(
            name: "MonitorNetTests",
            dependencies: [
                "MonitorNet", "MonitorCore",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOWebSocket", package: "swift-nio"),
            ]
        ),
    ]
)
