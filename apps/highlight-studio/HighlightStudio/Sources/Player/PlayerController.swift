import Foundation
import AVFoundation
import Combine

/// AVPlayer ラッパ（design.md §7.9）。再生ヘッド・尺・再生状態を @Published で公開する。
@MainActor
final class PlayerController: ObservableObject {

    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying: Bool = false

    let player = AVPlayer()
    private var timeObserverToken: Any?

    init() {
        player.actionAtItemEnd = .pause
        let interval = CMTime(value: 1, timescale: 10)
        timeObserverToken = player.addPeriodicTimeObserver(
            forInterval: interval,
            queue: .main
        ) { [weak self] time in
            guard let self = self else { return }
            let seconds = CMTimeGetSeconds(time)
            guard seconds.isFinite, seconds >= 0 else { return }
            self.currentTime = seconds
            self.isPlaying = self.player.rate > 0
        }
    }

    deinit {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
    }

    // MARK: - 読み込み

    /// Composition から作った AVPlayerItem を読み込む。
    func load(item: AVPlayerItem, videoComposition: AVVideoComposition?, audioMix: AVAudioMix?) {
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        player.replaceCurrentItem(with: item)
        currentTime = 0
        isPlaying = false
        duration = 0
        let asset = item.asset
        Task { [weak self] in
            if let durationTime = try? await asset.load(.duration) {
                let seconds = CMTimeGetSeconds(durationTime)
                if seconds.isFinite, seconds > 0 {
                    self?.duration = seconds
                }
            }
        }
    }

    // MARK: - 操作

    func togglePlay() {
        if player.rate > 0 {
            player.pause()
            isPlaying = false
        } else {
            guard player.currentItem != nil else { return }
            player.play()
            isPlaying = true
        }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, seconds)
        let time = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    func stop() {
        player.pause()
        isPlaying = false
        seek(to: 0)
    }
}
