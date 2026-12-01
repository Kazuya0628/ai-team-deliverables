import AVFoundation
import CoreMedia
import Foundation

/// 動画ファイルの取り込みサービス（design.md §6・§7.1）。
/// メタデータはすべて async load API（`load(.duration)` 等）で取得する。
/// 同期プロパティ（`asset.duration` 等の直アクセス）は macOS 13+ で非推奨のため一切使わない。
final class ImportService: Sendable {

    /// URL からメタデータを取得し MediaItem を作る。動画トラックが無い場合はエラーを投げる。
    func probeVideo(at url: URL) async throws -> MediaItem {
        let asset = AVURLAsset(url: url)

        // 長さ（invalid / NaN に備え isFinite チェック）
        let durationTime: CMTime = try await asset.load(.duration)
        let durationSeconds: Double = CMTimeGetSeconds(durationTime)
        guard durationSeconds.isFinite, durationSeconds >= 0 else {
            throw ImportError.unreadableFile(url.lastPathComponent)
        }

        // 映像トラック（loadTracks が throw するケースに備え do/catch で安全側に倒す: research.md §2）
        let videoTracks: [AVAssetTrack]
        do {
            videoTracks = try await asset.loadTracks(withMediaType: .video)
        } catch {
            throw ImportError.videoTrackLoadFailed(url.lastPathComponent, error.localizedDescription)
        }
        guard let videoTrack: AVAssetTrack = videoTracks.first else {
            throw ImportError.noVideoTrack(url.lastPathComponent)
        }

        // 表示サイズ（preferredTransform 適用後の絶対値＝縦動画対応）
        let naturalSize: CGSize = try await videoTrack.load(.naturalSize)
        let preferredTransform: CGAffineTransform = try await videoTrack.load(.preferredTransform)
        let transformedSize: CGSize = naturalSize.applying(preferredTransform)
        let displayWidth: Int = Int(abs(transformedSize.width).rounded())
        let displayHeight: Int = Int(abs(transformedSize.height).rounded())

        // フレームレート（Float。0 以下・非有限はフォールバック 30: research.md §2）
        let nominalFrameRate: Float = try await videoTrack.load(.nominalFrameRate)
        let frameRate: Double
        if nominalFrameRate.isFinite && nominalFrameRate > 0 {
            frameRate = Double(nominalFrameRate)
        } else {
            frameRate = 30.0
        }

        // 音声トラックの有無（取得失敗時は「なし」扱いで安全側）
        let audioTracks: [AVAssetTrack] = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let hasAudio: Bool = !audioTracks.isEmpty

        return MediaItem(
            id: UUID(),
            sourceURL: url,
            proxyURL: nil,
            fileName: url.lastPathComponent,
            duration: durationSeconds,
            displayWidth: displayWidth,
            displayHeight: displayHeight,
            frameRate: frameRate,
            hasAudio: hasAudio,
            analysisState: .pending,
            addedAt: Date()
        )
    }
}

/// ImportService 内部エラー（UI にそのまま出せる日本語メッセージ）。
private enum ImportError: LocalizedError {
    case unreadableFile(String)
    case videoTrackLoadFailed(String, String)
    case noVideoTrack(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile(let fileName):
            return "動画の長さを取得できませんでした: \(fileName)"
        case .videoTrackLoadFailed(let fileName, let detail):
            return "動画トラック情報を取得できませんでした: \(fileName)（\(detail)）"
        case .noVideoTrack(let fileName):
            return "動画トラックが含まれていないため取り込めません: \(fileName)"
        }
    }
}
