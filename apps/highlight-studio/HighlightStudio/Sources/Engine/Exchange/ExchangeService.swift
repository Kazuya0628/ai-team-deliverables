import Foundation

// MARK: - AI 連携 JSON のスキーマ型（design.md §6・§7.8 スキーマ v1）

/// "media" 配列の要素。id は UUID 文字列（外部 AI が壊した文字列でも全体を落とさないよう String で受ける）。
struct ExchangeMedia: Codable, Sendable {
    var id: String
    var fileName: String
    var path: String
    var duration: Double
    var width: Int
    var height: Int
}

/// "scores" 辞書。外部 AI が一部キーだけ書くケースに備え全項目 Optional（読み込み後に score で補完する）。
struct ExchangeScores: Codable, Sendable {
    var motion: Double?
    var face: Double?
    var audio: Double?
    var sharpness: Double?
}

/// "highlights" 配列の要素。
struct ExchangeHighlight: Codable, Sendable {
    var mediaId: String
    var start: Double
    var end: Double
    var score: Double
    var scores: ExchangeScores?
    var reasons: [String]?
    var label: String?
    var source: String
}

/// "music" オブジェクト。
struct ExchangeMusic: Codable, Sendable {
    var fileName: String?
    var path: String?
    var bpm: Double
    var beats: [Double]
}

/// "meta" オブジェクト（外部 AI が note に自由追記してよい）。
struct ExchangeMeta: Codable, Sendable {
    var app: String
    var note: String
}

/// AI 連携 JSON 全体。
/// media / highlights は無いファイル（beats のみ等）でも読めるよう init(from:) で既定値を補う。
/// encode(to:) は合成実装を使う（nil の music / meta はキーごと省略される）。
struct ExchangeDocument: Codable, Sendable {
    var version: Int                    // 1
    var createdAt: Date                 // ISO8601 文字列で encode
    var media: [ExchangeMedia]
    var highlights: [ExchangeHighlight]
    var music: ExchangeMusic?
    var meta: ExchangeMeta?

    enum CodingKeys: String, CodingKey {
        case version
        case createdAt
        case media
        case highlights
        case music
        case meta
    }
}

extension ExchangeDocument {
    /// 欠損フィールドに耐えるデコーダ（version / media / highlights / createdAt は補完、JSON 文法エラーのみ throw に寄せる）。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        media = try container.decodeIfPresent([ExchangeMedia].self, forKey: .media) ?? []
        highlights = try container.decodeIfPresent([ExchangeHighlight].self, forKey: .highlights) ?? []
        music = try container.decodeIfPresent(ExchangeMusic.self, forKey: .music)
        meta = try container.decodeIfPresent(ExchangeMeta.self, forKey: .meta)
    }
}

// MARK: - サービス本体

/// ハイライト候補・ビートを外部 AI（はやちゃん）と受け渡す JSON の入出力（design.md §6・§7.8）。
final class ExchangeService: Sendable {

