# highlight-studio 設計書

GoPro Quik スタジオ風 自動ハイライト編集アプリ（macOS ネイティブ）
バージョン: 0.1.0（フェーズ1）
作成日: 2026-12-01

> 本書は実装の「契約」である。builder 間で型名・シグネチャを勝手に変えないこと。
> 変更が必要になったら design.md を更新してから実装する。

---

## 1. 目標とスコープ

### フェーズ1（本タスクで作るもの）

| # | 機能 | 内容 |
|---|------|------|
| 1 | 動画取り込み | GoPro の 4K/5.3K MP4 をドラッグ＆ドロップ／ファイル選択で取り込み、メタデータ取得 |
| 2 | プロキシ生成 | 720p H.264 のプロキシを自動生成（Application Support 配下に管理）。プレビュー・解析はプロキシ、書き出しは元ファイル |
| 3 | ハイライト自動抽出 | シーン分割（フレーム間差分）＋スコアリング（動き・顔・音声盛り上がり・鮮明さ）で候補区間を提示 |
| 4 | AI 連携 | 候補区間＋スコア＋理由を JSON で入出力。外部 AI（はやちゃん）の解析結果を読み込み・併用できる |
| 5 | 音楽取り込み＋ビート検出 | ユーザー指定の曲ファイルから vDSP で拍位置・BPM を検出 |
| 6 | 自動編集 | ハイライト区間を拍に同期させてタイムラインへ自動配置。クロスディゾルブ＋オープニングタイトル |
| 7 | 手動調整 | タイムライン上で区間のトリミング（in/out 調整）・並べ替え |
| 8 | 書き出し | MP4 (H.264/HEVC)、解像度は元サイズ or FHD。VideoToolbox 経由のハードウェアエンコード |

### フェーズ2（未実装・将来）

- マルチトラック編集（PIP、テキストの自由配置）
- キーフレームアニメーション、速度変更（スローモーション）
- 波形表示つきミュージック編集、オーディオフェード
- Metal シェーダによるカラーグレーディング／エフェクト
- プロジェクトファイルの保存／復元（フェーズ1はセッション内のみ）

### 非スコープ

- 音楽ライブラリ（ユーザーが用意したファイルのみを扱う）
- Windows / iOS 対応

---

## 2. 動作環境・基盤

- 対象: Apple Silicon M4 の Mac（macOS 14 Sonoma 以降、できれば 15）
- 最低デプロイターゲット: **macOS 14.0**
- 言語: **Swift 5 言語モード**（Swift 6 の Strict Concurrency は使わない。tools-version 5.9）
- UI: SwiftUI（App ライフサイクル）
- メディア: AVFoundation（AVAssetReader / AVAssetExportSession / AVComposition / AVPlayer）
- GPU: Metal ＋ CoreImage（カスタムビデオコンポジタでトランジション・テロップ合成）
- ML: Vision（顔検出・顕著性）
- 信号処理: Accelerate / vDSP（FFT・自己相関・RMS）
- エンコード: AVAssetExportSession のプリセット経由（内部で VideoToolbox ハードウェアエンコーダが使われる）

---

## 3. ディレクトリ構造

```
apps/highlight-studio/
├── README.md                  … ビルド手順書（Mac mini 用）
├── SUMMARY.md                 … 実行サマリ（最後に作成）
├── docs/
│   ├── research.md            … researcher の技術検証
│   └── design.md              … 本書
└── HighlightStudio/           … Swift プロジェクト一式
    ├── Package.swift          … SwiftPM（swift build / Xcode で直接開ける）
    ├── project.yml            … XcodeGen 用（任意ツール。なくてもビルド可）
    ├── HighlightStudio.xcodeproj/ … Xcode プロジェクト（未生成。初回に Mac 側で `python3 tools/gen_xcodeproj.py` を実行して生成。再生成可）
    ├── .gitignore
    ├── Info.plist             … .app バンドル化作成用
    ├── scripts/
    │   ├── make_app_bundle.sh … swift build の成果物を HighlightStudio.app に梱包
    │   └── verify.sh          … swift build だけ回す検証用
    ├── tools/
    │   └── gen_xcodeproj.py   … ソース一覧から pbxproj を生成（python3、Mac/Linux 両方で動く）
    └── Sources/               … アプリ本体（1ターゲット）
        ├── App/               … @main, AppState, 画面遷移
        ├── Views/             … SwiftUI 画面部品
        ├── Player/            … プレビュー再生（AVPlayer ラッパ）
        └── Engine/            … 編集エンジン（UI 非依存）
            ├── Models/        … データモデル（契約は §5）
            ├── Import/        … 取り込み・プロキシ
            ├── Analysis/      … シーン分割・スコアリング（Vision）
            ├── Audio/         … ビート検出（vDSP）
            ├── Timeline/      … 自動編集・CompositionBuilder
            ├── Compositor/    … カスタムビデオコンポジタ（Metal/CoreImage）
            ├── Export/        … 書き出し
            └── Exchange/      … JSON 入出力（AI 連携）
```

