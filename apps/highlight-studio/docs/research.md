# highlight-studio 技術調査レポート（research.md）

GoPro Quik 風 自動ハイライト編集アプリ（macOS ネイティブ / Swift + SwiftUI + AVFoundation）
調査日: 2026-12-01 / 担当: researcher（AIチーム）
前提: 対象機は Apple Silicon M4 の Mac mini、最低デプロイターゲット macOS 14.0（Sonoma）。
開発は Linux VM 上で行いビルド検証不可能なため、本書は実装（design.md v0.1.0）の唯一の検証根拠とする。

## 0. 重要な但し書き

- **本調査には Web 取得ツールがない。** 以下の Apple 公式ドキュメント URL はすべて執筆者の知識に基づくものであり、**本調査では未アクセス**。URL の存在・内容は Mac 側で実装前に確認すること（「※URLは記憶に基づく・未アクセス」）。
- API のバージョン要件や deprecation 状況も同様に記憶ベース。重要度の高いものは本文中に「未確認」タグを付けた。
- 「未確認」と書いた箇所は推測を含む。実装時は Mac 上で最小コードで動作確認してから広げること。
- design.md（同フォルダ・v0.1.0）を先に読む前提で書いてある。矛盾した場合は本書の「未決事項への回答」（§11）と design.md §11 を突き合わせて更新する。

---

## 1. 結論（実装方針サマリ）

- **メタデータ取得は async load API 一択**。`asset.load(.duration)` / `loadTracks(withMediaType:)` / `track.load(.naturalSize)` / `load(.nominalFrameRate)` / `load(.preferredTransform)`。同期プロパティ（`.duration` 直参照等）は iOS16/macOS13 以降非推奨なので使わない。
- **フレームサンプリングは AVAssetReader + AVAssetReaderTrackOutput（32BGRA）でプロキシから全読み→間引き**。縮小読み込み（AVAssetReaderVideoCompositionOutput + renderSize）は可能だが挙動の未確認部分が多く、プロキシは 720p なので CPU ダウンサンプル（64x36）で十分。
- **プロキシは AVAssetExportPreset1280x720 + .mp4**、保存先は `~/Library/Application Support/HighlightStudio/Proxies/`（フォルダ自作必須）。ファイル名は design.md 通り `<名>_<size>_<mtimeHash>.mp4`。プロキシは時間軸（秒）が元と同一なので、解析結果は秒で保持し書き出し時に元アセットの CMTime に変換すればよい。
- **シーン検出の Apple 純正公開 API は存在しない（確定）**。自前実装: 8fps サンプリング → 64x36 輝度グリッド → フレーム間 L1 差分 → 中央値+MAD の適応しきい値 → minSegment で統合。
- **スコアリングは design.md §7.3 の通り**。顔は VNDetectFaceRectanglesRequest（旧 VN* API、macOS14 で deprecated 警告はあるが動作する・確実）、鮮明さはラプラシアン近似+分散（vDSP は sumsq/meanSquare/mean など確実な API のみ使用）、音声は AVAssetReader PCM → RMS エンベロープ（実装簡略化のため m4a 中間抽出案を併記）。重みは design.md 既定値（0.35/0.25/0.20/0.20）。
- **ビート検出はフェーズ1は BPM+拍グリッドのみで十分**。STFT（窓1024/ホップ512/自前ハニング）→ spectral flux → オンセットエンベロープ → 自己相関（vDSP.dot の lag ループ）で BPM → 最強位相探索でグリッド確定。**FFT は vDSP_create_fftsetup + vDSP_fft_zrip の古典 API を使う**（imag=0 の複素 FFT でパッキング問題を回避）。vDSP.FFT / vDSP.DFT の新 Swift API はシグネチャ未確認なので避ける。
- **クロスディゾルブ＋テロップはカスタム AVVideoCompositing（CoreImage）一択**。AVVideoCompositionCoreAnimationTool はプレビューに使えないため不採用。**AVAssetExportSession へのカスタム videoComposition 設定は可能（確定）**で、AVAssetReader+Writer 方式への切り替えは不要。
- **書き出しは AVAssetExportSession プリセット経由のみ**（VideoToolbox HW エンコードはこの経路で自動使用・明示指定不可）。出力サイズはカスタム videoComposition 使用時 renderSize が効くので、縦動画は renderSize を自分で計算して設定する。
- **プレビューは AVPlayer + AVPlayerLayer（NSViewRepresentable / makeBackingLayer）**。AVPlayerItemVideoOutput→Metal は不要。
- **ビルドは SwiftPM（Package.swift）をメイン + XcodeGen を併用候補、手書き pbxproj は最後の手段**。署名はアドホック（`codesign --sign -`）。SWIFT_VERSION=5.0（Swift 6 strict concurrency 回避）を強く推奨。
- **最低ターゲット macOS 14.0 に問題なし**。Vision 旧 API と AVAssetExportSession 旧 export API に deprecated 警告が出る可能性があるが動作はする。
- **AI 連携 JSON は design.md §7.8 スキーマをそのまま採用**（時間は秒 Double、mediaId は UUID 文字列、未知キー無視、warnings 返却でクラッシュ回避）。

---

## 2. 動画の取り込みとメタデータ取得

### 方針

- アセット生成は `AVURLAsset(url: url)`。
- 取得項目と API（すべて async throws。呼び出し側は Task 内）:

| 取得したいもの | API | 備考 |
|---|---|---|
| 長さ | `try await asset.load(.duration)` | CMTime。秒は `CMTimeGetSeconds(t)` で取得し `.invalid`/NaN をチェック |
| 映像トラック | `try await asset.loadTracks(withMediaType: .video)` | 空なら動画として不成立 → エラー扱い |
| 表示サイズ | `try await videoTrack.load(.naturalSize)` + `load(.preferredTransform)` | `size.applying(transform)` で回転補正後、`abs()` で絶対値化 |
| フレームレート | `try await videoTrack.load(.nominalFrameRate)` | **Float** 型。GoPro の 5.3K30/60 でも取れる。0 が返ったら既定値 30 扱い |
| 音声有無 | `try await asset.loadTracks(withMediaType: .audio)` | 配列が空なら hasAudio = false |
| メタデータ | `try await asset.load(.metadata)` | 今回は必須でない（作成日時等は使わない想定） |

- 回転補正（GoPro 縦回転ファイル）: `naturalSize` は回転前の格納サイズ、`preferredTransform` が回転行列。表示サイズは `let s = naturalSize.applying(preferredTransform); CGSize(width: abs(s.width), height: abs(s.height))`。
- `MediaItem.duration / displayWidth / displayHeight / frameRate / hasAudio` はこの時点で確定させる（design.md §5 の契約通り）。

### AVAssetReader によるフレームサンプリング

- 基本形:

```swift
let reader = try AVAssetReader(asset: asset)
let track = try await asset.loadTracks(withMediaType: .video)[0]
let output = AVAssetReaderTrackOutput(track: track,
    outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
reader.add(output)
reader.startReading()
while let sb = output.copyNextSampleBuffer(), reader.status == .reading {
    // PTS（CMTime 秒）で間引き判定 → 対象フレームのみ解析へ渡す
}
```

