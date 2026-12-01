// AnalysisEngine.swift
// シーン分割（フレーム間差分）＋区間スコアリング（動き・顔・音声・鮮明さ）
// design.md §6 / §7.3、research.md §4 / §5 に忠実な実装。
// 契約: MediaItem / HighlightCandidate は Models.swift（design.md §5）。

import Foundation
import AVFoundation
import Accelerate
import Vision
import CoreVideo

// MARK: - 解析オプション（design.md §6 契約どおり）

struct ScoreWeights: Codable, Hashable, Sendable {
    var motion: Double     // 既定 0.35
    var face: Double       // 既定 0.25
    var audio: Double      // 既定 0.20
    var sharpness: Double  // 既定 0.20
}

struct AnalysisOptions: Codable, Hashable, Sendable {
    var sampleFPS: Double     // フレームサンプリングレート（既定 8）
    var faceFPS: Double       // 顔検出レート（既定 3）
    var minSegment: Double    // 最小シーン長秒（既定 2.0）
    var maxSegment: Double    // 最大シーン長秒（既定 12.0）
    var weights: ScoreWeights
    static let `default` = AnalysisOptions(sampleFPS: 8, faceFPS: 3, minSegment: 2, maxSegment: 12,
                                           weights: ScoreWeights(motion: 0.35, face: 0.25, audio: 0.2, sharpness: 0.2))
}

// MARK: - 解析エンジン

final class AnalysisEngine: Sendable {

    /// エラー種別（このファイル内でのみ使用）
    private enum AnalysisError: Error, LocalizedError {
        case noVideoTrack
        case readFailed(String)
        case noFrames

        var errorDescription: String? {
            switch self {
            case .noVideoTrack:
                return "映像トラックが見つかりませんでした。"
            case .readFailed(let reason):
                return "映像の読み込みに失敗しました: \(reason)"
            case .noFrames:
                return "解析用のフレームを1つも取得できませんでした。"
            }
        }
    }

