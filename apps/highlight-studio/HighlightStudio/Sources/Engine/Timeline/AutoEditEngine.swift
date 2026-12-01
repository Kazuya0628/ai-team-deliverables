//
//  AutoEditEngine.swift
//  HighlightStudio — Engine/Timeline
//
//  ハイライト候補＋ビート情報から TimelineDocument を自動生成する純関数エンジン。
//  design.md §5（型契約）/ §6（サービス契約）/ §7.5（拍同期の考え方）に忠実に実装。
//  - throws なし・同期・pure 関数（Engine は可変状態を持たない）
//  - candidates が空なら clips 空の TimelineDocument を返す（throw しない）
//  - timelineStart は最後に TimelineMath.relayout(_:)（Document.swift 共用ヘルパー）で確定する
//

import Foundation

/// 自動編集エンジン（design.md §6 の契約どおり。シグネチャ変更禁止）
final class AutoEditEngine: Sendable {

    // MARK: Options（design.md §6 契約どおり・既定値変更禁止）

    struct Options: Sendable {
        var targetDuration: Double = 45      // 目標尺秒
        var minClipBeats: Int = 8            // 1クリップ最短拍数
        var maxClipBeats: Int = 16           // 1クリップ最長拍数
        var snapToBeats: Bool = true         // 拍へのスナップ
        var sortByScore: Bool = true         // true: score順, false: 時系列
        var addTransitions: Bool = true      // 拍境界＋0.5s オーバーラップでディゾルブ
        var openingTitle: String? = nil      // 冒頭タイトル（最初のクリップの titleText へ）
    }

    // MARK: 内部簿記（build 内ローカルでのみ使う private 入れ子）

    /// 候補ごとの「次に使える開始位置」記録（再利用対策）
    private struct CandidateCursor {
        let candidate: HighlightCandidate
        let media: MediaItem
        /// candidate.start からのオフセット秒。使い切ったら 0 に戻す（最初から再度）
        var nextOffset: Double = 0
    }

    /// TimelineClip 確定前の作業用
    private struct DraftClip {
        var mediaID: UUID
        var sourceIn: Double
        var sourceOut: Double
        var transitionIn: TransitionKind = .none
        var titleText: String?
    }

    // MARK: 定数

    /// 候補枯渇時の再利用ラウンド上限（無限ループ防止）
    private static let maxReuseRounds = 8
    /// 再利用時にこれ未満の残りは無視（手動トリミング最小 0.5 秒に合わせる）
    private static let minimumUsableSeconds = 0.5
    /// ビートなし時のクリップ長候補（仕様: 2, 4, 6 秒のうち収まる最大の偶数秒）
    private static let fixedClipLengths: [Double] = [6.0, 4.0, 2.0]

    // MARK: 公開 API（design.md §6 契約）