---

## 4. データフロー（全体像）

```
[GoPro MP4] ─取り込み→ MediaItem ─プロキシ生成→ 720p proxy (Application Support)
                    │
                    ├─解析（プロキシを使用）→ [HighlightCandidate] … スコア＋理由
                    │        ↑ 外部AIのJSONを読んで追加/差し替え可能
[音楽ファイル] ─解析→ BeatInfo { bpm, beats[] }
                    │
                    ▼
            AutoEditEngine → TimelineDocument（クリップ列＋ビート同期＋トランジション）
                    │                    └ 手動調整（トリミング・並べ替え）
                    ▼
        CompositionBuilder → AVComposition + AVVideoComposition + AVAudioMix
            ├ プレビュー: AVPlayer（プロキシ媒体）
            └ 書き出し: AVAssetExportSession（元媒体、H.264/HEVC、FHD or 元サイズ）
```

---

## 5. 型契約（Engine/Models/Models.swift + Timeline/Document.swift）

**このセクションのシグネチャを変更してはならない。UI と Engine の結合部である。**

```swift
// MARK: 基本列挙型

enum AnalysisState: Codable, Hashable, Sendable {
    case pending, running, done, failed(String)
}

enum ExportResolution: String, Codable, CaseIterable, Sendable {
    case original   // 元の解像度（縦辺を最大 2160 に制限＝4K上限、5.3KはFHD選択を推奨する旨UIで注記）
    case fullHD     // 1920x1080（縦動画は 1080x1920）
}

enum TransitionKind: String, Codable, CaseIterable, Sendable {
    case none
    case crossDissolve
}

enum CandidateSource: String, Codable, Sendable {
    case local        // アプリ内解析
    case externalAI   // JSON から読み込み
}

// MARK: 媒体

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

// MARK: ハイライト候補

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

// MARK: ビート

struct BeatInfo: Codable, Hashable, Sendable {
    var bpm: Double             // 推定テンポ
    var beats: [Double]         // 拍位置（曲頭からの秒）
    var sourceName: String?     // 曲ファイル名
    var duration: Double?       // 曲長（秒）
}

// MARK: タイムライン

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
```

---

## 6. Engine サービス契約