    /// シーン分割→区間スコアリング→候補（score 降順）を返す。
    /// analysisState の更新は呼び出し側（AppState）の責務。
    func analyze(media: MediaItem, options: AnalysisOptions,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> [HighlightCandidate] {

        // ---- 準備: 解析対象アセットの向き・長さを取得（async load のみ） ----
        let asset = AVURLAsset(url: media.analysisURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw AnalysisError.noVideoTrack
        }
        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let applied = naturalSize.applying(preferredTransform)
        let displayWidth = abs(applied.width)
        let displayHeight = abs(applied.height)

        // 横長なら 64x36、縦長なら 36x64 の輝度グリッド
        let gridWidth: Int = displayWidth >= displayHeight ? 64 : 36
        let gridHeight: Int = displayWidth >= displayHeight ? 36 : 64
        let gridSize: Int = gridWidth * gridHeight

        let loadedDuration = try await asset.load(.duration)
        var totalDuration: Double = CMTimeGetSeconds(loadedDuration)
        if !totalDuration.isFinite || totalDuration <= 0 {
            totalDuration = media.duration
        }

        progress(0.05)

        // ---- フレーム読み（AVAssetReader・32BGRA・sampleFPS で間引き） ----
        let reader = try AVAssetReader(asset: asset)
        let trackOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        reader.add(trackOutput)
        reader.startReading()

        var frameTimes: [Double] = []       // 採用フレームの PTS（秒）
        var diffSignal: [Double] = []       // d[t] = Σ|g[t][i] - g[t-1][i]|（初回は 0）
        var sharpnessSignal: [Double] = []  // ラプラシアン近似分散
        var faceFlags: [Bool] = []          // 顔ありフラグ（faceFPS 間隔のフレームのみ true 記録）
        var faceAreas: [Double] = []        // 最大顔面積比（同上、それ以外 0）
        var faceSampled: [Bool] = []        // 顔検出を実行したフレームか
        var prevGrid: [Float]? = nil
        var lastAdoptedTime: Double? = nil
        var frameIndex: Int = 0

        let sampleInterval: Double = options.sampleFPS > 0 ? 1.0 / options.sampleFPS : 0.125
        // faceFPS が 0 の場合は割り算が inf になるため、Int 変換前に防御する
        let faceStride: Int = options.faceFPS > 0 ? max(1, Int(options.sampleFPS / options.faceFPS)) : 1

        while reader.status == .reading {
            guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else { break }
            let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            guard CMSampleBufferIsValid(sampleBuffer), seconds.isFinite else { continue }

            // sampleFPS 間隔でのみ採用（サンプリング）
            if let last = lastAdoptedTime, seconds - last < sampleInterval {
                continue
            }
            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { continue }
            guard let grid = brightnessGrid(from: pixelBuffer, gridWidth: gridWidth, gridHeight: gridHeight) else {
                continue
            }

            frameTimes.append(seconds)
            lastAdoptedTime = seconds

            // フレーム間差分 d[t]
            if let prev = prevGrid {
                let difference = vDSP.subtract(grid, prev)
                let absolute = vDSP.abs(difference)
                diffSignal.append(Double(vDSP.sum(absolute)))
            } else {
                diffSignal.append(0)
            }
            prevGrid = grid

            // 鮮明さ（ラプラシアン近似 + 分散）
            sharpnessSignal.append(sharpnessValue(ofGrid: grid, width: gridWidth, height: gridHeight))

            // 顔検出（faceFPS 相当の間隔のみ）
            if frameIndex % faceStride == 0 {
                let detection = detectFace(in: pixelBuffer)
                faceFlags.append(detection.hasFace)
                faceAreas.append(detection.maxArea)
                faceSampled.append(true)
            } else {
                faceFlags.append(false)
                faceAreas.append(0)
                faceSampled.append(false)
            }
            frameIndex += 1

            // 進捗: 0.05 → 0.60
            if totalDuration > 0 {
                let fraction = min(1.0, max(0.0, seconds / totalDuration))
                progress(0.05 + 0.55 * fraction)
            }
        }

        if reader.status != .completed {
            let reason = reader.error?.localizedDescription ?? "不明な理由"
            throw AnalysisError.readFailed(reason)
        }
        guard !frameTimes.isEmpty else {
            throw AnalysisError.noFrames
        }

        // フレーム間隔の推定値（区間の秒計算に使用）
        let step: Double
        if frameTimes.count >= 2 {
            step = (frameTimes[frameTimes.count - 1] - frameTimes[0]) / Double(frameTimes.count - 1)
        } else {
            step = sampleInterval
        }

        // ---- 音声解析（0.6 → 0.85）: 元ファイルから m4a 抽出 → RMS エンベロープ ----
        var audioEnvelope: [Double]? = nil
        var audioWindowDuration: Double = 0
        if media.hasAudio {
            progress(0.6)
            if let result = await extractAudioEnvelope(from: media.sourceURL) {
                audioEnvelope = result.envelope
                audioWindowDuration = result.windowDuration
            }
            progress(0.85)
        } else {
            progress(0.85)
        }

        // ---- シーン分割（0.85 → 0.9） ----
        progress(0.9)
        let segments = computeSegments(diff: diffSignal, times: frameTimes, step: step,
                                       minSegment: options.minSegment, maxSegment: options.maxSegment,
                                       gridSize: gridSize)

        // ---- 区間スコア生値 ----
        var startTimes: [Double] = []
        var endTimes: [Double] = []
        var rawMotion: [Double] = []
        var rawSharpness: [Double] = []
        var rawFace: [Double] = []
        var rawAudio: [Double] = []

        for segment in segments {
            let s = segment.start
            let e = segment.end
            guard e > s, s < frameTimes.count else { continue }
            let startSec = frameTimes[s]
            var endSec = timeAt(e, times: frameTimes, step: step)
            if totalDuration > 0, endSec > totalDuration {
                endSec = totalDuration
            }
            guard endSec > startSec else { continue }

            // motion: 区間内 d[t] 平均
            var sumDiff: Double = 0
            for t in s..<e { sumDiff += diffSignal[t] }
            let motionMean = sumDiff / Double(e - s)

            // sharpness: 区間内 sharpness[t] 平均
            var sumSharp: Double = 0
            for t in s..<e { sumSharp += sharpnessSignal[t] }
            let sharpMean = sumSharp / Double(e - s)

            // face: 0.5 × 顔ありフレーム率 + 0.5 × 区間内最大顔面積比（検出実行フレーム基準）
            var sampledCount: Int = 0
            var faceHitCount: Int = 0
            var maxAreaInSegment: Double = 0
            for t in s..<e where faceSampled[t] {
                sampledCount += 1
                if faceFlags[t] { faceHitCount += 1 }
                if faceAreas[t] > maxAreaInSegment { maxAreaInSegment = faceAreas[t] }
            }
            let faceRaw: Double
            if sampledCount > 0 {
                let rate = Double(faceHitCount) / Double(sampledCount)
                faceRaw = 0.5 * rate + 0.5 * maxAreaInSegment
            } else {
                faceRaw = 0
            }

            // audio: 区間内 RMS エンベロープ平均（抽出失敗時は 0）
            let audioRaw: Double
            if let envelope = audioEnvelope {
                audioRaw = audioMean(envelope: envelope, windowDuration: audioWindowDuration,
                                     start: startSec, end: endSec)
            } else {
                audioRaw = 0
            }

            startTimes.append(startSec)
            endTimes.append(endSec)
            rawMotion.append(motionMean)
            rawSharpness.append(sharpMean)
            rawFace.append(faceRaw)
            rawAudio.append(audioRaw)
        }

        guard !startTimes.isEmpty else {
            progress(1.0)
            return []
        }

        // ---- 正規化（research.md §5） ----
        // motion / sharpness / audio は全区間 max 正規化 → さらに min-max 正規化。face は生値のまま。
        // ただし全区間 0 の指標（音声なし・顔なし・静止映像）は 0 のままにする（design §5 契約）。
        let maxMotion = Self.maxNormalized(rawMotion)
        let maxSharpness = Self.maxNormalized(rawSharpness)
        let maxAudio = Self.maxNormalized(rawAudio)

        let normMotion = Self.normalizeMetric(maxMotion)
        let normSharpness = Self.normalizeMetric(maxSharpness)
        let normFace = Self.normalizeMetric(rawFace)
        let normAudio = Self.normalizeMetric(maxAudio)

        // ---- 重み付き和 → 候補生成（score 降順） ----
        var candidates: [HighlightCandidate] = []
        candidates.reserveCapacity(startTimes.count)
        for i in 0..<startTimes.count {
            let weighted = options.weights.motion * normMotion[i]
                + options.weights.face * normFace[i]
                + options.weights.audio * normAudio[i]
                + options.weights.sharpness * normSharpness[i]
            let score = min(1.0, max(0.0, weighted))
            let reasons = Self.makeReasons(motion: normMotion[i], face: normFace[i],
                                           audio: normAudio[i], sharpness: normSharpness[i])
            let candidate = HighlightCandidate(
                id: UUID(),
                mediaID: media.id,
                start: startTimes[i],
                end: endTimes[i],
                score: score,
                motionScore: normMotion[i],
                faceScore: normFace[i],
                audioScore: normAudio[i],
                sharpnessScore: normSharpness[i],
                reasons: reasons,
                label: nil,
                source: .local
            )
            candidates.append(candidate)
        }
        candidates.sort { $0.score > $1.score }

        progress(1.0)
        return candidates
    }

    // MARK: - フレーム処理

    /// 32BGRA のピクセルバッファから gridWidth × gridHeight の輝度グリッドをブロック平均で作る。
    /// BGRA はリトルエンディアン並び: +0=B, +1=G, +2=R, +3=A。
    /// 輝度 = 0.299R + 0.587G + 0.114B
    private func brightnessGrid(from pixelBuffer: CVImageBuffer, gridWidth: Int, gridHeight: Int) -> [Float]? {
        let pixelWidth = CVPixelBufferGetWidth(pixelBuffer)
        let pixelHeight = CVPixelBufferGetHeight(pixelBuffer)
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let base = baseAddress.assumingMemoryBound(to: UInt8.self)

        var grid = [Float](repeating: 0, count: gridWidth * gridHeight)
        for gy in 0..<gridHeight {
            let yStart = gy * pixelHeight / gridHeight
            let yEnd = max(yStart + 1, (gy + 1) * pixelHeight / gridHeight)
            for gx in 0..<gridWidth {
                let xStart = gx * pixelWidth / gridWidth
                let xEnd = max(xStart + 1, (gx + 1) * pixelWidth / gridWidth)
                var sum: Float = 0
                var count: Float = 0
                var y = yStart
                while y < yEnd {
                    let rowBase = base + y * bytesPerRow
                    var x = xStart
                    while x < xEnd {
                        let offset = x * 4
                        let blue = Float(rowBase[offset])
                        let green = Float(rowBase[offset + 1])
                        let red = Float(rowBase[offset + 2])
                        sum += 0.299 * red + 0.587 * green + 0.114 * blue
                        count += 1
                        x += 1
                    }
                    y += 1
                }
                grid[gy * gridWidth + gx] = count > 0 ? sum / count : 0
            }
        }
        return grid
    }

    /// 鮮明さ: グリッドへのラプラシアン近似（横・縦）の分散の和。
    /// lx[i] = 2g[i] - g[i-1] - g[i+1]（端は除外）。var = max(0, meanSquare - mean²)
    private func sharpnessValue(ofGrid grid: [Float], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, grid.count == width * height else { return 0 }
        var laplacianX: [Float] = []
        var laplacianY: [Float] = []
        laplacianX.reserveCapacity(grid.count)
        laplacianY.reserveCapacity(grid.count)
        for y in 0..<height {
            let rowBase = y * width
            for x in 1..<(width - 1) {
                let i = rowBase + x
                laplacianX.append(2.0 * grid[i] - grid[i - 1] - grid[i + 1])
            }
        }
        for x in 0..<width {
            for y in 1..<(height - 1) {
                let i = y * width + x
                laplacianY.append(2.0 * grid[i] - grid[i - width] - grid[i + width])
            }
        }
        return variance(of: laplacianX) + variance(of: laplacianY)
    }

    /// var = max(0, meanSquare - mean²)
    private func variance(of values: [Float]) -> Double {
        guard !values.isEmpty else { return 0 }
        let meanSquareValue = Double(vDSP.meanSquare(values))
        let meanValue = Double(vDSP.mean(values))
        return max(0.0, meanSquareValue - meanValue * meanValue)
    }

    /// 顔検出（旧 VN* API。deprecated 警告は許容）。
    private func detectFace(in pixelBuffer: CVImageBuffer) -> (hasFace: Bool, maxArea: Double) {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return (false, 0)
        }
        guard let results = request.results as? [VNFaceObservation] else {
            return (false, 0)
        }
        var maxArea: Double = 0
        for observation in results {
            let area = Double(observation.boundingBox.width * observation.boundingBox.height)
            if area > maxArea {
                maxArea = area
            }
        }
        if results.isEmpty {
            return (false, 0)
        }
        return (true, maxArea)
    }