    /// 候補＋ビートからタイムラインを自動生成。候補が拍より少ない間は繰り返し使用しない（枯渇時は長めクリップで埋める）。
    func build(candidates: [HighlightCandidate], media: [MediaItem],
               beats: BeatInfo?, musicURL: URL?, options: Options) -> TimelineDocument {

        // 候補が空なら clips 空のドキュメント（throw しない）
        guard !candidates.isEmpty else {
            return TimelineDocument(
                title: AutoEditEngine.makeTitle(),
                clips: [],
                musicURL: musicURL,
                beats: beats?.beats ?? [],
                bpm: beats?.bpm,
                targetDuration: options.targetDuration,
                resolution: .fullHD, // v0.1 の既定（Options に resolution は無いので固定）
                createdAt: Date()
            )
        }

        // mediaID → MediaItem の索引（不明 mediaID の候補は静かにスキップ）
        var mediaByID: [UUID: MediaItem] = [:]
        for item in media {
            mediaByID[item.id] = item
        }

        // ビート情報の妥当性確認（bpm 異常・拍配列空は「ビートなし」扱い）
        var beatDelta: Double? = nil
        if let info = beats, info.bpm.isFinite, info.bpm > 0, !info.beats.isEmpty {
            beatDelta = 60.0 / info.bpm
        }

        // 並び順: sortByScore == true なら score 降順、false なら（start 昇順・同点は mediaID）時系列
        let ordered = Self.sortedCandidates(candidates, byScore: options.sortByScore)

        // 再利用簿記つきカーソル（不明媒体・無効区間は除外）
        var cursors: [CandidateCursor] = []
        for candidate in ordered {
            guard let item = mediaByID[candidate.mediaID] else { continue }
            guard candidate.duration.isFinite, candidate.duration > 0 else { continue }
            cursors.append(CandidateCursor(candidate: candidate, media: item))
        }

        // 配置ループ（ラウンド 0 = 各候補の初回使用、以降は枯渇時の再利用）
        var drafts: [DraftClip] = []
        var placedTotal: Double = 0
        var round = 0
        while placedTotal < options.targetDuration, round < AutoEditEngine.maxReuseRounds {
            var progressed = false
            for index in cursors.indices {
                if placedTotal >= options.targetDuration { break }
                let entry = cursors[index]
                let candidate = entry.candidate

                // 使える残り領域（終端に達していたら最初から再度）
                var offset = entry.nextOffset
                if !offset.isFinite || candidate.duration - offset < AutoEditEngine.minimumUsableSeconds {
                    offset = 0
                }
                let usableIn = candidate.start + offset
                let usableRemaining = candidate.duration - offset
                guard usableRemaining >= AutoEditEngine.minimumUsableSeconds else { continue }

                // クリップ長決定（拍優先 → 2/4/6 秒 → 全区間）
                let length = Self.clipLength(usable: usableRemaining, beatDelta: beatDelta, options: options)
                guard length.isFinite, length > 0 else { continue }

                // 媒体末尾・候補末尾でクランプ
                let mediaDuration = entry.media.duration
                let mediaEnd = (mediaDuration.isFinite && mediaDuration > 0) ? mediaDuration : Double.infinity
                let maxOut = min(candidate.end, mediaEnd)
                let sourceIn = usableIn
                var sourceOut = sourceIn + length
                if sourceOut > maxOut {
                    sourceOut = maxOut
                }
                guard sourceOut - sourceIn >= AutoEditEngine.minimumUsableSeconds else { continue }

                drafts.append(DraftClip(mediaID: candidate.mediaID,
                                        sourceIn: sourceIn,
                                        sourceOut: sourceOut))
                placedTotal += (sourceOut - sourceIn)
                progressed = true

                // 次に使える開始位置を記録（使い切ったら最初から）
                var nextOffset = sourceOut - candidate.start
                if candidate.duration - nextOffset < AutoEditEngine.minimumUsableSeconds {
                    nextOffset = 0
                }
                cursors[index].nextOffset = nextOffset
            }
            if !progressed { break }
            round += 1
        }

        // トランジション: addTransitions == true なら 2 個目以降に crossDissolve
        if options.addTransitions, drafts.count > 1 {
            for index in drafts.indices where index >= 1 {
                drafts[index].transitionIn = .crossDissolve
            }
        }

        // TimelineClip 化（timelineStart は暫定 0 → 最後に relayout で確定）
        var clips: [TimelineClip] = drafts.map { draft in
            TimelineClip(id: UUID(),
                         mediaID: draft.mediaID,
                         sourceIn: draft.sourceIn,
                         sourceOut: draft.sourceOut,
                         transitionIn: draft.transitionIn,
                         titleText: draft.titleText,
                         timelineStart: 0)
        }
        clips = TimelineMath.relayout(clips)

        // 冒頭タイトル
        if let title = options.openingTitle, !clips.isEmpty {
            clips[0].titleText = title
        }

        return TimelineDocument(
            title: AutoEditEngine.makeTitle(),
            clips: clips,
            musicURL: musicURL,
            beats: beats?.beats ?? [],
            bpm: beats?.bpm,
            targetDuration: options.targetDuration,
            resolution: .fullHD, // v0.1 の既定（Options に resolution は無いので固定）
            createdAt: Date()
        )
    }

    // MARK: private ヘルパー

    /// 並び順（score 降順 or 時系列。同点は mediaID で決定打ち）
    private static func sortedCandidates(_ candidates: [HighlightCandidate],
                                         byScore: Bool) -> [HighlightCandidate] {
        let sorted: [HighlightCandidate] = candidates
        if byScore {
            return sorted.sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.start != rhs.start { return lhs.start < rhs.start }
                return lhs.mediaID.uuidString < rhs.mediaID.uuidString
            }
        }
        return sorted.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.mediaID.uuidString < rhs.mediaID.uuidString
        }
    }

    /// 使える残り領域に収まる最大のクリップ長。
    /// - beats がある時: minClipBeats...maxClipBeats を大きい方から試し「拍数 × Δ ≤ 残り」を満たす最大拍数。
    ///   どの拍数も入らない場合は候補全区間をそのまま使う（拍同期なし・短クリップ）。
    ///   snapToBeats == true の場合は長さを拍数 × Δ に（終端超過は呼び出し側でクランプ）。
    /// - beats がない時: 2, 4, 6 秒のうち収まる最大の偶数秒（どれも入らないなら全区間）。
    private static func clipLength(usable remaining: Double,
                                   beatDelta: Double?,
                                   options: Options) -> Double {
        guard remaining.isFinite, remaining > 0 else { return 0 }

        if let delta = beatDelta, delta.isFinite, delta > 0 {
            let minBeats = max(1, options.minClipBeats)
            let maxBeats = max(minBeats, options.maxClipBeats)
            var beatsCount = 0
            var count = maxBeats
            while count >= minBeats {
                if Double(count) * delta <= remaining {
                    beatsCount = count
                    break
                }
                count -= 1
            }
            if beatsCount > 0 {
                return Double(beatsCount) * delta
            }
            return remaining // 短クリップ: 拍同期なしで全区間
        }

        for length in AutoEditEngine.fixedClipLengths {
            if length <= remaining {
                return length
            }
        }
        return remaining
    }

    /// ドキュメントタイトル（"Highlight " + 短い日時。シンプル方針）
    private static func makeTitle() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "Highlight " + formatter.string(from: Date())
    }
}