- **間引きは「全部読むが使わない」方式**。copyNextSampleBuffer を読み飛ばす先は選べない。解析レート 8fps なら、PTS（`CMSampleBufferGetPresentationTimeStamp` → 秒）が目的時刻を超えたときのみ処理する。
- ピクセルデータ取得: `CMSampleBufferGetImageBuffer` → `CVPixelBufferLockBaseAddress`（読み取りのみなので `.readOnly` で可）→ `CVPixelBufferGetBaseAddress` / `CVPixelBufferGetBytesPerRow`。**bytesPerRow は幅*4 と一致しない（行パディングあり）**ので必ず使用する。
- BGRA → 輝度: `y = 0.299*R + 0.587*G + 0.114*B`（バイト順は little endian で BGRA 配列）。64x36 への縮小は、グリッドブロックごとの単純平均（64x36 = 2304 ブロックに 720p を分割、各ブロック約 12x20px）をループで計算。浮動小数は Float で持つ。
- 縮小読み込みについて: `AVAssetReaderVideoCompositionOutput` に `AVMutableVideoComposition`（`renderSize` を縮小サイズに設定、instructions は `VideoComposition(propertiesOf:)` から生成して renderSize だけ書き換え）を渡すと、**リサイズ後のフレームが直接得られる**（読み込みコスト減）。ただし挙動（品質・パディング・error 時の status）の未確認が多く、プロキシは 720p なのでメリットが小さい。**フェーズ1では使わない**。将来 4K 元ファイルを直接解析する場合の最適化候補として残す。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- AVURLAsset: https://developer.apple.com/documentation/avfoundation/avurlasset
- async load（`load(_:)` / `loadTracks(withMediaType:)`）: https://developer.apple.com/documentation/avfoundation/avasset — 「iOS 16 / macOS 13 以降、同期プロパティ（`duration`、`tracks`、`naturalSize`、`metadata` 等）が deprecated、async load へ移行」という方針はフレームワーク全体の既知の変更。
- AVAssetReader: https://developer.apple.com/documentation/avfoundation/avassetreader
- AVAssetReaderTrackOutput（`init(track:outputSettings:)`、outputSettings は pixel buffer 形式キーのみ有効）: https://developer.apple.com/documentation/avfoundation/avassetreadertrackoutput
- CVPixelBuffer アクセス: https://developer.apple.com/documentation/corevideo/cvpixelbuffer
- AVAssetReaderVideoCompositionOutput: https://developer.apple.com/documentation/avfoundation/avassetreadervideocompositionoutput

### 未確認事項

- 【未確認】`loadTracks(withMediaType:)` が空配列を返す場合と throw する場合の境界（不正ファイル時の挙動）。実装は `try?` + 空配列扱いで安全側に倒すこと。
- 【未確認】`nominalFrameRate` が可変フレームレート（VFR）ファイルで 0 や極端な値を返すケース。フォールバック値 30 を用意。
- 【未確認】AVAssetReaderVideoCompositionOutput の縮小読み込みの品質とフレーム正確性（今回不使用のため影響なし）。

---

## 3. プロキシ生成

### 方針

- プリセット: **`AVAssetExportPreset1280x720`（H.264 720p）**。`outputFileType = .mp4`。
- エクスポートは `AVAssetExportSession(asset: presetName:)` を生成 → `outputURL` 設定 → `exportAsynchronously` を `withCheckedThrowingContinue` で async 化（design.md §7.2 通り）。完了後 `session.status` と `session.error` を確認する。
- 保存先: `FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]` + `HighlightStudio/Proxies/`。**macOS は Application Support 配下のフォルダを自動作成しない**ので `createDirectory(withIntermediateDirectories: true)` を必ず呼ぶ。
- 衝突回避: design.md の `<元ファイル名（拡張子除く）>_<size>_<mtimeHash>.mp4` 方式でよい。mtimeHash は `attributes[.modificationDate]` の `timeIntervalSince1970` の文字列（またはそのハッシュ）。さらに `FileManager.fileExists` で同一なら再利用、別内容で衝突した場合は末尾に連番を付ける保険を入れる。
- プリセットの代表一覧（主要なもの・記憶ベース）:

| 系統 | プリセット定数 | 用途 |
|---|---|---|
| H.264 | `AVAssetExportPreset640x480` / `960x540` / `1280x720` / `1920x1080` / `3840x2160` | 解像度指定 |
| H.264 | `AVAssetExportPresetLowQuality` / `MediumQuality` / `HighestQuality` / `Passthrough` | 品質指定（HighestQuality は元解像度維持） |
| HEVC | `AVAssetExportPresetHEVC960x540` / `HEVC1280x720` / `HEVC1920x1080` / `HEVC3840x2160` / `HEVC7680x4320` | HEVC 解像度指定 |
| HEVC | `AVAssetExportPresetHEVCHighestQuality` / `HEVCBestQuality` | 品質指定 |
| 音声 | `AVAssetExportPresetAppleM4A` | 動画から音声抽出（m4a）にも使える |

  一覧取得は `AVAssetExportSession.allExportPresets()`、あるソースで使えるかは `exportSessions(asSetWithPresets:)` や session の `supportedFileTypes` で確認できる。

- **縦動画のプロキシ**（design.md §11 未決1 への回答）: 解像度別プリセットは `preferredTransform` を自動で考慮する。縦動画（例: 1080x1920）に `AVAssetExportPreset1280x720` をかけると、**表示向きが正しい縦長の 720x1280 相当で出る**（長辺に 1280、短辺に 720 が割り当てられる）というのが広く報告されている実挙動。ただし公式ドキュメントにこの規則の明記は**未確認**なので、プロキシ生成後に `AVURLAsset` で再 probe して実際の displaySize を MediaItem.proxySize として記録するのが安全（解析の 64x36/36x64 判断に使える）。
- **時間軸対応**: プロキシはトリミングなし全長変換なので、元と duration は同一（丸め誤差程度）。カット検出・候補区間・クリップの in/out は**すべて秒（Double）で保持**し、書き出し時（CompositionBuilder が元アセットを参照する時）に `CMTime(seconds:preferredTimescale: 600)` で変換すれば整合する。フレームレートが違っても秒基準ならずれるのは解析粒度（1/8 秒程度）のみで、ハイライト抽出の用途では許容。
- 注意: プロキシ生成中の進捗は `session.progress`（Float 0〜1）ポーリングで取得可（詳細は §7 の「未確認」参照）。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- AVAssetExportSession: https://developer.apple.com/documentation/avfoundation/avassetexportsession
- プリセット定数一覧（例）: https://developer.apple.com/documentation/avfoundation/avassetexportpreset1280x720 、https://developer.apple.com/documentation/avfoundation/avassetexportpresethevc1920x1080
- `allExportPresets()`: https://developer.apple.com/documentation/avfoundation/avassetexportsession/allexportpresets()
- Application Support の位置: https://developer.apple.com/documentation/foundation/filemanager/1536638-urls （`applicationSupportDirectory`）

### 未確認事項

- 【未確認】縦動画の 720p プリセット出力の正確な縦横（上記の実挙動規則は公式文書に明記があるか不明）。→ プロキシ再 probe で吸収する実装にすること。
- 【未確認】5.3K（5280x2970 などの変則解像度）から `AVAssetExportPreset1280x720` への縮小の成否。規則上は可能なはず（プリセットはスケールダウンを許す）だが、Mac 上で1本テストすること。
- 【未確認】`session.progress` の deprecation 状況（§7 参照）。

---

## 4. シーン分割（カット検出）

### 方針