```swift
// Import/ImportService.swift
final class ImportService: Sendable {
    /// URL からメタデータを取得し MediaItem を作る。async load API を使う。
    func probeVideo(at url: URL) async throws -> MediaItem
}

// Import/ProxyService.swift
final class ProxyService: Sendable {
    /// 720p 相当の H.264 プロキシを生成して返す。既存があればスキップ。
    func makeProxy(for item: MediaItem) async throws -> URL
    /// プロキシ保存ルート: ~/Library/Application Support/HighlightStudio/Proxies/
    static func proxyDirectory() -> URL
    /// プロキシファイル名: <元ファイル名(拡張子除く)>_<size>_<mtimeHash>.mp4
    static func proxyFileName(for sourceURL: URL) -> String
}

// Analysis/AnalysisEngine.swift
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
final class AnalysisEngine: Sendable {
    /// シーン分割→区間スコアリング→候補（score 降順）を返す。
    /// 内部: プロキシから AVAssetReader サンプリング → 差分でカット検出 →
    ///       区間ごとに motion/face/sharpness/audio を集計 → 正規化・重み付け。
    func analyze(media: MediaItem, options: AnalysisOptions,
                 progress: @escaping @Sendable (Double) -> Void) async throws -> [HighlightCandidate]
}

// Audio/AudioAnalysisService.swift
final class AudioAnalysisService: Sendable {
    /// AVAudioFile → Float32 PCM → vDSP STFT → spectral flux → 自己相関で BPM → 拍グリッド。
    func analyzeMusic(at url: URL) async throws -> BeatInfo
}

// Timeline/AutoEditEngine.swift
final class AutoEditEngine: Sendable {
    struct Options: Sendable {
        var targetDuration: Double = 45      // 目標尺秒
        var minClipBeats: Int = 8            // 1クリップ最短拍数
        var maxClipBeats: Int = 16           // 1クリップ最長拍数
        var snapToBeats: Bool = true         // 拍へのスナップ
        var sortByScore: Bool = true         // true: score順, false: 時系列
        var addTransitions: Bool = true      // 16拍でなく 拍境界＋0.5s オーバーラップでディゾルブ
        var openingTitle: String? = nil      // 冒頭タイトル（最初のクリップの titleText へ）
    }
    /// 候補＋ビートからタイムラインを自動生成。候補が拍より少ない間は繰り返し使用しない（枯渇時は長めクリップで埋める）。
    func build(candidates: [HighlightCandidate], media: [MediaItem],
               beats: BeatInfo?, musicURL: URL?, options: Options) -> TimelineDocument
}

// Timeline/CompositionBuilder.swift
struct CompositionResult: Sendable {
    let composition: AVComposition          // 映像+音声トラック
    let videoComposition: AVVideoComposition // カスタムコンポジタ指定（トランジション/テロップ）
    let audioMix: AVAudioMix?               // 音楽ミックス
}
final class CompositionBuilder: Sendable {
    /// useProxies=true ならプレビュー用（プロキシ媒体）、false なら書き出し用（元媒体）。
    func makeComposition(document: TimelineDocument, media: [MediaItem],
                         useProxies: Bool) throws -> CompositionResult
}

// Compositor/HighlightCompositor.swift
/// AVVideoCompositing 実装。オーバーラップ区間で CIDissolveTransition、
/// titleText があるクリップへ NSAttributedString→CIImage を重畳。Metal/CoreImage で処理。
final class HighlightCompositor: NSObject, AVVideoCompositing { /* AVVideoCompositing プロトコル通り */ }

// Export/ExportService.swift
final class ExportService: Sendable {
    /// 元媒体＋指定解像度で MP4 書き出し。プリセットは resolution と縦横比から選定。
    /// H.264/HEVC の切り替えは ExportCodec。fileType .mp4。
    enum Codec: String, CaseIterable, Sendable { case h264, hevc }
    func export(document: TimelineDocument, media: [MediaItem], codec: Codec,
                to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws
}

// Exchange/ExchangeService.swift  — AI 連携（JSON 入出力）
struct ExchangeDocument: Codable, Sendable {
    var version: Int                    // 1
    var createdAt: Date                 // ISO8601 文字列で encode
    var media: [ExchangeMedia]          // id, fileName, path, duration, width, height
    var highlights: [ExchangeHighlight] // mediaId, start, end, score, scores{...}, reasons[], label?, source
    var music: ExchangeMusic?           // fileName, path?, bpm, beats[]
    var meta: ExchangeMeta?             // アプリ名, 備考（自由記述。外部AIが追記してよい）
}
final class ExchangeService: Sendable {
    func writeJSON(candidates: [HighlightCandidate], media: [MediaItem],
                   beats: BeatInfo?, to url: URL) throws
    /// 読み込み。source は .externalAI に正規化。mediaID が取り込み済み媒体と一致しない
    /// highlight は warnings に入れて除外する。
    func readJSON(from url: URL, knownMedia: [MediaItem])
        throws -> (candidates: [HighlightCandidate], beats: BeatInfo?, warnings: [String])
}
```

---

## 7. 各モジュール設計メモ

### 7.1 Import/ImportService

- `AVURLAsset(url:)` → `asset.load(.duration)`, `.load(.tracks)`。トラックから `.video` の `naturalSize`（load(.naturalSize)）と `nominalFrameRate`（load(.nominalFrameRate)）、音声トラックの有無を取る。**同期プロパティ（.duration 等）は使わない**（非推奨）。
- 回転（GoPro の縦動画）は `preferredTransform` を load して displaySize を計算。

### 7.2 Import/ProxyService

