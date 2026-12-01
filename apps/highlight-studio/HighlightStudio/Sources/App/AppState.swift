import Foundation
import Combine
import AVFoundation

/// UI と Engine の全接続を持つアプリ状態（design.md §8）。
/// @MainActor に集約し、UI 更新はすべてこのアクター上で行う。
@MainActor
final class AppState: ObservableObject {

    // MARK: - 公開状態（@Published）

    @Published var mediaItems: [MediaItem] = []
    @Published var candidates: [HighlightCandidate] = []
    @Published var adoptedCandidateIDs: Set<UUID> = []
    @Published var beatInfo: BeatInfo?
    @Published var musicURL: URL?
    @Published var document: TimelineDocument?
    @Published var analysisOptions: AnalysisOptions = .default
    @Published var autoEditOptions: AutoEditEngine.Options = AutoEditEngine.Options()
    @Published var exportCodec: ExportService.Codec = .h264
    @Published var exportResolution: ExportResolution = .original
    @Published var isAnalyzing: Bool = false
    @Published var isProxying: Bool = false
    @Published var isExporting: Bool = false
    @Published var analysisProgress: Double = 0
    @Published var exportProgress: Double = 0
    @Published var statusMessage: String = "動画を追加して解析を実行してください。"
    @Published var selectedClipID: UUID?
    @Published var exchangeWarnings: [String] = []

    // fileImporter 用フラグ
    @Published var showVideoImporter: Bool = false
    @Published var showMusicImporter: Bool = false

    // シート表示フラグ
    @Published var showAnalysisSheet: Bool = false
    @Published var showExchangeSheet: Bool = false
    @Published var showExportSheet: Bool = false

    // MARK: - Engine 接続

    let player = PlayerController()

    private let importService = ImportService()
    private let proxyService = ProxyService()
    private let analysisEngine = AnalysisEngine()
    private let audioAnalysisService = AudioAnalysisService()
    private let autoEditEngine = AutoEditEngine()
    private let compositionBuilder = CompositionBuilder()
    private let exportService = ExportService()
    private let exchangeService = ExchangeService()

    // MARK: - 派生値

    /// 採用チェック済みの候補（空なら候補全体を自動編集の対象とする）
    var adoptedCandidates: [HighlightCandidate] {
        if adoptedCandidateIDs.isEmpty { return candidates }
        return candidates.filter { adoptedCandidateIDs.contains($0.id) }
    }

    /// 選択中のクリップ（タイムライン操作用）
    var selectedClip: TimelineClip? {
        guard let id = selectedClipID, let doc = document else { return nil }
        return doc.clips.first { $0.id == id }
    }

    // MARK: - 取り込み

