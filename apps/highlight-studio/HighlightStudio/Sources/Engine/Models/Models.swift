import Foundation

// MARK: - 基本列挙型（design.md §5 型契約）

/// 解析状態。Codable 合成（Swift 5.5+ の enum associated value 対応）で保存可。
enum AnalysisState: Codable, Hashable, Sendable {
    case pending, running, done, failed(String)
}

/// 書き出し解像度。
enum ExportResolution: String, Codable, CaseIterable, Sendable {
    case original   // 元の解像度（縦辺を最大 2160 に制限＝4K上限、5.3KはFHD選択を推奨する旨UIで注記）
    case fullHD     // 1920x1080（縦動画は 1080x1920）
}

/// クリップ先頭のトランジション種別。
enum TransitionKind: String, Codable, CaseIterable, Sendable {
    case none
    case crossDissolve
}

/// ハイライト候補の出所。
enum CandidateSource: String, Codable, Sendable {
    case local        // アプリ内解析
    case externalAI   // JSON から読み込み
}

// MARK: - 媒体（design.md §5 型契約）

/// 取り込み済み動画 1 本分のメタデータ。
struct MediaItem: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var sourceURL: URL          // 元動画の絶対パス（書き出し時に使用）
    var proxyURL: URL?          // プロキシの絶対パス（生成後）
    var fileName: String
    var duration: Double        // 秒
    var displayWidth: Int       // 元の横幅
    var displayHeight: Int      // 元の縦幅
    var frameRate: Double
    var hasAudio: Bool
    var analysisState: AnalysisState
    var addedAt: Date
    /// プレビュー／解析に使うべき URL（プロキシがあればプロキシ）
    var analysisURL: URL { proxyURL ?? sourceURL }
}

// MARK: - ハイライト候補（design.md §5 型契約）

/// 解析（ローカル／外部 AI）で抽出された候補区間。
struct HighlightCandidate: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let mediaID: UUID
    var start: Double           // 元動画内の開始秒
    var end: Double             // 元動画内の終了秒
    var score: Double           // 0.0〜1.0 総合
    var motionScore: Double     // 0.0〜1.0
    var faceScore: Double       // 0.0〜1.0（顔なし0）
    var audioScore: Double      // 0.0〜1.0（音声なし0）
    var sharpnessScore: Double  // 0.0〜1.0
    var reasons: [String]       // 人間可読（日本語）例: "動きが大きい", "顔が映っている"
    var label: String?          // 候補区間の見出し（タイトル案）
    var source: CandidateSource
    var duration: Double { max(0, end - start) }
}

// MARK: - ビート（design.md §5 型契約）

/// 音楽解析（ビート検出）の結果。
struct BeatInfo: Codable, Hashable, Sendable {
    var bpm: Double             // 推定テンポ
    var beats: [Double]         // 拍位置（曲頭からの秒）
    var sourceName: String?     // 曲ファイル名
    var duration: Double?       // 曲長（秒）
}