- `AVAssetExportSession(asset:presetName:)` ＋ `AVAssetExportPreset1280x720`。`outputFileType = .mp4`。
- 縦動画はプリセット側で回転後の 720x1280 になる（研究結果に従う）。
- 生成先は `ProxyService.proxyDirectory()`。同一名＋同一サイズ＋同一 mtime なら生成済みとみなして再利用。
- エクスポートは `exportAsynchronously` を withCheckedThrowingContinue で async 化。

### 7.3 Analysis/AnalysisEngine

**シーン分割**
1. `AVAssetReader` + `AVAssetReaderTrackOutput`（pixelFormat `kCVPixelFormatType_32BGRA`）でプロキシを順次読み、`sampleFPS` に間引く。
2. 各フレームを 64x36（アスペクトにより 36x64）の輝度グリッドへ縮小（CPU で vDSP または 単純平均）。
3. 前フレームとのグリッド差分の総和 → 時系列差分信号。
4. 差分信号の中央値＋MAD から適応しきい値（中央値×係数）を超えた点をカット候補。`minSegment` 未満の細かい分割は統合。

**区間スコアリング**
- motion: 区間内差分信号の正規化平均（最大値基準）。
- sharpness: 区間内フレームの輝度グリッドに 3x3 ラプラシアン → 分散（vDSP）。シャープほど大。
- face: `VNDetectFaceRectanglesRequest` を `faceFPS` でサンプリング実行（VNImageRequestHandler(cvPixelBuffer:)）。区間内の「顔ありフレーム率」と「顔面積比の最大」の合成。※Vision は別スレッドで可。
- audio: 元動画から `AVAssetExportPresetAppleM4A` で音声を m4a 一時ファイルへ抽出（音声なし媒体はスキップ）→ `AVAudioFile` で Float32 PCM 読み → vDSP RMS エンベロープ → 区間平均を全体最大で正規化。（AVAssetReader の CMAudioSampleBuffer 直読みはフェーズ2）
- 総合: 重み付き和 → 0〜1 に min-max 正規化（全体で1本）し、reasons を生成:
  - motion >= 0.5 →「動きが大きい」
  - face >= 0.5 →「顔が映っている」
  - audio >= 0.5 →「音声の盛り上がり」
  - sharpness >= 0.5 →「鮮明でブレが少ない」
  - どれも →「比較的静かなシーン」

### 7.4 Audio/AudioAnalysisService（ビート検出）

1. `AVAudioFile(forReading:)` → `processingFormat`（Float32）で全サンプル read（長尺曲はメモリ注意。5分×48kHz×2ch Float32 ≈ 92MB、許容）。
2. モノラルへ平均（vDSP）。
3. STFT: 窓 1024・ホップ 512・ハニング窓（**ハニング窓は自前計算**）。FFT は **古典 C API**（`vDSP_create_fftsetup` / `vDSP_fft_zrip` / `vDSP_ctoz`）を使用。`vDSP.FFT` / `vDSP.DFT` の Swift ラッパはシグネチャ未確認につき**不使用**。
4. スペクトル束（spectral flux）: 隣接フレームの振幅スペクトル差分の正側のみを和。
5. オンセット強度エンベロープを平滑化（移動平均）しピーク検出。
6. BPM: エンベロープの自己相関（vDSP vDSP_acov 或いは FFT で畳み込み）を 60〜180 BPM に対応するラグ範囲で計算し最大値 → BPM。
7. 拍グリッド: BPM から拍間隔 Δ を決め、オンセット強度が最も強くなる位相 φ を 0〜Δ で探索（1ms 刻み）→ `beats = [φ, φ+Δ, ...]`。
8. ただし計算失敗時（静音・極端なテンポ）は 120 BPM でグリッドを張る（未確認挙動のフォールバック）。

### 7.5 Timeline/AutoEditEngine（拍同期の考え方）

- クリップ長は拍数単位: `minClipBeats`〜`maxClipBeats` の範囲で候補区間に収まる最大拍数を選ぶ。
- ビートなし（曲未指定）の場合: クリップ長は 2〜6 秒の偶数刻みで均し、オーバーラップ 0.5 秒。
- 配置: `timelineStart` を前クリップ終端 - オーバーラップ（transitionIn == .crossDissolve の場合 0.5s）に置く。
- 並び順: `sortByScore`（スコア高い順）または時系列。ターゲット尺に達したら打ち切り。候補が足りない場合は上位候補の別シーン部分（区間の後半など）を再利用。
- 冒頭クリップへ `openingTitle` を設定。
- 終端: 音楽が指定されていれば音楽の長さに合わせ、最後のクリップは fade アウト相当に短縮（フェーズ1は単に打ち切りでよい）。