- **Apple 純正の公開 API に「映像シーン検出」は存在しない（確定）**。AVFoundation / Vision / Photos framework のいずれにも、汎用のシーンカット検出 API は提供されていない（Vision には物体・顔・顕著性系の API があり、Photos は写真分類系。いずれもカット検出ではない）。AVMovie のチャプターメタデータは「著者が付けた情報の読み取り」であり検出ではない。→ **自前実装で確定**。
- 設計（design.md §7.3 通り、以下は実装の詳細化）:
  1. プロキシ（720p）を 8fps でサンプリング（§2 の AVAssetReader ループ）。
  2. 各フレームを 64x36（縦なら 36x64）輝度グリッドへ縮小 → Float 配列 2304 要素をリングバッファに保持（前フレームとの比較に必要なのは直前 1 フレームのみ）。
  3. フレーム間差分: `d[t] = Σ|g[t][i] - g[t-1][i]|`。vDSP では `vDSP.subtract(prev, cur, result: &diff)` → `vDSP.abs(diff, result: &absdiff)` → `vDSP.sum(absdiff)`。2304 要素なので 1 フレームあたり数マイクロ秒オーダ。
  4. 適応しきい値（差分時系列 d[0..n] に対して）:
     - `baseline = median(d)`、`mad = median(|d - baseline|)`、`sigma ≈ 1.4826 * mad`
     - カット候補: `d[t] > baseline + 3*sigma` **かつ** `d[t] > absoluteFloor`（絶対下限。例: グリッド輝度総和スケールの数 %。真っ暗動画の微細揺れを拾わないため）
     - フェード（数フレーム連続して高値）への対応: 連続超過区間は最初の超過点のみ採用
  5. 候補点を境界として区間化 → `minSegment`（既定 2.0 秒）未満の区間は前区間へ統合、`maxSegment`（既定 12.0 秒）超過区間は内側の差分局所最大点で分割（なければ中央で分割）。
- median/MAD は小さい配列（フレーム数＝動画秒数×8。10分で4800要素）なので、ソートして中央値を取る通常実装でよい（vDSP に中央値 API はない。`vDSP.sort` は存在するが、sort + index で自作 median が確実）。
- しきい値の 3σ と absoluteFloor は `AnalysisOptions` に入れず固定値から始め、実機で調整（オプション増やしすぎはコンパイルリスクとデバッグコストを上げる）。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- vDSP（subtract/abs/sum/sort の一覧）: https://developer.apple.com/documentation/accelerate/vdsp
- フレーム間差分によるカット検出は映像処理の古典手法（論文レベルの標準的アプローチ。Apple 公式出典はない）
- Vision framework の機能一覧（シーン検出の不在確認）: https://developer.apple.com/documentation/vision

### 未確認事項

- 【未確認】.absoluteFloor の最適値（実機調整が必要。初期値は「グリッド全輝度総和の 3%」程度から）
- 【未確認】GoPro 特有のブレ強動画（アクション）で 3σ が過分割になる度合い → 実機テストで minSegment/σ係数を調整

---

## 5. 区間スコアリング（ハイライト抽出）

### 方針（各指標）

**motion（動き）**: 区間内の差分信号 d[t] の平均値。正規化は「全区間平均の最大値 = 1.0」の max 正規化。値が暴れないよう底上げ（分母が 0 なら 0 扱い）。

**face（顔）**: VNDetectFaceRectanglesRequest を faceFPS（既定 3fps）でサンプリング実行。

```swift
let request = VNDetectFaceRectanglesRequest()
let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
try handler.perform([request])
let faces = request.results ?? []   // [VNFaceObservation]
```

- `boundingBox` は正規化座標（0〜1、原点は左下）。面積比 = `bbox.width * bbox.height`。
- faceScore = 0.5 ×（区間内の顔ありフレーム率）+ 0.5 ×（区間内の最大顔面積比）。顔なしなら 0。
- orientation はプロキシ生成時に回転済みなら `.up`（プロキシ再 probe で向き確認してから決める）。
- **旧 VN* API は macOS 14 / iOS 17 で deprecated（警告のみ・動作する）**。新しい Swift-native API（`DetectFaceRectanglesRequest` 等）は macOS 14+ で存在するが、シグネチャの記憶が不確かなため**旧 API を使う**。deprecated 警告は許容する方針（コンパイルは通る）。
- Vision が Neural Engine（ANE）を自動利用するか: **未確認**。Apple は Vision の計算先（CPU/GPU/ANE）を公開ドキュメントで明示していない（WWDC で「システムが最適に選ぶ」レベルの言及のみの記憶）。**設計上はどちらでも成立する**（顔検出は 3fps サンプリングで CPU でも十分軽い）ので、実装は不問でよい。

**saliency（注目領域）**: `VNGenerateAttentionBasedSaliencyImageRequest` は **macOS 10.14+ で利用可能**。`results` の `VNSalientImageObservation.salientObjects`（VNRectangleObservation 配列）から注目領域が取れる。ただし、これも macOS 14 で deprecated 警告（旧 API 系）。design.md フェーズ1のスコアは saliency を使わない構成なので、**今回は導入しない**（顔検出で代用し、フェーズ2 で検討）。

**sharpness（手ブレ・ボケ）**: 64x36 輝度グリッドへのラプラシアン近似 + 分散。

- 実装（コンパイルリスク最小）: 横方向差分系列 `lx[i] = 2*g[i] - g[i-1] - g[i+1]`（端は除外）、縦方向同様 `ly`、sharpness = var(lx) + var(ly)。
- 分散は `var = vDSP.meanSquare(x) - vDSP.mean(x)^2`（負にならないよう `max(0, ...)` で丸め）。`vDSP.mean` / `vDSP.meanSquare` は確実に存在する Swift API。
- `vDSP.convolve`（1D 畳み込み、macOS 11+）で書くことも可能だがシグネチャの細部が未確認のため、**フェーズ1は単純ループで書く**（2304 画素 × 3 演算程度、8fps なら全く問題ない速度）。
- 正規化: 全区間で max 正規化（=1.0 が最も鮮明）。真っ暗・単色フレームは分散 0 → 0 扱い。

**audio（音の盛り上がり）**:

- 主方針（design.md 通り）: 元動画の音声トラックを別の `AVAssetReader` + `AVAssetReaderTrackOutput` で PCM 抽出。outputSettings:

```swift
[AVFormatIDKey: kAudioFormatLinearPCM,
 AVLinearPCMBitDepthKey: 32,
 AVLinearPCMIsFloatKey: true,
 AVLinearPCMIsBigEndianKey: false,
 AVLinearPCMIsNonInterleaved: false]
```

- `CMSampleBuffer` → `CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer` で AudioBufferList を取得 → interleaved Float32 をチャンネル平均でモノラル化。50〜125ms 窓で `vDSP.sumsq` → sqrt して RMS エンベロープを作る（RMS 計算は `sqrt(sumsq / n)`。`vDSP.rms` 系の Swift オーバーロードは未確認なので自作 sqrt を使う）。
- 簡略案（推奨オプション）: **`AVAssetExportPresetAppleM4A` で音声を m4a に一回抽出 → `AVAudioFile` で読む**（§6 と同じコード経路で済む）。エクスポートコストは追加だが、CMAudioSampleBuffer のパース実装（実装量が多くミスしやすい）を丸ごと回避できる。フェーズ1はこの簡略案を本命にし、AVAssetReader 直読みはフェーズ2 の高速化とする提案。→ design.md §7.3 の要修正（本書 §11 参照）。
- 区間スコア: 区間内 RMS エンベロープの平均 → 全区間最大で正規化。音声トラックなし（hasAudio == false）なら全候補 audioScore = 0。

