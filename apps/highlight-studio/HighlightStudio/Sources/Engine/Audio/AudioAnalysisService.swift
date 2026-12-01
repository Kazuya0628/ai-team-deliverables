// AudioAnalysisService.swift
// ビート検出: AVAudioFile → Float32 PCM → vDSP STFT → spectral flux → 自己相関で BPM → 拍グリッド
// research.md §6 の手順に忠実な実装。FFT は古典 C API（vDSP_create_fftsetup / vDSP_fft_zip / vDSP_ctoz）のみ。
// 契約: BeatInfo は Models.swift（design.md §5）。

import Foundation
import AVFoundation
import Accelerate

final class AudioAnalysisService: Sendable {

    /// エラー種別（このファイル内でのみ使用）
    private enum BeatError: Error, LocalizedError {
        case invalidFormat
        case tooLong
        case tooShort
        case bufferAllocationFailed
        case fftSetupFailed

        var errorDescription: String? {
            switch self {
            case .invalidFormat:
                return "オーディオ形式を読み取れませんでした。"
            case .tooLong:
                return "曲が長すぎます。30分以内のファイルを指定してください。"
            case .tooShort:
                return "曲が短すぎます。"
            case .bufferAllocationFailed:
                return "オーディオバッファを確保できませんでした。"
            case .fftSetupFailed:
                return "FFT の初期化に失敗しました。"
            }
        }
    }

    /// STFT・テンポ推定の固定パラメータ
    private enum Config {
        static let windowSize = 1024
        static let hopSize = 512
        static let binCount = 513          // 0...512（N/2 + 1）
        static let log2n = vDSP_Length(10)  // windowSize=1024 点に対応（2^10 = 1024）
        static let smoothingFrames = 4     // flux の移動平均幅
        static let maxDurationSeconds = 1800.0  // 30分
        static let silenceThreshold: Float = 1e-4
        static let fallbackBPM = 120.0
        static let tempoTargetBPM = 105.0  // 90〜150 の中心
        static let halfMultiplierThreshold = 0.85  // 倍/半倍候補が採用されるスコア比
    }

