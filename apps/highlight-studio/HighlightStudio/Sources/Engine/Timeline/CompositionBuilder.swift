//
//  CompositionBuilder.swift
//  HighlightStudio — Engine/Timeline
//
//  TimelineDocument → AVComposition + AVVideoComposition + AVAudioMix。
//  design.md §6/§7.5/§7.6 + research.md §7 に忠実に実装。
//
//  【API 方針】契約が同期 throws のため旧同期 API を使用
//  （asset.tracks(withMediaType:)、asset.duration 等。deprecated 警告は許容。
//   design.md 契約変更は今回スコープ外）。
//
//  - instructions は全再生時間を隙間なくカバーする（research.md §7 の注意。
//    ギャップがあると黒フレーム／未定義動作になるため、cursor 方式で厳密に連続させる）
//  - timeRange は CMTime(seconds:preferredTimescale: 600) で統一し誤差を出さない
//  - 遷移区間のレイヤー順は [前側クリップのトラック, 後側クリップのトラック]
//    （HighlightCompositor は frames[0] を前側として扱う）
//

import AVFoundation
import CoreMedia
import Foundation

// MARK: - 結果型（design.md §6 契約どおり）

struct CompositionResult: Sendable {
    let composition: AVComposition          // 映像+音声トラック
    let videoComposition: AVVideoComposition // カスタムコンポジタ指定（トランジション/テロップ）
    let audioMix: AVAudioMix?               // 音楽ミックス
}

// MARK: - Builder

final class CompositionBuilder: Sendable {

    // MARK: エラー（日本語メッセージ・ファイル名を含める）

    enum CompositionError: LocalizedError {
        case mediaNotFound(UUID)
        case invalidTimeValue(String)
        case noVideoTrack(String)
        case trackAllocationFailed(String)

        var errorDescription: String? {
            switch self {
            case .mediaNotFound(let id):
                return "クリップの参照先媒体が見つかりません（mediaID: \(id.uuidString)）"
            case .invalidTimeValue(let fileName):
                return "クリップの時間値が不正のため編集できません: \(fileName)"
            case .noVideoTrack(let fileName):
                return "映像トラックが読み取れないため編集できません: \(fileName)"
            case .trackAllocationFailed(let detail):
                return "コンポジションのトラックを生成できませんでした（\(detail)）"
            }
        }
    }

    /// 誤差が出ないよう CMTime の timescale は 600 で統一
    private static let timescale: Int32 = 600

    // MARK: 公開 API（design.md §6 契約どおり・シグネチャ変更禁止）