**総合スコア**: design.md §7.3 通り。各区間指標を全区間 min-max 正規化（max == min のとき全員 0.5）→ 重み付き和 → 0〜1 にクランプ。理由文（reasons）は design.md §7.3 のテンプレート方式（指標 ≥ 0.5 で該当フレーズを追加、全て低ければ「比較的静かなシーン」）でよい。決定論的・翻訳不要・外部 AI が解釈しやすい。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- VNDetectFaceRectanglesRequest: https://developer.apple.com/documentation/vision/vndetectfacerectanglesrequest
- VNImageRequestHandler（cvPixelBuffer / cgImage 両対応）: https://developer.apple.com/documentation/vision/vnimagerequesthandler
- VNGenerateAttentionBasedSaliencyImageRequest: https://developer.apple.com/documentation/vision/vngenerateattentionbasedsaliencyimagerequest
- VNFaceObservation（boundingBox の正規化座標仕様）: https://developer.apple.com/documentation/vision/vnfaceobservation
- vDSP mean/meanSquare/sumsq: https://developer.apple.com/documentation/accelerate/vdsp
- AudioSettings キー（AVFormatIDKey 等）: https://developer.apple.com/documentation/avfoundation/audio-settings

### 未確認事項

- 【未確認】Vision 旧 API（VN*）が macOS 14 以降でも deprecated 警告以外の問題なく動くか（動くはずだが Mac で1回実行確認すること）
- 【未確認】Vision の ANE 自動利用（上記の通り、設計は不問）
- 【未確認】`request.results` の型（`[VNFaceObservation]?` として `as?` キャストを入れて防御的に書くこと）
- 【未確認】CMAudioSampleBuffer → AudioBufferList の正確な取得手順（AVAssetReader 直読みを採る場合のみ。m4a 中間抽出案なら不要）

---

## 6. ビート検出（音楽解析）

### 方針

**フェーズ1は「BPM + 拍位置グリッド」のみでよい**（design.md §7.4 に一致）。オンセット検出の精緻化（帯域分割 flux、テンプレートマッチング等）はフェーズ2。

**ファイル読み込み**（m4a/mp3/wav/aiff すべて `AVAudioFile` でデコード可・CoreAudio 経由）:

```swift
let file = try AVAudioFile(forReading: url)
let format = file.processingFormat      // Float32・非インタリーブ（通常 44.1/48 kHz）
let capacity = AVAudioFrameCount(file.length)
let buffer = AVAudioPCMBuffer(format: format, frameCapacity: capacity)!
try file.read(into: buffer)             // 全長一括（長尺曲はメモリ注意）
```

- `processingFormat` は「標準形式」（Float32 deinterleaved）。`floatChannelData` から `[ch][frame]` でアクセス。
- 5 分 × 48kHz × 2ch Float32 ≈ 115MB（design.md の 92MB は 44.1kHz 換算）。M4 Mac mini なら許容だが、**チャンク読み（10 秒ずつ read(into:frameCount:)）への切り替えを将来用意**しておく。超長尺（30 分超）は取り込み時に拒否する UI 保険あり。
- モノラル化: 2ch は `(L + R) / 2`。ch1 が nil の mono ファイルはそのまま。

**STFT**: 窓 1024、ホップ 512、ハニング窓。

- ハニング窓は**自前計算**（`w[i] = 0.5 * (1 - cos(2 * π * i / 1023))`、Float ループ 1024 回・1回だけ）を推奨。vDSP の窓 API（`vDSP_hann_window` / Swift の window オーバーロード）の正確な名前が未確認のため。
- 窓掛けは `vDSP.multiply(input, hann, result: &windowed)`（確実な API）。

**FFT（実数 1024 点）**: **古典 C API を使う**。

```swift
let log2n = vDSP_Length(11)
guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(FFTRadix2)) else { throw ... }
// vDSP_fft_zrip は「実数FFTのパック形式」が特殊。ここを避けるため
// 虚部 0 の複素 FFT として実行する（速度は2倍損するが 1024 点なら問題なし）
```

- 具体形: interleaved の複素配列（re=入力, im=0）を `vDSP_ctoz` で DSPSplitComplex へ → `vDSP_fft_zrip(setup, &splitComplex, 1, log2n, FFTDirection(FFT_FORWARD))`。実数 FFT の zrip パッキング（Nyquist bin の詰め方、最初の bin が re に実値を持つ等）の落とし穴を避けたければ、`vDSP_fft_zip`（複素 FFT 正方向）で imag=0 を与える書き方のほうが分かりやすい。**どちらの関数も C API として長年安定しており確実**。
- 新しい Swift ラッパ `vDSP.FFT` / `vDSP.DFT`（transform(of:to:direction:) 形式）はシグネチャの記憶が不確か → **未確認のため不使用**。design.md §10「迷ったら古典 set up 系」に一致。
- 振幅スペクトル: `mag[k] = sqrt(re²+im²)`。C API `vDSP_vdist(re, 1, im, 1, &mag, 1, n)` が確実（hypot 相当）。ループでも可。
- 分析は 0〜N/2 の 513 bin のみ使用。

**spectral flux**: `flux[t] = Σ_{k=1..512} max(0, mag[t][k] - mag[t-1][k])`。差分は `vDSP.subtract`、正の側へのクリップは `vDSP.maximum(diff, zeros)`（element-wise max・確実な API）で実現。ループで和を取る（`vDSP.sum` でも可）。

**テンポ推定（自己相関による BPM）**:

- flux を 3〜5 フレームの移動平均で平滑化 → オンセットエンベロープ o[t]（サンプルレート = sr/hop ≈ 86fps @44.1kHz）。
- 平均を引いた `o'[t]` に対し、lag = 29〜86（≈ 180〜60 BPM）の範囲で `vDSP.dot(o', o' shifted by lag)` を全 lag で計算（58 回の dot・軽い）。最大 lag → `bpm = 60 * envRate / lag`。
- **倍/半倍誤差の補正**（重要な落とし穴）: 60〜180 BPM の範囲では、2 倍テンポと 1/2 テンポが自己相関の別 lag で並んで競合する。補正案: (a) 最強 lag に加えて lag/2 と lag*2 のスコアも確認し、中心 90〜150 BPM に近い解を優先する。(b) それでも曖昧なら 120 BPM に寄せる。フェーズ1は (a) の簡易版のみ。
- 精密化（lag の放物線補間で小数 BPM へ）はフェーズ2。Double で保持するのでグリッド生成には十分な精度が既にある。

**拍位置グリッド確定**: design.md §7.4 通り。`Δ = 60 / bpm` 秒、位相 φ ∈ [0, Δ) を 1ms 刻みで全探索し、`Σ o[t] (t ≈ φ + nΔ)` が最大の φ を採用 → `beats = [φ, φ+Δ, ...]`（曲長まで）。エンベロープは 86fps 程度なので、ビート位置は最近傍エンベロープインデックスで評価する。
**フォールバック**: 静音（RMS 最大が閾値以下）・極端な BPM（60 未満 or 180 超のまま）は **120 BPM・φ=0 のグリッド**（design.md §7.4 8. と同じ）。BeatInfo.bpm = 120 のみでは「フォールバックか判定結果か」区別できないので、呼び出し側で UI に注記する程度でよい（BeatInfo へのフィールド追加は design.md 契約変更になるのでしない）。

**実装難易度**: 中〜高。難所は (1) FFT の split-complex 管理とバッファ再利用、(2) テンポ倍/半倍の曖昧さ、(3) 拍グリッドの off-by-one。いずれも「小さく書いて Mac で確認」で消化できる規模。全コードで約 300 行程度に収まる想定。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- AVAudioFile: https://developer.apple.com/documentation/avfoundation/avaudiofile
- AVAudioPCMBuffer: https://developer.apple.com/documentation/avfoundation/avaudiopcmbuffer
- vDSP_create_fftsetup: https://developer.apple.com/documentation/accelerate/1447996-vdsp_create_fftsetup
- vDSP_fft_zrip（実数 FFT・パック形式の注意書きあり）: https://developer.apple.com/documentation/accelerate/1447898-vdsp_fft_zrip
- vDSP_fft_zip（複素 FFT）: https://developer.apple.com/documentation/accelerate
- vDSP_vdist（振幅計算）: https://developer.apple.com/documentation/accelerate
- vDSP トップ（subtract/maximum/dot/multiply/sum/mean 一覧）: https://developer.apple.com/documentation/accelerate/vdsp
- spectral flux / 自己相関によるテンポ推定は MIR（音楽情報検索）の標準手法（Apple 公式出典なし）

