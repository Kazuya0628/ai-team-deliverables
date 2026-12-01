import SwiftUI
import AVFoundation
import AVKit

/// AVPlayerLayer を backing layer に持つ NSView（research.md §7 の定番構成）。
final class PlayerLayerView: NSView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // layerClass を AVPlayerLayer に固定しているので安全
        layer as! AVPlayerLayer
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        playerLayer.contentsScale = window?.backingScaleFactor ?? 2
    }
}

/// プレビュー表示。AVPlayer を受け取り AVPlayerLayer に接続する。
struct PreviewPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        return view
    }

    func updateNSView(_ nsView: PlayerLayerView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
        nsView.playerLayer.videoGravity = .resizeAspect
    }
}