    /// useProxies=true ならプレビュー用（プロキシ媒体）、false なら書き出し用（元媒体）。
    func makeComposition(document: TimelineDocument, media: [MediaItem],
                         useProxies: Bool) throws -> CompositionResult {
        let composition = AVMutableComposition()

        var mediaByID: [UUID: MediaItem] = [:]
        for item in media {
            mediaByID[item.id] = item
        }

        // --- 映像トラック（最大 2 本・クリップ index の偶奇で振り分け）と元動画音声 ---
        var videoTracks: [AVMutableCompositionTrack] = []
        var audioTracks: [AVMutableCompositionTrack] = []

        if !document.clips.isEmpty {
            guard let videoTrackA = composition.addMutableTrack(withMediaType: .video,
                                                                preferredTrackID: kCMPersistentTrackID_Invalid),
                  let videoTrackB = composition.addMutableTrack(withMediaType: .video,
                                                                preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw CompositionError.trackAllocationFailed("映像")
            }
            videoTracks = [videoTrackA, videoTrackB]

            // 元動画音声用トラック（クリップの偶奇に合わせる・最大 2 本）
            if let audioTrackA = composition.addMutableTrack(withMediaType: .audio,
                                                             preferredTrackID: kCMPersistentTrackID_Invalid),
               let audioTrackB = composition.addMutableTrack(withMediaType: .audio,
                                                             preferredTrackID: kCMPersistentTrackID_Invalid) {
                audioTracks = [audioTrackA, audioTrackB]
            }

            for (index, clip) in document.clips.enumerated() {
                guard let item: MediaItem = mediaByID[clip.mediaID] else {
                    throw CompositionError.mediaNotFound(clip.mediaID)
                }

                // isFinite ガード（CMTime は invalid/NaN に備える）
                let inSeconds: Double = clip.sourceIn
                let durationSeconds: Double = clip.duration
                let timelineSeconds: Double = clip.timelineStart
                guard inSeconds.isFinite, durationSeconds.isFinite, timelineSeconds.isFinite,
                      inSeconds >= 0.0, durationSeconds > 0.0, timelineSeconds >= 0.0 else {
                    throw CompositionError.invalidTimeValue(item.fileName)
                }

                let assetURL: URL = useProxies ? item.analysisURL : item.sourceURL
                let asset = AVURLAsset(url: assetURL)

                let sourceRange = CMTimeRange(start: CMTime(seconds: inSeconds,
                                                            preferredTimescale: Self.timescale),
                                              duration: CMTime(seconds: durationSeconds,
                                                               preferredTimescale: Self.timescale))
                let timelinePosition = CMTime(seconds: timelineSeconds,
                                              preferredTimescale: Self.timescale)

                // ソース映像トラック（旧同期 API・契約が同期のため許容）
                let sourceVideoTracks = asset.tracks(withMediaType: .video)
                guard let sourceVideoTrack: AVAssetTrack = sourceVideoTracks.first else {
                    throw CompositionError.noVideoTrack(item.fileName)
                }
                let compositionVideoTrack = videoTracks[index % videoTracks.count]
                try compositionVideoTrack.insertTimeRange(sourceRange,
                                                          of: sourceVideoTrack,
                                                          at: timelinePosition)

                // 元動画音声（映像と同じ範囲・位置。音声トラックが無いクリップはスキップ）
                if !audioTracks.isEmpty {
                    let compositionAudioTrack = audioTracks[index % audioTracks.count]
                    let sourceAudioTracks = asset.tracks(withMediaType: .audio)
                    if let sourceAudioTrack: AVAssetTrack = sourceAudioTracks.first {
                        try? compositionAudioTrack.insertTimeRange(sourceRange,
                                                                   of: sourceAudioTrack,
                                                                   at: timelinePosition)
                    }
                }
            }
        }

        // --- 音楽（別音声トラック 1 本・[0, min(曲長, totalDuration)] を t=0 から）と audioMix ---
        var audioMix: AVAudioMix? = nil
        if let musicURL: URL = document.musicURL, document.totalDuration > 0.0 {
            let musicAsset = AVURLAsset(url: musicURL)
            let musicAudioTracks = musicAsset.tracks(withMediaType: .audio) // 旧同期 API・許容
            if let musicTrack: AVAssetTrack = musicAudioTracks.first,
               let musicCompositionTrack = composition.addMutableTrack(withMediaType: .audio,
                                                                       preferredTrackID: kCMPersistentTrackID_Invalid) {
                let totalSeconds: Double = document.totalDuration
                let musicSeconds: Double = CMTimeGetSeconds(musicAsset.duration) // 旧同期 API・許容
                if musicSeconds.isFinite, musicSeconds > 0.0, totalSeconds.isFinite, totalSeconds > 0.0 {
                    let placeSeconds: Double = min(musicSeconds, totalSeconds)
                    let musicRange = CMTimeRange(start: CMTime(seconds: 0.0,
                                                               preferredTimescale: Self.timescale),
                                                 duration: CMTime(seconds: placeSeconds,
                                                                  preferredTimescale: Self.timescale))
                    do {
                        try musicCompositionTrack.insertTimeRange(musicRange,
                                                                  of: musicTrack,
                                                                  at: CMTime(seconds: 0.0,
                                                                             preferredTimescale: Self.timescale))
                    } catch {
                        // 曲の挿入に失敗しても音楽なしで続行（throw しない）
                    }
                    // 音楽トラックのみ音量 0.5（元動画より低く。元動画音声は 1.0 のまま＝無設定）
                    let parameters = AVMutableAudioMixInputParameters(track: musicCompositionTrack)
                    parameters.setVolume(0.5, atTime: .zero)
                    let mix = AVMutableAudioMix()
                    mix.inputParameters = [parameters]
                    audioMix = mix
                }
            }
        }

        // --- videoComposition（カスタムコンポジタ指定） ---
        let instructions: [HighlightInstruction] = makeInstructions(clips: document.clips,
                                                                    videoTracks: videoTracks)

        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = HighlightCompositor.self
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.renderSize = renderSize(for: document.clips,
                                                 media: media,
                                                 resolution: document.resolution)
        videoComposition.instructions = instructions

        return CompositionResult(composition: composition,
                                 videoComposition: videoComposition,
                                 audioMix: audioMix)
    }

    // MARK: instructions 構築