    /// 候補＋媒体＋ビートをスキーマ v1 の JSON ファイルへ書き出す。
    /// candidates が空でも（beats のみの書き出し）自然に動く。
    func writeJSON(candidates: [HighlightCandidate], media: [MediaItem],
                   beats: BeatInfo?, to url: URL) throws {
        var exchangeMedia: [ExchangeMedia] = []
        for item in media {
            exchangeMedia.append(ExchangeMedia(
                id: item.id.uuidString,
                fileName: item.fileName,
                path: item.sourceURL.path,
                duration: item.duration,
                width: item.displayWidth,
                height: item.displayHeight
            ))
        }

        var exchangeHighlights: [ExchangeHighlight] = []
        for candidate in candidates {
            exchangeHighlights.append(ExchangeHighlight(
                mediaId: candidate.mediaID.uuidString,
                start: candidate.start,
                end: candidate.end,
                score: ExchangeService.clamp01(candidate.score),
                scores: ExchangeScores(
                    motion: ExchangeService.clamp01(candidate.motionScore),
                    face: ExchangeService.clamp01(candidate.faceScore),
                    audio: ExchangeService.clamp01(candidate.audioScore),
                    sharpness: ExchangeService.clamp01(candidate.sharpnessScore)
                ),
                reasons: candidate.reasons,
                label: candidate.label,
                source: candidate.source.rawValue
            ))
        }

        // bpm が有効で拍が 1 個以上あるときだけ music を書く
        var exchangeMusic: ExchangeMusic? = nil
        if let beatInfo = beats {
            let bpmIsValid: Bool = beatInfo.bpm.isFinite && beatInfo.bpm > 0
            let filteredBeats: [Double] = beatInfo.beats.filter { $0.isFinite && $0 >= 0 }
            if bpmIsValid && !filteredBeats.isEmpty {
                exchangeMusic = ExchangeMusic(
                    fileName: beatInfo.sourceName,
                    path: nil,
                    bpm: beatInfo.bpm,
                    beats: filteredBeats
                )
            }
        }

        let document = ExchangeDocument(
            version: 1,
            createdAt: Date(),
            media: exchangeMedia,
            highlights: exchangeHighlights,
            music: exchangeMusic,
            meta: ExchangeMeta(app: "highlight-studio", note: "")
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        try data.write(to: url, options: .atomic)
    }

    /// 読み込み。source は常に .externalAI へ正規化し、mediaId が取り込み済み媒体と一致しない
    /// highlight は warnings に入れて除外する。JSON 文法エラーのみ throw する。
    func readJSON(from url: URL, knownMedia: [MediaItem])
        throws -> (candidates: [HighlightCandidate], beats: BeatInfo?, warnings: [String]) {

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ExchangeError.fileUnreadable(url.path, error.localizedDescription)
        }

        let decoder = JSONDecoder()
        // 日付: ISO8601 秒精度 → 小数秒あり → どちらも失敗なら throw（外部 AI の小数秒付きに耐える）
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let dateString = try container.decode(String.self)

            let plainFormatter = ISO8601DateFormatter()
            plainFormatter.formatOptions = [.withInternetDateTime]
            if let parsedDate = plainFormatter.date(from: dateString) {
                return parsedDate
            }
            let fractionalFormatter = ISO8601DateFormatter()
            fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let parsedDate = fractionalFormatter.date(from: dateString) {
                return parsedDate
            }
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath,
                debugDescription: "ISO8601 形式の日付を解釈できませんでした: \(dateString)"
            ))
        }

        let document: ExchangeDocument
        do {
            document = try decoder.decode(ExchangeDocument.self, from: data)
        } catch {
            throw ExchangeError.invalidJSON(url.path, error.localizedDescription)
        }

        var warnings: [String] = []

        // (7) version が 1 以外でも読み込みを試みる
        if document.version != 1 {
            warnings.append("不明なバージョンのファイルです（version: \(document.version)）。読み込みを試みます")
        }

        // 既知媒体の id 集合
        var knownIDs: Set<UUID> = []
        for item in knownMedia {
            knownIDs.insert(item.id)
        }

        var resultCandidates: [HighlightCandidate] = []
        for rawHighlight in document.highlights {
            // (6) mediaId が UUID 文字列としてパースできなければ除外
            guard let mediaUUID: UUID = UUID(uuidString: rawHighlight.mediaId) else {
                warnings.append("mediaId が UUID として解釈できないため除外: \(rawHighlight.mediaId)")
                continue
            }
            // (2) mediaId が取り込み済み媒体に無い場合は除外
            guard knownIDs.contains(mediaUUID) else {
                warnings.append("不明な mediaId を除外: \(rawHighlight.mediaId)")
                continue
            }

            // (3) end < start は入れ替えて warning
            var startValue: Double = max(0, rawHighlight.start)
            var endValue: Double = max(0, rawHighlight.end)
            if endValue < startValue {
                warnings.append("end < start だったため入れ替えて読み込みました: mediaId=\(rawHighlight.mediaId), start=\(startValue), end=\(endValue)")
                let swapped: Double = startValue
                startValue = endValue
                endValue = swapped
            }

            // (4) score を 0...1 にクランプ
            let scoreValue: Double = ExchangeService.clamp01(rawHighlight.score)
            // (5) scores 辞書が無い / 一部欠けは score で補完
            let rawScores: ExchangeScores? = rawHighlight.scores
            let motionValue: Double = ExchangeService.clamp01(rawScores?.motion ?? scoreValue)
            let faceValue: Double = ExchangeService.clamp01(rawScores?.face ?? scoreValue)
            let audioValue: Double = ExchangeService.clamp01(rawScores?.audio ?? scoreValue)
            let sharpnessValue: Double = ExchangeService.clamp01(rawScores?.sharpness ?? scoreValue)
            let reasonsValue: [String] = rawHighlight.reasons ?? []

            // (1) source は常に .externalAI へ正規化
            let candidate = HighlightCandidate(
                id: UUID(),
                mediaID: mediaUUID,
                start: startValue,
                end: endValue,
                score: scoreValue,
                motionScore: motionValue,
                faceScore: faceValue,
                audioScore: audioValue,
                sharpnessScore: sharpnessValue,
                reasons: reasonsValue,
                label: rawHighlight.label,
                source: .externalAI
            )
            resultCandidates.append(candidate)
        }

        // beats のみのファイル（highlights 空・music のみ）も許容
        var resultBeats: BeatInfo? = nil
        if let music = document.music {
            let filteredBeats: [Double] = music.beats.filter { $0.isFinite && $0 >= 0 }
            resultBeats = BeatInfo(
                bpm: music.bpm,
                beats: filteredBeats,
                sourceName: music.fileName,
                duration: nil
            )
        }

        return (candidates: resultCandidates, beats: resultBeats, warnings: warnings)
    }

    // MARK: プライベートヘルパー

    /// 0...1 へのクランプ（非有限は 0 扱い）。
    private static func clamp01(_ value: Double) -> Double {
        if !value.isFinite {
            return 0
        }
        if value < 0 {
            return 0
        }
        if value > 1 {
            return 1
        }
        return value
    }
}

/// ExchangeService 内部エラー（UI にそのまま出せる日本語メッセージ）。
private enum ExchangeError: LocalizedError {
    case fileUnreadable(String, String)
    case invalidJSON(String, String)

    var errorDescription: String? {
        switch self {
        case .fileUnreadable(let path, let detail):
            return "AI連携ファイルを読み込めませんでした: \(path)（\(detail)）"
        case .invalidJSON(let path, let detail):
            return "AI連携ファイルのJSON解析に失敗しました: \(path)（\(detail)）"
        }
    }
}