### 未確認事項

- 【未確認】`vDSP.FFT` / `vDSP.DFT` の Swift ラッパの正確なシグネチャ（今回不使用。将来最適化する時に Mac で確認）
- 【未確認】`vDSP_hann_window` の Swift 呼び出し形（今回不使用・自前計算）
- 【未確認】AVAudioFile の `read(into:)` 引数なし版と `read(into:frameCount:)` 版の両方の可用性（どちらか一方の利用に統一し、Mac でコンパイル確認）
- 【未確認】mp3 デコードの `processingFormat` のサンプルレート（MP3 は 44.1kHz が多いが 32kHz 等もある → エンベロープレートは `sr/hop` から動的計算するので影響なし）

---

## 7. 編集・プレビュー・書き出し

### 方針

**タイムライン構築（AVComposition）**:

- `AVMutableComposition()` → `addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)`。クリップ連結は `try track.insertTimeRange(CMTimeRange(start:duration:), of: sourceTrack, at: timelineCMTime)`。
- **トランジション（オーバーラップ）があるときは映像トラックを 2 本用意し交互に配置**（トラック 1 本にオーバーラップは置けない）。元アセットの映像トラックは `try await asset.loadTracks(withMediaType: .video)[0]` を CompositionBuilder 内で同期取得する（makeComposition を throws async にするか、事前に track を渡す形に。design.md 契約では makeComposition は throws 同期 → **事前に probe 済みの track 参照か、内部で semaphore 待ちではなく `AVAsset` から `async` 取得した結果を渡す形にしやすい**。→ 実装詳細は builder に委ねるが「sync API を混ぜない」ことだけは守る）。
- 音声: 元動画の音声トラックを映像に同期して配置（ない場合は省略）。音楽は別の audio track に曲全体 or 編集尺分を配置。
- `AVAudioMix`: `AVMutableAudioMixInputParameters(track:)` + `setVolume(_:atTime:)` で音楽トラックの音量（元動画より低く）。`audioMix = mix` を設定。

**クロスディゾルブ（3 方式比較）**:

| 方式 | プレビュー | 書き出し | 評価 |
|---|---|---|---|
| (A) `AVMutableVideoCompositionLayerInstruction.setOpacityRamp(fromStart:toEnd:time:)`（オーバーラップで fade） | ○ | ○ | カスタムコンポジタ不要で確実。ただしテロップ焼き込みは別手段必須 |
| (B) カスタム `AVVideoCompositing` + `CIDissolveTransition` | ○ | ○ | テロップも同じ枠で処理可能。design.md 採用案 |
| (C) `AVVideoCompositionCoreAnimationTool` | **×（AVPlayer では機能しない）** | ○ | プレビューと書き出しの絵がずれる。不採用 |

- **(C) は書き出し専用でありプレビューに使えない**のが決定的な理由（AVPlayerItem には coreAnimationTool を設定できない／設定しても反映されない）。プレビューと書き出しで絵を一致させるという本アプリの要件から不採用。
- (A) はディゾルブだけなら最も低リスクだが、タイトル焼き込みに (B) が必要になるため、結論として **(B) カスタムコンポジタに統合**（design.md §7.6 を支持）。

**カスタムコンポジタ（AVVideoCompositing）の実装要点**:

```swift
final class HighlightCompositor: NSObject, AVVideoCompositing {
    var sourcePixelBufferAttributes: [String: Any]? = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange],
        kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1080]  // 実際は renderSize に合わせる
    var requiredPixelBufferAttributesForRenderContext: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) { ... }
    func startRequest(_ asyncVideoCompositionRequest: AVAsynchronousVideoCompositionRequest) {
        // sourceFrame(byTrackID:) でフレーム取得 → CIImage 化 → 合成 → newPixelBuffer() へ render → finish(withComposedVideoFrame:)
    }
    func cancelAllPendingVideoCompositionRequests() { /* 同期フラグで抜ける */ }
}
```

- instructions（`AVMutableVideoCompositionInstruction` + `AVMutableVideoCompositionLayerInstruction`）は**全再生時間を隙間なくカバー**すること。ギャップがあると黒フレームや未定義動作になる（プレビューで真っ黒になる典型原因）。
- `AVMutableVideoComposition.customVideoCompositorClass = HighlightCompositor.self` を設定し、`renderSize`（出力解像度）と `frameDuration`（1/30 等）を必ず明示設定。
- CI 合成: `CIContext` は 1 個を保持して使い回し（design.md §7.6 通り。`CIContext(mtlDevice:)` または `CIContext(options: [.workingColorSpace: nil])`）。ディゾルブは `CIFilter(name: "CIDissolveTransition")`（inputImage / inputTargetImage / inputTime 0〜1）で可。CIImage 化は `CIImage(cvPixelBuffer:)`。
- **プレビューとの両対応（確定）**: `AVPlayerItem.videoComposition` にも同じ `AVVideoComposition` を設定すれば、プレビュー再生でもカスタムコンポジタが使われる。書き出しは `exportSession.videoComposition` に設定。両経路で同じコンポジタコードが動く。

**AVAssetExportSession プリセットとカスタム videoComposition の併用（design.md §11 未決2 への回答）**: **可能（確定）**。`exportSession.videoComposition` と `exportSession.audioMix` は `AVComposition` をエクスポートする時に効く公式プロパティで、カスタムコンポジタ（customVideoCompositorClass 指定の AVVideoComposition）もそのまま設定できる。**AVAssetReader + AVAssetWriter 方式への切り替えは不要**。ただし注意点:
- 出力解像度は **videoComposition.renderSize が優先**されると考えられる（プリセットの解像度指定と renderSize の整合を取ること。全てのケースで renderSize が効くかの最終確認は未確認 → Mac で 1 本書き出しテストをする）。
- `renderSize` は縦動画なら 1080x1920 のように自分で計算して設定する（プリセット任せにしない）。

**タイトル/テロップの焼き込み（可否: 可）**: NSAttributedString → CGContext → CIImage の方式で実現できる。

```swift
let size = attributedText.size()
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
attributedText.draw(in: NSRect(origin: .zero, size: size))
NSGraphicsContext.restoreGraphicsState()
let textImage = CIImage(cgImage: ctx.makeImage()!)
```

- 注意: `NSImage.lockFocus` は非推奨化路線なので上記 CGContext 方式を使う。テキスト CIImage はクリップごとに 1 回生成してキャッシュ（フレームごとに再描画しない）。合成は `CICompositingFilter`（sourceOver）で位置指定（`CIImage.transformed(by: CGAffineTransform)`）。
- 白文字＋黒縁は NSAttributedString.Attributes の `.strokeWidth`（負値で塗り+縁）で表現可能。

**書き出し手順**: `AVAssetExportSession(asset: composition, presetName:)` → `videoComposition` / `audioMix` 設定 → `outputFileType = .mp4` → `outputURL` → exportAsynchronously（withCheckedThrowingContinue）→ status 確認。
- プリセット選定（design.md §7.7 支持・修正版）:
  - fullHD + h264 → `AVAssetExportPreset1920x1080` / fullHD + hevc → `AVAssetExportPresetHEVC1920x1080`。縦動画は renderSize 側で 1080x1920 にする（プリセットの縦横は参考値になる）。
  - original + h264 → `AVAssetExportPresetHighestQuality`（元解像度維持）/ original + hevc → `AVAssetExportPresetHEVCBestQuality`。