    /// 動画を取り込む: probe → 追加 → プロキシ生成 → proxyURL 反映。
    /// 1 ファイル失敗でも続行し、失敗内容を statusMessage に積む。
    func addVideos(at urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            isProxying = true
            var failures: [String] = []
            var succeeded = 0
            for url in urls {
                do {
                    let item = try await importService.probeVideo(at: url)
                    mediaItems.append(item)
                    do {
                        let proxyURL = try await proxyService.makeProxy(for: item)
                        if let index = mediaItems.firstIndex(where: { $0.id == item.id }) {
                            var updated = mediaItems[index]
                            updated.proxyURL = proxyURL
                            mediaItems[index] = updated
                        }
                        succeeded += 1
                        statusMessage = "取り込み完了: \(item.fileName)"
                    } catch {
                        failures.append("\(item.fileName): プロキシ生成失敗（\(error.localizedDescription)）")
                        succeeded += 1
                    }
                } catch {
                    failures.append("\(url.lastPathComponent): 読み込み失敗（\(error.localizedDescription)）")
                }
            }
            isProxying = false
            if failures.isEmpty {
                statusMessage = "\(succeeded) 件の動画を取り込みました。"
            } else {
                statusMessage = failures.joined(separator: " ／ ")
            }
        }
    }

    /// 音楽を取り込みビート解析する。解析は Task.detached で実行する。
    func addMusic(at url: URL) {
        Task {
            statusMessage = "音楽を解析中: \(url.lastPathComponent)"
            let service = audioAnalysisService
            do {
                let info: BeatInfo = try await Task.detached {
                    try await service.analyzeMusic(at: url)
                }.value
                beatInfo = info
                musicURL = url
                statusMessage = String(format: "音楽を取り込みました: %@（%.1f BPM・%d 拍）",
                                       url.lastPathComponent, info.bpm, info.beats.count)
            } catch {
                statusMessage = "音楽解析に失敗しました: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - 解析・自動編集

    /// ハイライト解析。mediaID が nil なら全媒体を対象とする。
    func runAnalysis(for mediaID: UUID? = nil) {
        let targets: [MediaItem]
        if let id = mediaID {
            targets = mediaItems.filter { $0.id == id }
        } else {
            targets = mediaItems
        }
        guard !targets.isEmpty else {
            statusMessage = "解析する動画がありません。先に動画を追加してください。"
            return
        }
        guard !isAnalyzing else { return }
        Task {
            isAnalyzing = true
            var failures: [String] = []
            for item in targets {
                setAnalysisState(.running, for: item.id)
                analysisProgress = 0
                do {
                    let engine = analysisEngine
                    let options = analysisOptions
                    let media = item
                    let newCandidates: [HighlightCandidate] = try await engine.analyze(
                        media: media,
                        options: options,
                        progress: { value in
                            Task { @MainActor in
                                self.analysisProgress = min(max(value, 0), 1)
                            }
                        }
                    )
                    // 旧候補をクリアしてから投入（他の媒体の候補は保持）
                    candidates.removeAll { $0.mediaID == item.id }
                    candidates.append(contentsOf: newCandidates)
                    adoptedCandidateIDs = adoptedCandidateIDs.intersection(Set(candidates.map { $0.id }))
                    setAnalysisState(.done, for: item.id)
                    statusMessage = "\(item.fileName): 候補 \(newCandidates.count) 件を検出しました。"
                } catch {
                    candidates.removeAll { $0.mediaID == item.id }
                    setAnalysisState(.failed(error.localizedDescription), for: item.id)
                    failures.append("\(item.fileName): 解析失敗（\(error.localizedDescription)）")
                }
            }
            isAnalyzing = false
            analysisProgress = 0
            if !failures.isEmpty {
                statusMessage = failures.joined(separator: " ／ ")
            } else if targets.count > 1 {
                statusMessage = "\(targets.count) 件の解析が完了しました。"
            }
        }
    }

    /// 採用候補からタイムラインを自動生成し、プレイヤーへ再読込する。
    func runAutoEdit() {
        let pool = adoptedCandidates
        guard !pool.isEmpty else {
            statusMessage = "採用候補がありません。解析を実行するか、候補にチェックを付けてください。"
            return
        }
        Task {
            let doc = autoEditEngine.build(
                candidates: pool,
                media: mediaItems,
                beats: beatInfo,
                musicURL: musicURL,
                options: autoEditOptions
            )
            document = doc
            selectedClipID = nil
            statusMessage = String(format: "自動編集完了: %d クリップ・%.1f 秒", doc.clips.count, doc.totalDuration)
            rebuildPreview()
        }
    }

    // MARK: - 書き出し

    /// タイムラインを指定 URL へ MP4 書き出しする。
    func exportVideo(to url: URL) {
        guard let doc = document else {
            statusMessage = "書き出すタイムラインがありません。先に自動編集を実行してください。"
            return
        }
        guard !isExporting else { return }
        Task {
            isExporting = true
            exportProgress = 0
            do {
                let service = exportService
                let codec = exportCodec
                let media = mediaItems
                var exportDocument = doc  // 値型のコピー。シートで選択された解像度を反映する
                exportDocument.resolution = exportResolution
                try await service.export(
                    document: exportDocument,
                    media: media,
                    codec: codec,
                    to: url,
                    progress: { value in
                        Task { @MainActor in
                            self.exportProgress = min(max(value, 0), 1)
                        }
                    }
                )
                statusMessage = "書き出し完了: \(url.lastPathComponent)"
            } catch {
                statusMessage = "書き出しに失敗しました: \(error.localizedDescription)"
            }
            isExporting = false
        }
    }

    // MARK: - AI 連携（JSON 入出力）

    func writeExchange(to url: URL) {
        do {
            try exchangeService.writeJSON(candidates: candidates, media: mediaItems, beats: beatInfo, to: url)
            statusMessage = "JSON を書き出しました: \(url.lastPathComponent)"
        } catch {
            statusMessage = "JSON 書き出しに失敗しました: \(error.localizedDescription)"
        }
    }

    func readExchange(from url: URL) {
        do {
            let result = try exchangeService.readJSON(from: url, knownMedia: mediaItems)
            // 同一 mediaID の既存候補は差し替え、それ以外は保持
            var merged = candidates
            for incoming in result.candidates {
                merged.removeAll { $0.mediaID == incoming.mediaID }
            }
            merged.append(contentsOf: result.candidates)
            candidates = merged
            adoptedCandidateIDs = adoptedCandidateIDs.intersection(Set(candidates.map { $0.id }))
            if let beats = result.beats {
                beatInfo = beats
            }
            exchangeWarnings = result.warnings
            statusMessage = "JSON を読み込みました: 候補 \(result.candidates.count) 件・警告 \(result.warnings.count) 件"
        } catch {
            statusMessage = "JSON 読み込みに失敗しました: \(error.localizedDescription)"
        }
    }

    // MARK: - 手動調整（タイムライン）

    /// クリップを差し替えて再計算する（軽量変更のためプレイヤーは再読込しない）。
    func updateClip(_ clip: TimelineClip) {
        guard var doc = document else { return }
        guard let index = doc.clips.firstIndex(where: { $0.id == clip.id }) else { return }
        doc.clips[index] = clip
        doc.clips = TimelineMath.relayout(doc.clips)
        document = doc
    }

    /// クリップを並び替える（offset: -1 で前へ、+1 で後ろへ）。
    func moveClip(id: UUID, offset: Int) {
        guard offset != 0, var doc = document else { return }
        guard let index = doc.clips.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard doc.clips.indices.contains(target) else { return }
        let clip = doc.clips.remove(at: index)
        doc.clips.insert(clip, at: target)
        doc.clips = TimelineMath.relayout(doc.clips)
        document = doc
    }

    func deleteClip(id: UUID) {
        guard var doc = document else { return }
        doc.clips.removeAll { $0.id == id }
        doc.clips = TimelineMath.relayout(doc.clips)
        document = doc
        if selectedClipID == id {
            selectedClipID = nil
        }
    }

    /// トリミング。最小 0.5 秒、媒体長を超えないようクランプし sourceIn < sourceOut を保証する。
    func trimClip(id: UUID, newIn: Double, newOut: Double) {
        guard var doc = document else { return }
        guard let index = doc.clips.firstIndex(where: { $0.id == id }) else { return }
        let clip = doc.clips[index]
        let mediaDuration: Double = mediaItems.first(where: { $0.id == clip.mediaID })?.duration ?? 0
        let upperLimit: Double = mediaDuration > 0 ? mediaDuration : clip.sourceOut
        let clampedIn: Double = max(0, min(newIn, upperLimit - 0.5))
        let clampedOut: Double = max(clampedIn + 0.5, min(newOut, upperLimit))
        var updated = clip
        updated.sourceIn = clampedIn
        updated.sourceOut = clampedOut
        doc.clips[index] = updated
        doc.clips = TimelineMath.relayout(doc.clips)
        document = doc
    }

    // MARK: - プレビュー再構築

    /// document から Composition を作り直してプレイヤーへ読み込む。
    /// makeComposition は同期 throws なので Task.detached で実行する。
    func rebuildPreview() {
        guard let doc = document else {
            statusMessage = "プレビュー対象のタイムラインがありません。"
            return
        }
        let builder = compositionBuilder
        let media = mediaItems
        let snapshot = doc
        Task {
            do {
                let result: CompositionResult = try await Task.detached {
                    try builder.makeComposition(document: snapshot, media: media, useProxies: true)
                }.value
                let item = AVPlayerItem(asset: result.composition)
                player.load(item: item,
                            videoComposition: result.videoComposition,
                            audioMix: result.audioMix)
                statusMessage = String(format: "プレビューを再構築しました（%.1f 秒）", snapshot.totalDuration)
            } catch {
                statusMessage = "プレビュー構築に失敗しました: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - 候補の採用

    func toggleAdoption(id: UUID) {
        if adoptedCandidateIDs.contains(id) {
            adoptedCandidateIDs.remove(id)
        } else {
            adoptedCandidateIDs.insert(id)
        }
    }

    func adoptAll() {
        adoptedCandidateIDs = Set(candidates.map { $0.id })
    }

    func adoptNone() {
        adoptedCandidateIDs.removeAll()
    }

    // MARK: - プライベートヘルパー

    private func setAnalysisState(_ state: AnalysisState, for mediaID: UUID) {
        guard let index = mediaItems.firstIndex(where: { $0.id == mediaID }) else { return }
        var updated = mediaItems[index]
        updated.analysisState = state
        mediaItems[index] = updated
    }
}