    // MARK: - 音声抽出（m4a 経由の RMS エンベロープ）

    /// 元ファイルから AVAssetExportPresetAppleM4A で一時 m4a へ音声抽出し、
    /// 50ms 窓の RMS エンベロープを返す。失敗時は throw せず nil（audio 0 で続行）。
    private func extractAudioEnvelope(from sourceURL: URL) async -> (envelope: [Double], windowDuration: Double)? {
        let sourceAsset = AVURLAsset(url: sourceURL)
        guard let exportSession = AVAssetExportSession(asset: sourceAsset,
                                                       presetName: AVAssetExportPresetAppleM4A) else {
            return nil
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("highlight-studio-audio-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }
        exportSession.outputURL = tempURL
        exportSession.outputFileType = .m4a

        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                exportSession.exportAsynchronously {
                    switch exportSession.status {
                    case .completed:
                        continuation.resume()
                    case .failed, .cancelled:
                        let error = exportSession.error ?? NSError(
                            domain: "com.aiteam.highlightstudio.analysis",
                            code: 11,
                            userInfo: [NSLocalizedDescriptionKey: "音声抽出に失敗しました"]
                        )
                        continuation.resume(throwing: error)
                    default:
                        let error = NSError(
                            domain: "com.aiteam.highlightstudio.analysis",
                            code: 12,
                            userInfo: [NSLocalizedDescriptionKey: "音声抽出が完了しませんでした"]
                        )
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch {
            // 抽出失敗は音声スコア 0 で続行（解析全体は失敗させない）
            return nil
        }

        do {
            let audioFile = try AVAudioFile(forReading: tempURL)
            let audioFormat = audioFile.processingFormat
            let sampleRate = audioFormat.sampleRate
            guard sampleRate > 0 else { return nil }
            let frameTotal = Int(audioFile.length)
            guard frameTotal > 0 else { return nil }
            if Double(frameTotal) / sampleRate > 1800.0 { return nil }
            guard let pcmBuffer = AVAudioPCMBuffer(format: audioFormat,
                                                   frameCapacity: AVAudioFrameCount(frameTotal)) else {
                return nil
            }
            try audioFile.read(into: pcmBuffer)
            guard let channelData = pcmBuffer.floatChannelData else { return nil }
            let frameCount = Int(pcmBuffer.frameLength)
            guard frameCount > 0 else { return nil }
            let channelCount = Int(audioFormat.channelCount)

            // チャンネル平均でモノラル化
            var mono = [Float](repeating: 0, count: frameCount)
            if channelCount <= 1 {
                let ch0 = channelData[0]
                for i in 0..<frameCount { mono[i] = ch0[i] }
            } else {
                let denominator = Float(channelCount)
                for i in 0..<frameCount {
                    var channelSum: Float = 0
                    for c in 0..<channelCount {
                        channelSum += channelData[c][i]
                    }
                    mono[i] = channelSum / denominator
                }
            }

            // 50ms 窓の RMS エンベロープ（vDSP.sumsq → sqrt）
            let windowSamples = max(1, Int((sampleRate * 0.05).rounded()))
            let windowCount = frameCount / windowSamples
            guard windowCount > 0 else { return nil }
            var envelope: [Double] = []
            envelope.reserveCapacity(windowCount)
            var windowBuffer = [Float](repeating: 0, count: windowSamples)
            var w = 0
            while w < windowCount {
                let base = w * windowSamples
                for i in 0..<windowSamples {
                    windowBuffer[i] = mono[base + i]
                }
                let sumSquares = vDSP.sumsq(windowBuffer)
                envelope.append(sqrt(Double(sumSquares) / Double(windowSamples)))
                w += 1
            }
            return (envelope, Double(windowSamples) / sampleRate)
        } catch {
            return nil
        }
    }

    /// 区間 [start, end) に重なる窓のエンベロープ平均。
    private func audioMean(envelope: [Double], windowDuration: Double, start: Double, end: Double) -> Double {
        guard windowDuration > 0, !envelope.isEmpty, end > start else { return 0 }
        let firstIndex = max(0, Int((start / windowDuration).rounded(.down)))
        let lastIndex = min(envelope.count - 1, Int((end / windowDuration).rounded(.up)) - 1)
        guard lastIndex >= firstIndex else { return 0 }
        var sum: Double = 0
        for i in firstIndex...lastIndex {
            sum += envelope[i]
        }
        return sum / Double(lastIndex - firstIndex + 1)
    }

    // MARK: - シーン分割

    /// カット点検出 → 区間化 → minSegment 統合 → maxSegment 再分割。
    /// 戻り値は採用フレームのインデックス区間 [start, end)。
    private func computeSegments(diff: [Double], times: [Double], step: Double,
                                 minSegment: Double, maxSegment: Double,
                                 gridSize: Int) -> [(start: Int, end: Int)] {
        let n = diff.count
        guard n >= 2 else {
            return n == 1 ? [(start: 0, end: 1)] : []
        }

        // 適応しきい値: 中央値 + 3σ（σ = 1.4826 × MAD）
        let baseline = Self.median(of: diff)
        let deviations = diff.map { abs($0 - baseline) }
        let mad = Self.median(of: deviations)
        let sigma = 1.4826 * mad
        let threshold = baseline + 3.0 * sigma
        // 絶対下限: グリッド全輝度総和スケールの 3%（真っ暗動画の微細揺れを拾わない）
        let absoluteFloor = Double(gridSize) * 128.0 * 0.03

        // カット候補（連続超過は最初の点のみ）
        var cutPoints: [Int] = []
        var i = 1
        while i < n {
            if diff[i] > threshold && diff[i] > absoluteFloor {
                cutPoints.append(i)
                var j = i + 1
                while j < n && diff[j] > threshold && diff[j] > absoluteFloor {
                    j += 1
                }
                i = j
            } else {
                i += 1
            }
        }

        // 区間化
        var boundaries: [Int] = [0]
        boundaries.append(contentsOf: cutPoints)
        var rawSegments: [(start: Int, end: Int)] = []
        if boundaries.count >= 2 {
            for k in 0..<(boundaries.count - 1) {
                rawSegments.append((start: boundaries[k], end: boundaries[k + 1]))
            }
        }
        rawSegments.append((start: boundaries[boundaries.count - 1], end: n))

        // minSegment 未満は前区間へ統合（最初の区間に前が無い場合はそのまま残す）
        var merged: [(start: Int, end: Int)] = []
        for segment in rawSegments {
            let duration = segmentSeconds(segment.start, segment.end, times: times, step: step)
            if let last = merged.last, duration < minSegment {
                merged[merged.count - 1] = (start: last.start, end: segment.end)
            } else {
                merged.append(segment)
            }
        }

        // maxSegment 超過は区間内の差分局所最大点で再分割（深さ制限付き）
        var result: [(start: Int, end: Int)] = []
        for segment in merged {
            splitLongSegment(segment.start, segment.end, diff: diff, times: times, step: step,
                             maxSegment: maxSegment, depth: 0, out: &result)
        }
        return result
    }

    /// 区間 [s, e) の長さ（秒）。times の範囲外は last + step で外挿。
    private func timeAt(_ index: Int, times: [Double], step: Double) -> Double {
        if index < times.count {
            return times[index]
        }
        let last = times.last ?? 0
        return last + step * Double(index - times.count + 1)
    }

    private func segmentSeconds(_ s: Int, _ e: Int, times: [Double], step: Double) -> Double {
        guard e > s else { return 0 }
        return max(0, timeAt(e, times: times, step: step) - timeAt(s, times: times, step: step))
    }

    /// maxSegment 超過区間の再分割。局所最大が見つからなければ中央で分割。深さ制限 6。
    private func splitLongSegment(_ s: Int, _ e: Int, diff: [Double], times: [Double], step: Double,
                                  maxSegment: Double, depth: Int,
                                  out: inout [(start: Int, end: Int)]) {
        if e <= s {
            return
        }
        let duration = segmentSeconds(s, e, times: times, step: step)
        if duration <= maxSegment || depth >= 6 || (e - s) < 4 {
            out.append((start: s, end: e))
            return
        }
        // 区間内部 (s, e) の差分局所最大点
        var bestIndex = -1
        var bestValue = -Double.infinity
        if e - s > 2 {
            for t in (s + 1)..<(e - 1) {
                if diff[t] > bestValue {
                    bestValue = diff[t]
                    bestIndex = t
                }
            }
        }
        if bestIndex <= s || bestIndex >= e {
            bestIndex = (s + e) / 2
        }
        if bestIndex <= s || bestIndex >= e {
            out.append((start: s, end: e))
            return
        }
        splitLongSegment(s, bestIndex, diff: diff, times: times, step: step,
                         maxSegment: maxSegment, depth: depth + 1, out: &out)
        splitLongSegment(bestIndex, e, diff: diff, times: times, step: step,
                         maxSegment: maxSegment, depth: depth + 1, out: &out)
    }

    // MARK: - 正規化・ユーティリティ

    /// 全区間 max 正規化（最大値 ≤ 0 なら全区間 0）
    private static func maxNormalized(_ values: [Double]) -> [Double] {
        guard let maxValue = values.max(), maxValue > 0 else {
            return [Double](repeating: 0, count: values.count)
        }
        return values.map { $0 / maxValue }
    }

    /// 指標の最終正規化。max == min のとき全区間 0.5。
    /// ただし全区間が 0（最大値 ≤ 0）の場合は 0.5 とせず 0 のまま（音声なし・顔なし等）。
    private static func normalizeMetric(_ values: [Double]) -> [Double] {
        guard let maxValue = values.max(), maxValue > 0 else {
            return [Double](repeating: 0, count: values.count)
        }
        guard let minValue = values.min(), maxValue > minValue else {
            return [Double](repeating: 0.5, count: values.count)
        }
        let span = maxValue - minValue
        return values.map { ($0 - minValue) / span }
    }

    /// 中央値（ソートして取る。配列は高々数万要素）
    private static func median(of values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sortedValues = values.sorted()
        let count = sortedValues.count
        if count % 2 == 1 {
            return sortedValues[count / 2]
        }
        return (sortedValues[count / 2 - 1] + sortedValues[count / 2]) / 2.0
    }

    /// design.md §7.3 の理由文テンプレート
    private static func makeReasons(motion: Double, face: Double, audio: Double, sharpness: Double) -> [String] {
        var reasons: [String] = []
        if motion >= 0.5 { reasons.append("動きが大きい") }
        if face >= 0.5 { reasons.append("顔が映っている") }
        if audio >= 0.5 { reasons.append("音声の盛り上がり") }
        if sharpness >= 0.5 { reasons.append("鮮明でブレが少ない") }
        if reasons.isEmpty { reasons.append("比較的静かなシーン") }
        return reasons
    }
}