- **VideoToolbox（HW エンコーダ）**: プリセットベースの AVAssetExportSession は、対応環境ではシステムが自動で HW エンコーダを使用する。**プリセット API には HW/SW の明示指定が存在しない**（自動判断）。Apple Silicon では H.264/HEVC とも HW 対応なので、明示操作は不要。明示したい場合だけ VideoToolbox 直接 API（VTCompressionSession）があるが、今回は不使用。
- 解像度選択: 上記プリセット + renderSize の組み合わせで実現（§7.7 と同じ）。
- 進捗: `session.progress`（Float 0〜1）をタイマーでポーリングし progress コールバックへ。※`progress` プロパティは新しい `export(to:as:)` API（macOS 15+/iOS 18+）と入れ替わる過渡期にあり、deprecation の正確な状況は**未確認**。target macOS 14 では旧 API 経路で実装し、警告が出てもそのままにする。

**プレビュー（AVPlayerLayer）**: NSViewRepresentable でラップ。macOS の定番は `makeBackingLayer()` を override して AVPlayerLayer を返す NSView。

```swift
final class PlayerLayerView: NSView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    override func viewDidChangeBackingProperties() { playerLayer.contentsScale = window?.backingScaleFactor ?? 2 }
}
struct PreviewPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> PlayerLayerView { let v = PlayerLayerView(); v.playerLayer.player = player; return v }
    func updateNSView(_ nsView: PlayerLayerView, context: Context) {}
}
```

- `videoGravity = .resizeAspect`。
- **AVPlayerItemVideoOutput → Metal 方式は不要**（画面表示だけなら AVPlayerLayer で十分。自前フレーム取得が必要になるのは、波形・スコープ・エフェクトプレビューのようなフェーズ2 機能時のみ）。
- サムネイル表示が必要なら `AVAssetImageGenerator`（`videoComposition` プロパティがあり、カスタムコンポジタ適用の静止画も取れる）を使う。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- AVComposition / AVMutableComposition: https://developer.apple.com/documentation/avfoundation/avmutablecomposition
- AVVideoComposition: https://developer.apple.com/documentation/avfoundation/avvideocomposition
- AVVideoCompositing プロトコル: https://developer.apple.com/documentation/avfoundation/avvideocompositing
- AVAsynchronousVideoCompositionRequest: https://developer.apple.com/documentation/avfoundation/avasynchronousvideocompositionrequest
- AVVideoCompositionRenderContext: https://developer.apple.com/documentation/avfoundation/avvideocompositionrendercontext
- AVVideoCompositionCoreAnimationTool: https://developer.apple.com/documentation/avfoundation/avvideocompositioncoreanimationtool
- AVMutableVideoCompositionLayerInstruction（opacity ramp）: https://developer.apple.com/documentation/avfoundation/avmutablevideocompositionlayerinstruction
- AVPlayerLayer: https://developer.apple.com/documentation/avkit/avplayerlayer
- NSViewRepresentable: https://developer.apple.com/documentation/swiftui/nsviewrepresentable
- CIContext / CIImage / CIFilter: https://developer.apple.com/documentation/coreimage
- AVAudioMix / AVMutableAudioMixInputParameters: https://developer.apple.com/documentation/avfoundation/avaudiomix
- VideoToolbox（概念説明）: https://developer.apple.com/documentation/videotoolbox

### 未確認事項

- 【未確認】カスタム videoComposition 設定時に出力解像度を決めるのが renderSize である点の最終確認（1 本書き出しテストで確認すること）
- 【未確認】`session.progress` の deprecation 状況と代替（macOS 15 の新 export API `export(to:as:)` のシグネチャ）
- 【未確認】AVVideoCompositing の `completionQueue` プロトコル要件の正確な形（既定実装 main のはず。独自 queue を設定するなら宣言必要）
- 【未確認】CIDissolveTransition の CIFilter 名文字列（"CIDissolveTransition"・記憶ベース。`CIFilter.dissolveTransition()` の Swift ラッパも候補だが availability 未確認）
- 【未確認】AVAssetImageGenerator への videoComposition 設定とカスタムコンポジタの併用可否（使わなければ影響なし）

---

## 8. アプリ構成・ビルド

### 方針

**SwiftUI App ライフサイクル・ターゲット**:

- `@main struct HighlightStudioApp: App { var body: some Scene { WindowGroup { ContentView() } } }`。
- **最低ターゲット macOS 14.0（Sonoma）で問題なし**。使用予定の全 API（AVFoundation async load、AVAssetReader、AVComposition、AVVideoCompositing、Vision 旧 API、vDSP、SwiftUI ObservableObject）は macOS 14 で全て動作する。@Observable（macOS 14+）は使わず `ObservableObject` + `@Published` で統一（design.md §5 と整合・古い環境への余裕も確保）。
- Swift 言語モードは **5**（`SWIFT_VERSION = 5.0` / Package.swift の `swift-tools-version: 5.9`）。Swift 6 strict concurrency を有効にすると AVFoundation のクラス（AVAssetReader 等は Sendable でない）を async 周辺で扱うだけでコンパイルエラー連鎖になり、**Linux で検証できない状態では最大の地雷**になる。絶対に 6 モードにしない。

**Linux 上で Xcode プロジェクトを作る 3 方式比較**:

| 方式 | 可否 | リスク | 評価 |
|---|---|---|---|
| (a) 手書き project.pbxproj（design.md の gen_xcodeproj.py 生成） | 可 | 形式が非公開・Xcode バージョンで変化。24桁オブジェクト ID の手管理。破損時に復帰困難 | 中〜高 |
| (b) SwiftPM（Package.swift + .app バンドル化スクリプト） | 可 | `swift build` 産の生バイナリは Info.plist なしでメニュー・キーボード操作が不完全（既知の挙動）→ バンドル化スクリプトで解消。Xcode は Package.swift を File > Open で直接開ける | 中（スクリプトで低減） |
| (c) XcodeGen（project.yml を Linux で書き、Mac で `xcodegen` 実行） | 可 | Mac 側に Homebrew で XcodeGen のインストールが必要。生成物は正統な .xcodeproj で確実 | 低（ツール前提） |

- **推奨: (b) SwiftPM をメインにし、(c) XcodeGen 用 project.yml をサブとして同梱**。Package.swift は Linux で書ける唯一の「実際に文法検証可能な」ビルド定義で、Xcode からも Command Line Tools の `swift build` からも使える。(a) は gen_xcodeproj.py の出力を鵜呑みにせず、Mac 側で Xcode が開けない場合に最悪 SwiftPM に寄せられる保険としての位置づけにする。
- .app バンドル化スクリプト（make_app_bundle.sh）の要点: `Contents/MacOS/` に実行バイナリ、`Contents/Info.plist` を手書き（CFBundleIdentifier・CFBundleName・NSHighResolutionCapable・CFBundleExecutable）、最後に `codesign --force --sign - build/HighlightStudio.app`（アドホック署名）。
- Info.plist の手書きは文法ミスが起きやすい（plist は XML）→ Mac 側で `plutil -lint Info.plist` で検証する手順を README に書くこと。

**署名なしローカルビルド**:

- `swift build` 経路: 署名なしのまま動く（ローカル生成物には quarantine 属性が付かないため Gatekeeper の検査対象外）。念のためバンドル化時にアドホック署名する。
- xcodebuild 経路: `xcodebuild CODE_SIGN_IDENTITY="-" CODE_SIGNING_ALLOWED=NO build` またはプロジェクト設定で Signing & Capabilities を「Sign to Run Locally」（=アドホック）に。DEVELOPMENT_TEAM は空。
- Gatekeeper 対策: 配布（DL）しない前提なので基本不要。quarantine が付いたファイルは `xattr -d com.apple.quarantine <path>` で解除（README に載せる程度でよい）。
- サンドボックス / App Sandbox entitlement は使わない（App Store 配布非対象。ファイル選択を自由にするためにも無しの方が楽）。

**macOS 14/15 の Deprecated API 落とし穴（async load 移行関連）**:

- AVAsset 同期プロパティ全般が macOS 13+ で deprecated: `duration`, `tracks`, `naturalSize`, `metadata`, `commonMetadata`, `isPlayable`, `isExportable`…。**これらへの直アクセスを 1 行でも書くと警告（将来のコンパイルエラー火種）**。design.md §7.1 通り load API のみで統一。
- AVAssetTrack も同様: `timeRange`, `naturalSize`, `preferredTransform`, `nominalFrameRate`, `mediaType`…。必ず `track.load(.xxx)`。
- `AVAssetExportSession.exportAsynchronously` は macOS 15+/iOS 18+ で新しい `export(to:as:)` async API に置き換えが進んでいる。target 14 では旧 API で実装（警告の可能性あり・動作する）。**未確認**: 警告が出る条件と新 API の正確なシグネチャ。
- Vision 旧 API（VN*）は macOS 14+/iOS 17+ で deprecated（新 Swift-native API に移行中）。旧 API で統一（§5 参照）。
- 逆に「deprecated ではないのに古い」もので使ってよいもの: AVAssetReader（同期 API・非 deprecated）、CMSampleBuffer 系、AVComposition insertTimeRange。
- `AVAssetImageGenerator` の `videoComposition` 設定は現在も有効。
- SwiftUI でのファイル選択: `fileImporter`（SwiftUI・macOS 11+）でも `NSOpenPanel`（AppKit ブリッジ）でも可。**NSOpenPanel の方が挙動が安定**（複数選択・開き直し含む）だが AppKit 依存が増える。フェーズ1は fileImporter で十分だが、D&D 対応は NSViewRepresentable が別途必要（design.md §8）。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- SwiftUI App ライフサイクル（App protocol / Scene）: https://developer.apple.com/documentation/swiftui/app
- Package.swift の構造: https://developer.apple.com/documentation/xcode/creating-a-swift-package-with-xcode
- SwiftPM と Xcode の連携（Package.swift を開く）: https://developer.apple.com/documentation/xcode/package-manager
- xcodebuild の署名設定（CODE_SIGNING_ALLOWED など）: https://developer.apple.com/documentation/xcode/build-settings-reference
- codesign（アドホック `-`）: https://developer.apple.com/documentation/security（codesign の man page）
- Gatekeeper / quarantine: https://developer.apple.com/documentation/security/gatekeeper-and-notarization
- XcodeGen（サードパーティ・Apple 公式ではない）: https://github.com/yonaskolb/XcodeGen

### 未確認事項

- 【未確認】`swift build` でビルドした SwiftUI アプリが .app バンドルなしで起動したときの実際の不具合範囲（メニュー・キーボードショートカット等。既知の挙動だが Mac で確認）
- 【未確認】Xcode で Package.swift を開いた状態の ⌘R 実行で GUI アプリが正しく動くか（Xcode が自動補完する範囲）
- 【未確認】Swift 5.9 / Xcode 15 と macOS 15 SDK の組合せで、旧 API の deprecation 警告がエラー化しないか（build settings の `-warnings-as-errors` を使わなければ問題ないはず）
- 【未確認】XcodeGen の現在のバージョンと project.yml スキーマ（本書執筆時の記憶ベース）

---

## 9. AI 連携（外部 AI との JSON 入出力）

### 方針（design.md §7.8 スキーマをそのまま採用）

- Codable で定義する構造の考慮点:

| 考慮点 | 方針 |
|---|---|
| 時間の持ち方 | **すべて秒（Double）**。CMTime や Date 型を payloads に入れない。`createdAt` のみ ISO8601 文字列 |
| ID 紐付け | `mediaId` は UUID 文字列（Codable は UUID を自動文字列化）。アプリ内 MediaItem.id と一致させる |
| 日付エンコード | `Date` を使う場合のみ `JSONEncoder.dateEncodingStrategy = .iso8601`。ただし **ISO8601DateFormatter は既定では小数秒を解釈しない**（`withFractionalSeconds` 要）。確実さ優先なら `createdAt` は `String` で持ち、書き込み時に `ISO8601DateFormatter().string(from:)`、読み込み時は String のまま使う（アプリ側で日付を必須としない） |
| 未知キー | Decodable は未知キーを自動無視する → 外部 AI が自由に追記できる。`meta.note` を自由記述用に設けているので追記先は明示されている |
| 欠損フィールド | `scores` 等は `Optional` でデコードし、decode 後にフォールバック補正（score で埋める）。**デコード直後に非 Optional へ正規化**して以降の処理を単純にする |
| 数値のゆらぎ | 外部 AI が `0.87` と `1` を混ぜても Double で受けられる（JSON の整数は Double にデコード可） |
| 日本語理由文 | `[String]`（reasons）。JSONEncoder は UTF-8 をそのまま出力するのでエスケープ問題なし |
| 長大配列 | beats（5 分曲で約 640 要素の Double 配列）→ ファイルサイズは数 KB 程度で問題なし |
| バージョニング | `version: Int` を最上位に置く。将来 v2 でも v1 を読めるように decoder は version を見て分岐できる形に |
| エラー時 | design.md 通り、mediaId 不明は warnings に積んで除外（throw しない）。JSON 文法エラーのみ throw |

- 読み込み側の安全策: `readJSON` は (1) JSON 文法エラー → throw、(2) 構造は合うが値が壊れている（例: end < start、score が 0〜1 外）→ 正規化 or warnings、の 2 段構え。**外部 AI の出力は常に「ある程度間違う」前提**で設計する。
- 書き出し: `JSONEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]`（人間・AI 両方読みやすい）。`exportedAs` のような派生フィールドは作らない。

### 根拠・出典（※URLは記憶に基づく・未アクセス）

- Codable / JSONEncoder / JSONDecoder: https://developer.apple.com/documentation/foundation/jsonencoder 、https://developer.apple.com/documentation/foundation/jsondecoder
- UUID の Codable（文字列としてエンコードされる挙動）: https://developer.apple.com/documentation/foundation/uuid
- ISO8601DateFormatter（withFractionalSeconds）: https://developer.apple.com/documentation/foundation/iso8601dateformatter

### 未確認事項

- 【未確認】なし（本項は Pure Swift Foundation の範囲で、記憶の信頼度が高い）。強いて挙げるなら外部 AI（はやちゃん）側が UUID を確実に生成・保持できるかは運用側の確認事項。

---

## 10. 実装時の注意（Linux で検証できないためコンパイルが通ることを最優先に慎重に書くべき箇所）

**コンパイルリスクが高い API（型名・引数が変わりやすい / 記憶の信頼度が中程度のもの）**:

1. **`vDSP.FFT` / `vDSP.DFT` の Swift ラッパ**（最高リスク）。シグネチャ未確認 → **不使用**。古典 C API（`vDSP_create_fftsetup` / `vDSP_fft_zrip` / `vDSP_fft_zip` / `vDSP_ctoz`）で書く。
2. **`vDSP` の細かい Swift オーバーロード**: `vDSP.convolve`、`vDSP.variance`、`vDSP.clip`、`vDSP.magnitude`、`vDSP.rms`、`vDSP.window` は正確な名前・引数が未確認 → 使わない。**使ってよい確実どころ**: `vDSP.add / subtract / multiply / divide / maximum / minimum / sum / dot / mean / meanSquare / sumsq / abs / sort`（いずれも長年存在）。分散は `meanSquare - mean^2` で自作、ハニング窓は自前ループ、RMS は `sqrt(sumsq/n)`。
3. **Vision の新 Swift-native API**（`DetectFaceRectanglesRequest` 等の大文字始まり型）: シグネチャ未確認 → 不使用。旧 `VNDetectFaceRectanglesRequest` + `VNImageRequestHandler` + `perform(_:)` で統一（deprecated 警告は許容）。
4. **`AVAssetExportSession` の進捗・新 export API**（`export(to:as:)`、`exportProgress`）: 未確認 → `exportAsynchronously` + `withCheckedThrowingContinue` の旧方式に統一。`progress` プロパティ参照は `if let p = session.progress` 的な素通しで書き、Mac で警告確認。
5. **CGBitmapContext の bitmapInfo 定数**（`premultipliedFirst.rawValue | byteOrder32Little.rawValue` の組合せ）: 誤ると実行時に nil（`!` でクラッシュ）。CIImage 経由の合成なら多少ズレても色変換されるが、`makeImage()` が nil を返す組合せは避けたい → 生成直後に `guard let img = ctx.makeImage() else { throw }` で防御。
6. **`kCVPixelBufferPixelFormatTypeKey as String` などのキー文字列**: AVAssetReaderTrackOutput は pixel buffer キー、AVAssetReaderAudioMixOutput は音声設定キー（AVFormatIDKey 等）。混同しない。
7. **`AVMutableVideoComposition.customVideoCompositorClass` の代入形**: `= HighlightCompositor.self`（クラスそのもの）。型は AnyClass? 系。
8. **CMSampleBuffer / CVPixelBuffer の C 関数群**: 引数のポインタ型（`UnsafeMutablePointer<UInt8>?` 等）の取り違えが起きやすい。`CVPixelBufferGetBaseAddress` は `OpaquePointer?` → `assumingMemoryBound(to: UInt8.self)` で扱う。
9. **`AVAudioPCMBuffer(format:frameCapacity:)` の失敗系**: failable init（Optional）→ `guard let buffer = ... else { throw }` 必須。
10. **CMTime の扱い**: `CMTimeGetSeconds` は invalid で NaN を返す。全経路で `time.isValid` チェック or `seconds.isFinite` チェックを入れる。
11. **`kCMPersistentTrackID_Invalid`**: 型は `CMPersistentTrackID`（Int32 系）。`preferredTrackID:` 引数にそのまま渡せる。
12. **Swift 6 strict concurrency**: 有効化しない（§8）。`@Sendable` クロージャの要求も Swift 5 モードなら緩い。`Task { }` 内でのキャプチャに気を付ける程度でよい。

**実行時エラー（コンパイルは通るが動かない）になりやすい箇所**:

- instructions が全時間をカバーしていない → プレビュー真っ黒／ランタイムエラー。
- カスタムコンポジタの `startRequest` で `finish(...)` を呼び忘れる → デッドロック。早期 return のパスでも必ず `finish(with:)` or `finishFailed(withCompleteRequest:)` 系を呼ぶ。
- AVAssetReader の `copyNextSampleBuffer` が nil を返した後のループ継続 → status チェックと併用。
- Application Support フォルダの未作成 → プロキシ書き出し失敗（§3）。
- 音声 reader と映像 reader を 1 つの AVAssetReader に混ぜて順序を期待する → 別 reader に分ける。

**build 通し方の運用ルール（builder への指示）**:

- 未確認 API は 1 行も書かない。代替が存在するなら必ず「確実どころ」を使う。
- 型推論に頼りすぎない（明示型注釈を付ける。Linux で検証できない = 推論エラーの発見が遅れる）。
- 新規ファイル追加時は design.md §5 の型契約を壊さない（壊すなら design.md 更新が先）。

---

## 11. design.md「§11 未決事項」への回答まとめ

| design.md §11 の未決事項 | 本書の回答 |
|---|---|
| 縦動画（GoPro 360°由来の縦回転）のプロキシ生成挙動 | プリセットは preferredTransform を自動考慮し、縦長の 720x1280 相当で出ると推定（§3）。ただし公式明記は未確認 → **プロキシ生成後に再 probe して実際の displaySize を記録する実装にする**。解析の 64x36/36x64 判断も記録値から決める |
| AVAssetExportSession プリセットとカスタム videoComposition の併用可否 | **併用可能（確定）**。exportSession.videoComposition / audioMix に設定するだけ。AVAssetReader+Writer 方式への切り替えは不要（§7）。出力サイズは renderSize で決まる点だけ Mac で 1 本テスト |
| Vision 顔検出の Neural Engine 自動利用 | **未確認**（Apple は計算先を公式に明示していない）。ただし faceFPS=3 の間引き実行なら CPU でも十分軽く、**設計は変わらない** → 不問のまま進める |
| 5.3K 元ファイルの `AVAssetExportPresetHEVCBestQuality` での書き出し性能 | 未確認（実機測定が必要）。Apple Silicon の VideoToolbox は高解像度 HEVC HW エンコードに対応していると考えられるが、AVAssetExportSession プリセット経由での 5.3K 元解像度維持書き出しの成否・速度は Mac で実測する。UI 側の「5.3K は FHD 選択を推奨」の注記は維持が妥当 |

**design.md への修正提案（本調査による・優先度順）**:

1. §7.3 音声解析: AVAssetReader の CMAudioSampleBuffer 直読みは実装量が多くミスしやすい → **「AVAssetExportPresetAppleM4A で音声抽出 → AVAudioFile」をフェーズ1の本命にする**提案（§5 参照）。AVAssetReader 直読みはフェーズ2。
2. §7.4: ハニング窓は自前計算、FFT は古典 C API、と明記する（§6 の通り。`vDSP.createFFT` 等の名前を設計書に書かない）。
3. §10: 「vDSP.DFTcomplex など」の記載は削除し「vDSP.FFT / vDSP.DFT の Swift ラッパは未確認につき不使用」に置き換え（§10 の通り）。
4. §7.7: 「縦動画はプリセット 1080 で…」の懸念は renderSize 自前計算で解決する旨を追記（§7 の通り）。

---

## 12. 未確認事項一覧（実装リスク順）

1. 【高】`vDSP.FFT` / `vDSP.DFT` Swift ラッパのシグネチャ → **不使用決定済み**（古典 C API で代替）
2. 【高】`session.progress` / 新 export API（macOS 15）の正確な移行状況 → 旧 API で進め、警告は許容
3. 【高】カスタム videoComposition 併用時の出力解像度が renderSize で決まる点の最終確認 → Mac で 1 本書き出しテスト必須
4. 【中】Vision 旧 API の macOS 14 以降での動作（deprecated のみで動くはず）→ 1 回実行確認
5. 【中】縦動画の 720p プロキシの縦横規則 → 再 probe で吸収する設計で影響排除
6. 【中】5.3K HEVCBestQuality 書き出しの性能 → 実機測定（FHD 推奨の UI 注記で回避可）
7. 【低】swift build 産 GUI バイナリの .app 外起動の不具合範囲 → バンドル化スクリプトで回避済み設計
8. 【低】XcodeGen project.yml の現行スキーマ → 使用する場合のみ確認
9. 【低】シーン分割しきい値の最適値（3σ・absoluteFloor）→ 実機調整

---

（本書のすべての「未確認」は、Mac 上での最小実装テストで確認してから design.md を更新する運用を推奨する）
