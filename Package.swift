// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sonora",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "SonoraCore", targets: ["SonoraCore"]),
        .library(name: "SonoraData", targets: ["SonoraData"]),
        .library(name: "SonoraAudio", targets: ["SonoraAudio"]),
        .library(name: "SonoraLibrary", targets: ["SonoraLibrary"]),
        .library(name: "SonoraLyrics", targets: ["SonoraLyrics"]),
        .library(name: "SonoraPlugins", targets: ["SonoraPlugins"]),
        .executable(name: "SonoraApp", targets: ["SonoraApp"])
    ],
    targets: [
        .systemLibrary(
            name: "CFFmpeg",
            pkgConfig: "libavformat"
        ),
        .target(
            name: "SonoraAudioBridge",
            dependencies: ["CFFmpeg"],
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-std=c11"])
            ],
            linkerSettings: [
                .linkedLibrary("avformat"),
                .linkedLibrary("avcodec"),
                .linkedLibrary("swresample"),
                .linkedLibrary("avutil")
            ]
        ),
        .target(
            name: "SonoraCore"
        ),
        .target(
            name: "SonoraData",
            dependencies: ["SonoraCore"],
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "SonoraAudio",
            dependencies: ["SonoraCore", "SonoraAudioBridge"]
        ),
        .target(
            name: "SonoraLibrary",
            dependencies: ["SonoraCore", "SonoraAudioBridge", "SonoraData"]
        ),
        .target(
            name: "SonoraLyrics",
            dependencies: ["SonoraCore"]
        ),
        .target(
            name: "SonoraPlugins",
            dependencies: ["SonoraCore", "SonoraData", "SonoraLyrics"],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .executableTarget(
            name: "SonoraApp",
            dependencies: [
                "SonoraCore",
                "SonoraData",
                "SonoraAudio",
                "SonoraLibrary",
                "SonoraLyrics",
                "SonoraPlugins"
            ]
        ),
        .testTarget(
            name: "SonoraCoreTests",
            dependencies: ["SonoraCore"]
        ),
        .testTarget(
            name: "SonoraDataTests",
            dependencies: ["SonoraCore", "SonoraData"]
        ),
        .testTarget(
            name: "SonoraAudioTests",
            dependencies: ["SonoraCore", "SonoraAudio", "SonoraAudioBridge"]
        ),
        .testTarget(
            name: "SonoraLibraryTests",
            dependencies: ["SonoraCore", "SonoraData", "SonoraLibrary"]
        ),
        .testTarget(
            name: "SonoraLyricsTests",
            dependencies: ["SonoraCore", "SonoraLyrics"]
        ),
        .testTarget(
            name: "SonoraPluginsTests",
            dependencies: ["SonoraCore", "SonoraData", "SonoraLyrics", "SonoraPlugins"]
        ),
        .testTarget(
            name: "SonoraEndToEndTests",
            dependencies: [
                "SonoraApp",
                "SonoraCore",
                "SonoraData",
                "SonoraAudio",
                "SonoraAudioBridge",
                "SonoraLibrary",
                "SonoraLyrics",
                "SonoraPlugins"
            ]
        )
    ]
)
