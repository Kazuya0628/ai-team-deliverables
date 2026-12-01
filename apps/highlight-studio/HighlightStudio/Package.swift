// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HighlightStudio",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "HighlightStudio",
            path: "Sources"
            // システムフレームワーク（AVFoundation / SwiftUI / Metal / Accelerate / Vision 等）のみの
            // ため外部依存なし。各フレームワークは autolink で解決される。
        )
    ]
)