### 7.6 Compositor/HighlightCompositor

- `AVVideoCompositing` を実装（`sourcePixelBufferAttributes` / `requiredPixelBufferAttributesForRenderContext` は 32BGRA + 420YpCbCr8 を指定）。
- `startRequest(_:)` で instruction の重なっているトラックフレームを取得 → `CIContext.render`（Metal device 共有）で出力。
- トランジション: `AVMutableVideoCompositionInstruction` で区間をオーバーラップさせ、コンポジタ内で 2 フレームを `CIDissolveTransition`。
- テロップ: `NSAttributedString` を `NSImage`/CGContext 描画 → CIImage に変換 → 下 1/4 中央に影つきで合成。白文字＋黒縁。フォントはシステム 60pt 相当を動画幅にスケール。
- CIContext は `CIContext(mtlDevice:)` を 1 個だけ生成して使い回す（パフォーマンス）。

### 7.7 Export/ExportService

- `CompositionBuilder` を `useProxies: false` で呼び、`AVAssetExportSession(asset: presetName:)` に `videoComposition` / `audioMix` を設定（カスタム videoComposition との併用は可能＝確定。出力サイズは videoComposition.renderSize で決まるため、**縦動画対応も含め renderSize を自前計算して設定する**）。
- `session.progress`（Float、0〜1）を 100ms 置きにポーリングして `progress` へ通知。書き出し完了待ちは `exportAsynchronously` ＋ `withCheckedThrowingContinue` の旧 API（新 export API は未確認につき不使用）。
- プリセット選定:
  - fullHD → `AVAssetExportPreset1920x1080`（縦動画は `AVAssetExportPresetHeHighestQuality` からの size 指定が不可のため、プリセット1080＋縦はそのまま高さ優先で扱う。詳細は research.md の調査に従う）
  - original + codec == .hevc → `AVAssetExportPresetHEVCBestQuality`（4K 上限の注記）
  - original + codec == .h264 → `AVAssetExportPresetHighestQuality`
- `outputFileType = .mp4`。進捗は 100ms 置きにポーリングで `progress` に通知。
- 書き出し先が既存なら上書き。`.mov` でなく `.mp4` を必ず指定。

### 7.8 Exchange/ExchangeService（AI 連携スキーマ v1）

```json
{
  "version": 1,
  "createdAt": "2026-12-01T09:00:00Z",
  "media": [
    { "id": "UUID", "fileName": "GX010042.MP4", "path": "/Volumes/SD/GX010042.MP4",
      "duration": 123.4, "width": 3840, "height": 2160 }
  ],
  "highlights": [
    { "mediaId": "UUID", "start": 12.0, "end": 21.5, "score": 0.87,
      "scores": { "motion": 0.9, "face": 0.7, "audio": 0.6, "sharpness": 0.8 },
      "reasons": ["動きが大きい", "顔が映っている"],
      "label": "ジャンプの着地", "source": "externalAI" }
  ],
  "music": { "fileName": "theme.mp3", "path": "/Users/xx/Music/theme.mp3", "bpm": 128.0, "beats": [0.12, 0.59, ...] },
  "meta": { "app": "highlight-studio", "note": "" }
}
```

- `scores` が無い場合のフォールバック: score のみで motion=face=audio=sharpness=score とする。
- 読み込み時に `mediaId` が不明 → warnings に追加して除外（クラッシュさせない）。
- beats だけの入出力（ハイライト空・music のみ）も許容。

### 7.9 Player（プレビュー）

- `PlayerController: ObservableObject` が `AVPlayer` を保持。
- ドキュメント変更時に `CompositionBuilder.makeComposition(useProxies: true)` で `AVPlayerItem` を作り直し。
- `PreviewPlayerView: NSViewRepresentable` で `AVPlayerLayer` を持つ NSView を SwiftUI に貼る（videoGravity resizeAspect）。
- 再生ヘッド表示、再生/一時停止、拍位置に沿ったルーラ表示は Views/TimelineView 側。

---

## 8. UI 設計（SwiftUI）

1画面構成（NavigationSplitView）:

```
┌─ Sidebar ─────────┬─ Detail ──────────────────────────────┐
│ [動画を追加]      │  PreviewPlayerView（AVPlayerLayer）    │
│ [曲を追加]        │  再生/停止/位置スライダ                 │
│ ─────────────     │  ───────────────────────────────────  │
│ メディア一覧      │  TimelineView                          │
│  (解析状態表示)   │   ルーラ（秒 or 拍）＋クリップ列         │
│ 音楽情報          │   クリップ選択→トリミングハンドル        │
│ ─────────────     │  ───────────────────────────────────  │
│ [解析実行]        │  HighlightsListView（候補とスコア）     │
│ [自動編集]        │  （チェックで自動編集の採用対象にする）  │
│ [AI連携… ]        │  ───────────────────────────────────  │
│ [書き出し…]       │  進捗表示（解析/プロキシ/書き出し）      │
└───────────────────┴───────────────────────────────────────┘
```

- `AppState: ObservableObject` が UI と Engine の全接続を持つ（UI は Engine を直接 import してよいが、状態は AppState 経由）。
- シート: 解析設定（オプション）、AI 連携（JSON 書き出し/読み込み）、書き出し（コーデック・解像度・保存先）。
- トリミング操作: クリップ両端のハンドルドラッグで `sourceIn/sourceOut` を変更（最小 0.5 秒）。
- キーボード: Space 再生/停止、Delete 選択クリップ削除（可能なら）。
- アクセシビリティ最低限: ボタンに label。

---

## 9. ビルド構成（3経路）

1. **生成した Xcode プロジェクト**（推奨）: 初回に `python3 tools/gen_xcodeproj.py` を実行して `HighlightStudio.xcodeproj` を生成（再生成可）→ 生成された `HighlightStudio.xcodeproj` をダブルクリック → Xcode 15 以降で ⌘R。
2. **SwiftPM**: `swift build -c release` → `scripts/make_app_bundle.sh` で `build/HighlightStudio.app` を作成。Xcode なし（Command Line Tools のみ）でも可。`open Package.swift` で Xcode からも開ける。
3. **XcodeGen**: `project.yml` があり XcodeGen があれば `xcodegen` で生成可（任意）。

共通設定:
- SWIFT_VERSION = 5.0（言語モード5。Swift 6 Strict Concurrency を回避）
- MACOSX_DEPLOYMENT_TARGET = 14.0
- 署名: アドホック（`CODE_SIGN_IDENTITY = "-"`）。TestFlight/App Store 配布は非対象。
- バンドルID: `com.aiteam.highlightstudio`

---

## 10. 実装上の安全策（Linux でコンパイル検証できないため）

- 新しめの API・曖昧な API は使わない。async load（`load(.duration)`）は macOS 12+ で安定。
- `vDSP.FFT` / `vDSP.DFT` / `vDSP.convolve` / `vDSP.window` 等の Swift ラッパ（新しめ・シグネチャ未確認）は**不使用**。FFT は古典 C API（`vDSP_create_fftsetup` 系）、分散は `meanSquare - mean²`、RMS は `sqrt(sumsq/n)`、ハニング窓は自前ループで自作する。確実どころ: `vDSP.add / subtract / multiply / divide / maximum / minimum / sum / dot / mean / meanSquare / sumsq / abs / sort`。
- Vision は旧 API（`VNDetectFaceRectanglesRequest` + `VNImageRequestHandler` + `perform`）で統一。新 Swift-native API（大文字始まり型）は不使用。
- 疑似コードではなく、宣言が通る完全な Swift を書く。未実装部分は `// TODO(フェーズ2)` と空実装にして**コンパイルを通す**。
- 共有状態は `@MainActor` の AppState に集約し、Engine 側は値型＋非同期関数でシンプルに。グローバル変数を作らない。
- 文字列補間・配列操作の簡単なミスはコンパイラが拾えない（Linux で検証不能）ため、builder は書いたコードを自分で1回読み返してから完了報告する。

---

## 11. 未決事項・research.md に確認を委ねる点

- 縦動画（GoPro 360°由来の縦回転ファイル）のプロキシ生成挙動
- AVAssetExportSession プリセットとカスタム videoComposition の併用可否（不可の場合は AVAssetReader+Writer 方式へ切り替え）
- Vision 顔検出の Neural Engine 自動利用の可否（利用可否で設計は変わらない。CPU/GPU でも成立する）
- 5.3K 元ファイルの `AVAssetExportPresetHEVCBestQuality` での書き出し性能