    /// 曲ファイルを解析して BPM と拍位置を返す。
    /// 重い CPU 処理のため呼び出し側が Task で包む前提の async 関数。
    func analyzeMusic(at url: URL) async throws -> BeatInfo {
        // ---- 1. ファイル読み込み ----
        let audioFile = try AVAudioFile(forReading: url)
        let audioFormat = audioFile.processingFormat
        let sampleRate = audioFormat.sampleRate
        guard sampleRate > 0 else {
            throw BeatError.invalidFormat
        }
        let totalFrames = Int(audioFile.length)
        let durationSeconds = Double(totalFrames) / sampleRate
        if durationSeconds > Config.maxDurationSeconds {
            throw BeatError.tooLong
        }
        guard totalFrames > 0 else {
            throw BeatError.tooShort
        }
        if totalFrames < Config.windowSize {
            throw BeatError.tooShort
        }
        guard let pcmBuffer = AVAudioPCMBuffer(format: audioFormat,
                                               frameCapacity: AVAudioFrameCount(totalFrames)) else {
            throw BeatError.bufferAllocationFailed
        }
        try audioFile.read(into: pcmBuffer)

        // ---- 2. モノラル化（チャンネル平均） ----
        guard let channelData = pcmBuffer.floatChannelData else {
            throw BeatError.bufferAllocationFailed
        }
        let frameCount = Int(pcmBuffer.frameLength)
        guard frameCount >= Config.windowSize else {
            throw BeatError.tooShort
        }
        let channelCount = Int(audioFormat.channelCount)
        var mono = [Float](repeating: 0, count: frameCount)
        if channelCount <= 1 {
            let ch0 = channelData[0]
            for i in 0..<frameCount {
                mono[i] = ch0[i]
            }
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

        // ---- フォールバック判定 1: 静音 ----
        var maxAbsolute: Float = 0
        for value in mono {
            let magnitude = value < 0 ? -value : value
            if magnitude > maxAbsolute {
                maxAbsolute = magnitude
            }
        }
        if maxAbsolute < Config.silenceThreshold {
            return Self.fallbackBeatInfo(url: url, durationSeconds: durationSeconds)
        }

        // ---- 3. STFT（窓 1024・ホップ 512・自前ハニング窓・古典 C API の FFT） ----
        let windowSize = Config.windowSize
        let hopSize = Config.hopSize
        let binCount = Config.binCount
        let stftFrameCount = (frameCount - windowSize) / hopSize + 1
        guard stftFrameCount >= 2 else {
            return Self.fallbackBeatInfo(url: url, durationSeconds: durationSeconds)
        }

        // ハニング窓は自前計算（vDSP_hann_window はシグネチャ未確認につき不使用）
        var hann = [Float](repeating: 0, count: windowSize)
        for i in 0..<windowSize {
            hann[i] = Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double(i) / 1023.0)))
        }

        // FFT setup（ループ外で 1 回だけ生成、使用後に破棄）
        guard let fftSetup = vDSP_create_fftsetup(Config.log2n, FFTRadix(FFTRadix2)) else {
            throw BeatError.fftSetupFailed
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        // split-complex バッファ（ループ外で確保、ループ後に解放）
        let realPointer = UnsafeMutablePointer<Float>.allocate(capacity: windowSize)
        let imagPointer = UnsafeMutablePointer<Float>.allocate(capacity: windowSize)
        defer {
            realPointer.deallocate()
            imagPointer.deallocate()
        }
        var splitComplex = DSPSplitComplex(realp: realPointer, imagp: imagPointer)

        var interleaved = [Float](repeating: 0, count: windowSize * 2)  // [re, im, re, im, ...]
        var frameBuffer = [Float](repeating: 0, count: windowSize)
        var magnitudeCurrent = [Float](repeating: 0, count: binCount)
        var magnitudePrevious = [Float](repeating: 0, count: binCount)
        let zeroBuffer = [Float](repeating: 0, count: binCount)

        // spectral flux（振幅スペクトル全体は保持せず、直前フレーム分だけ保持して逐次計算）
        var flux: [Double] = []
        flux.reserveCapacity(stftFrameCount)
        var hasPrevious = false

        for frame in 0..<stftFrameCount {
            let start = frame * hopSize
            for i in 0..<windowSize {
                frameBuffer[i] = mono[start + i]
            }
            // 窓掛け（vDSP.multiply で同長の窓配列と）
            let windowed = vDSP.multiply(frameBuffer, hann)
            // interleaved 複素配列 [re=窓掛け値, im=0]
            for i in 0..<windowSize {
                interleaved[2 * i] = windowed[i]
                interleaved[2 * i + 1] = 0
            }
            // vDSP_ctoz: interleaved（DSPComplex 連続配列なのでストライド 1）→ split-complex
            try interleaved.withUnsafeBufferPointer { (floatPointer: UnsafeBufferPointer<Float>) in
                guard let baseAddress = floatPointer.baseAddress else {
                    throw BeatError.fftSetupFailed
                }
                baseAddress.withMemoryRebound(to: DSPComplex.self, capacity: windowSize) { (complexPointer: UnsafePointer<DSPComplex>) in
                    vDSP_ctoz(complexPointer, 1, &splitComplex, 1, vDSP_Length(windowSize))
                }
            }
            // 複素 FFT 正方向（虚部 0 を与える方式で zrip のパック形式を回避）
            vDSP_fft_zip(fftSetup, &splitComplex, 1, Config.log2n, FFTDirection(FFT_FORWARD))
            // 振幅スペクトル（bin 0...512）
            vDSP_vdist(realPointer, 1, imagPointer, 1, &magnitudeCurrent, 1, vDSP_Length(binCount))

            // spectral flux: Σ max(0, mag[t][k] - mag[t-1][k])（k = 1...512 の増分のみ寄与）
            if hasPrevious {
                let difference = vDSP.subtract(magnitudeCurrent, magnitudePrevious)
                let positive = vDSP.maximum(difference, zeroBuffer)
                flux.append(Double(vDSP.sum(positive)))
            } else {
                flux.append(0)
                hasPrevious = true
            }
            magnitudePrevious = magnitudeCurrent
        }

        // ---- 4. 平滑化: 4 フレーム移動平均 → オンセットエンベロープ ----
        var envelope = [Double](repeating: 0, count: flux.count)
        for t in 0..<flux.count {
            let start = max(0, t - Config.smoothingFrames + 1)
            var sum: Double = 0
            for k in start...t {
                sum += flux[k]
            }
            envelope[t] = sum / Double(t - start + 1)
        }
        let envRate = sampleRate / Double(hopSize)
        guard envelope.count >= 2, envRate > 0 else {
            return Self.fallbackBeatInfo(url: url, durationSeconds: durationSeconds)
        }

        // ---- 5. テンポ: 自己相関（vDSP.dot の lag ループ） ----
        let envelopeMean = envelope.reduce(0, +) / Double(envelope.count)
        let centered = envelope.map { $0 - envelopeMean }
        if centered.count < 4 {
            return Self.fallbackBeatInfo(url: url, durationSeconds: durationSeconds)
        }

        let minimumLag = max(1, Int((envRate / 3.0).rounded(.down)))   // ≈180 BPM
        let maximumLag = min(centered.count - 1, Int(envRate.rounded(.down)))  // ≈60 BPM
        guard maximumLag >= minimumLag else {
            return Self.fallbackBeatInfo(url: url, durationSeconds: durationSeconds)
        }

        var bestLag = -1
        var bestScore = -Double.infinity
        for lag in minimumLag...maximumLag {
            let score = Self.dotShifted(centered, lag: lag)
            if score > bestScore {
                bestScore = score
                bestLag = lag
            }
        }
        guard bestLag > 0, bestScore > 0 else {
            return Self.fallbackBeatInfo(url: url, durationSeconds: durationSeconds)
        }

        // 倍/半倍補正: best の lag/2 と lag*2 も確認し、
        // スコアが best の 0.85 倍以上の解の中で 105 BPM に最も近いものを採用
        var candidateLags: [Int] = [bestLag]
        let halfLag = bestLag / 2
        if halfLag >= minimumLag {
            candidateLags.append(halfLag)
        }
        let doubleLag = bestLag * 2
        if doubleLag <= maximumLag {
            candidateLags.append(doubleLag)
        }
        var chosenLag = bestLag
        var bestDistance = Double.infinity
        for lag in candidateLags {
            let score = Self.dotShifted(centered, lag: lag)
            guard score >= bestScore * Config.halfMultiplierThreshold else { continue }
            let candidateBPM = 60.0 * envRate / Double(lag)
            let distance = abs(candidateBPM - Config.tempoTargetBPM)
            if distance < bestDistance {
                bestDistance = distance
                chosenLag = lag
            }
        }

        let bpm = 60.0 * envRate / Double(chosenLag)
        if !(bpm >= 60.0 && bpm <= 180.0) {
            // ---- フォールバック判定 2: 極端なテンポ ----
            return Self.fallbackBeatInfo(url: url, durationSeconds: durationSeconds)
        }

        // ---- 6. 拍グリッド: 位相 φ ∈ [0, Δ) を 1ms 刻みで全探索 ----
        let beatDelta = 60.0 / bpm
        var bestPhase = 0.0
        var bestPhaseScore = -Double.infinity
        var phase = 0.0
        while phase < beatDelta {
            let score = Self.phaseScore(phase: phase, delta: beatDelta,
                                        envelope: envelope, envRate: envRate)
            if score > bestPhaseScore {
                bestPhaseScore = score
                bestPhase = phase
            }
            phase += 0.001
        }

        var beats: [Double] = []
        var beatTime = bestPhase
        while beatTime < durationSeconds {
            beats.append(beatTime)
            beatTime += beatDelta
        }

        return BeatInfo(bpm: bpm,
                        beats: beats,
                        sourceName: url.lastPathComponent,
                        duration: durationSeconds)
    }

    // MARK: - ヘルパー

    /// 自己相関 1 lag 分: dot(x[0..n-lag], x[lag...])
    private static func dotShifted(_ x: [Double], lag: Int) -> Double {
        let n = x.count
        guard lag > 0, lag < n else { return 0 }
        var left = [Double](repeating: 0, count: n - lag)
        var right = [Double](repeating: 0, count: n - lag)
        for i in 0..<(n - lag) {
            left[i] = x[i]
            right[i] = x[i + lag]
        }
        return Double(vDSP.dot(left, right))
    }

    /// 位相 φ の評価: 各拍位置（±2 フレーム窓内のエンベロープ最大値）の総和
    private static func phaseScore(phase: Double, delta: Double,
                                   envelope: [Double], envRate: Double) -> Double {
        let count = envelope.count
        guard count > 0, delta > 0, envRate > 0 else { return 0 }
        let horizonSeconds = Double(count) / envRate
        var total: Double = 0
        var beatTime = phase
        while beatTime < horizonSeconds {
            let nearestIndex = Int((beatTime * envRate).rounded())
            let lower = max(0, nearestIndex - 2)
            let upper = min(count - 1, nearestIndex + 2)
            if lower <= upper {
                var value = envelope[lower]
                var k = lower + 1
                while k <= upper {
                    if envelope[k] > value {
                        value = envelope[k]
                    }
                    k += 1
                }
                total += value
            }
            beatTime += delta
        }
        return total
    }

    /// フォールバック（design.md §7.4.8）: 120 BPM・0 秒から 0.5 秒刻みのグリッド
    private static func fallbackBeatInfo(url: URL, durationSeconds: Double) -> BeatInfo {
        var beats: [Double] = []
        var beatTime = 0.0
        while beatTime < durationSeconds {
            beats.append(beatTime)
            beatTime += 0.5
        }
        return BeatInfo(bpm: Config.fallbackBPM,
                        beats: beats,
                        sourceName: url.lastPathComponent,
                        duration: durationSeconds)
    }
}
