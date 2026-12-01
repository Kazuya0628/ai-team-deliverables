import Foundation

// MARK: - タイムライン（design.md §5 型契約）

/// タイムライン上のクリップ 1 個分。
struct TimelineClip: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let mediaID: UUID
    var sourceIn: Double        // 元（またはプロキシ）動画内 in 秒
    var sourceOut: Double       // out 秒（sourceOut > sourceIn）
    var transitionIn: TransitionKind = .none   // 直前クリップとの接続
    var titleText: String?      // このクリップに重ねるテロップ（nil可）
    var timelineStart: Double   // 編集後タイムライン上の開始秒（自動計算・保持値）
    var duration: Double { max(0, sourceOut - sourceIn) }
}

/// 編集セッション全体のドキュメント。
struct TimelineDocument: Codable, Hashable, Sendable {
    var title: String
    var clips: [TimelineClip]
    var musicURL: URL?
    var beats: [Double]         // 音楽の拍位置（ musicURL が nil なら空）
    var bpm: Double?
    var targetDuration: Double  // 目標尺（秒）
    var resolution: ExportResolution
    var createdAt: Date
    /// タイムライン全長（最終クリップ終端）
    var totalDuration: Double { clips.last.map { $0.timelineStart + $0.duration } ?? 0 }
}

// MARK: - 共用ヘルパー

/// タイムライン再計算の共用ヘルパー（UI・自動編集・CompositionBuilder から使う）
enum TimelineMath {

    /// クロスディゾルブ時のオーバーラップ秒
    static func overlap(after clip: TimelineClip) -> Double {
        if clip.transitionIn == .crossDissolve {
            return 0.5
        }
        return 0
    }

    /// clips の timelineStart を先頭から再計算して返す（入力配列は変更しない）
    static func relayout(_ clips: [TimelineClip]) -> [TimelineClip] {
        if clips.isEmpty {
            return []
        }

        var result: [TimelineClip] = []
        result.reserveCapacity(clips.count)

        // 先頭は timelineStart = 0
        var previous: TimelineClip = clips[0]
        previous.timelineStart = 0
        result.append(previous)

        if clips.count > 1 {
            for index in 1..<clips.count {
                let rawOverlap: Double = overlap(after: previous)
                // 極端に短いクリップでの逆転防止のため、双方の半長でクランプ
                let maxAllowed: Double = min(previous.duration * 0.5, clips[index].duration * 0.5)
                let clampedOverlap: Double = min(rawOverlap, maxAllowed)

                var current: TimelineClip = clips[index]
                current.timelineStart = previous.timelineStart + previous.duration - clampedOverlap
                result.append(current)
                previous = current
            }
        }

        return result
    }
}