    /// クリップ列から solo 区間と遷移区間（両トラック）の instruction を列挙する。
    /// cursor 方式で前の終端 = 次の始端を厳密に保ち、全再生時間を隙間なくカバーする。
    private func makeInstructions(clips: [TimelineClip],
                                  videoTracks: [AVMutableCompositionTrack]) -> [HighlightInstruction] {
        var result: [HighlightInstruction] = []
        guard !clips.isEmpty, !videoTracks.isEmpty else { return result }

        func cmTime(_ seconds: Double) -> CMTime {
            let safe: Double = seconds.isFinite ? max(0.0, seconds) : 0.0
            return CMTime(seconds: safe, preferredTimescale: Self.timescale)
        }

        var cursor: Double = 0.0

        // 先頭クリップが t=0 より後ろに始まる場合もカバーする（solo・トラック0・絵は黒になる）
        let firstStart: Double = clips[0].timelineStart
        if firstStart.isFinite, firstStart > 0.0001 {
            let filler = HighlightInstruction()
            filler.timeRange = CMTimeRange(start: cmTime(0.0), duration: cmTime(firstStart))
            filler.isTransition = false
            filler.titleText = nil
            filler.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[0])]
            result.append(filler)
            cursor = firstStart
        }

        for index in clips.indices {
            let clip = clips[index]
            let trackIndex = index % videoTracks.count
            let clipEnd: Double = clip.timelineStart + clip.duration
            guard clip.duration.isFinite, clip.duration > 0.0,
                  clipEnd.isFinite, clipEnd > cursor else { continue }

            let segmentStart: Double = max(clip.timelineStart, cursor)

            let nextClip: TimelineClip? = (index + 1 < clips.count) ? clips[index + 1] : nil
            let overlapsNext: Bool
            if let next: TimelineClip = nextClip {
                overlapsNext = (next.transitionIn == .crossDissolve)
                    && next.timelineStart.isFinite
                    && next.timelineStart < clipEnd
            } else {
                overlapsNext = false
            }

            if overlapsNext, let next: TimelineClip = nextClip {
                // solo 区間: segmentStart → 次クリップの timelineStart（クリップ index 単独）
                let soloEnd: Double = max(next.timelineStart, segmentStart)
                if soloEnd > segmentStart {
                    let solo = HighlightInstruction()
                    solo.timeRange = CMTimeRange(start: cmTime(segmentStart),
                                                 duration: cmTime(soloEnd - segmentStart))
                    solo.isTransition = false
                    solo.titleText = clip.titleText
                    solo.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[trackIndex])]
                    result.append(solo)
                    cursor = soloEnd
                }
                // 遷移区間: 次クリップの timelineStart → クリップ index の終端（両トラック）
                let transitionEnd: Double = clipEnd
                if transitionEnd > cursor {
                    let transition = HighlightInstruction()
                    transition.timeRange = CMTimeRange(start: cmTime(cursor),
                                                       duration: cmTime(transitionEnd - cursor))
                    transition.isTransition = true
                    transition.titleText = nil
                    let nextTrackIndex = (index + 1) % videoTracks.count
                    transition.layerInstructions = [
                        AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[trackIndex]),
                        AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[nextTrackIndex])
                    ]
                    result.append(transition)
                    cursor = transitionEnd
                }
            } else {
                // solo 区間: segmentStart → クリップ終端
                if clipEnd > cursor {
                    let solo = HighlightInstruction()
                    solo.timeRange = CMTimeRange(start: cmTime(cursor),
                                                 duration: cmTime(clipEnd - cursor))
                    solo.isTransition = false
                    solo.titleText = clip.titleText
                    solo.layerInstructions = [AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[trackIndex])]
                    result.append(solo)
                    cursor = clipEnd
                }
            }
        }

        return result
    }

    // MARK: renderSize 計算

    /// 基準は clips[0] の媒体表示サイズ（displayWidth/Height）。縦長判定は width < height。
    /// fullHD → 短辺 1080（横長 1920x1080 / 縦長 1080x1920）。
    /// original → 短辺 min(短辺, 2160) に縮小（拡大はしない）、比率維持。
    /// 幅高さは偶数に丸め（H.264 要件・切り捨て）。clips が空なら 1920x1080。
    private func renderSize(for clips: [TimelineClip], media: [MediaItem],
                            resolution: ExportResolution) -> CGSize {
        let fallback: CGSize = CGSize(width: 1920, height: 1080)
        guard let firstClip: TimelineClip = clips.first else { return fallback }

        var reference: MediaItem? = nil
        for item in media where item.id == firstClip.mediaID {
            reference = item
            break
        }
        guard let item: MediaItem = reference else { return fallback }

        let width: CGFloat = CGFloat(max(1, item.displayWidth))
        let height: CGFloat = CGFloat(max(1, item.displayHeight))
        guard width.isFinite, height.isFinite else { return fallback }

        let isPortrait: Bool = width < height
        let shortSide: CGFloat = min(width, height)
        let longSide: CGFloat = max(width, height)

        let targetShort: CGFloat
        switch resolution {
        case .fullHD:
            targetShort = 1080
        case .original:
            targetShort = min(shortSide, 2160) // 拡大はしない
        }

        let scale: CGFloat = targetShort / shortSide
        let newShort: CGFloat = targetShort
        let newLong: CGFloat = longSide * scale

        let outWidth: CGFloat = isPortrait ? newShort : newLong
        let outHeight: CGFloat = isPortrait ? newLong : newShort

        return CGSize(width: evenFloor(outWidth), height: evenFloor(outHeight))
    }

    /// 偶数化（切り捨て。最低 2）
    private func evenFloor(_ value: CGFloat) -> CGFloat {
        let floored: CGFloat = value.rounded(.down)
        let even: CGFloat = floored - floored.truncatingRemainder(dividingBy: 2.0)
        return max(2.0, even)
    }
}
