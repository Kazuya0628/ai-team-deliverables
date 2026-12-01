# highlight-studio 実行サマリ（v0.1.0・確定前）

作成日: 2026-12-02（担当: writer）。対象: apps/highlight-studio — GoPro Quik スタジオ風 自動ハイライト編集アプリ（macOS ネイティブ / Swift）。
読者は「これから Mac mini でビルド・動作確認する方」と、はやちゃん（Muse）を想定しています。
**本書は確定前の文案です。** Mac でのビルド検証が完了するまで、内容は仮として扱ってください。

関連文書:

- ビルド手順: README.md（Mac mini 用・135行）
- 設計契約: docs/design.md（v0.1.0。§5 型契約・§6 サービス契約）
- 技術調査: docs/research.md（出典 URL は記憶ベース・未アクセスの但し書きあり。§8 参照）
- 作業履歴: worklog.md（2026-12-01〜12-02 の [highlight-studio] エントリ）

---

## 1. 検証ステータス（最初にお読みください）

- **統合検証（契約照合・シンボル衝突・呼び出し整合）と独立レビューは実施済みです。**
- ただし **`swift build` によるコンパイル通過の確認は Mac mini 側で行う前提**です。この開発 VM は Linux で swift が無いため、コンパイル検証ができません。
- 実機動作・ビート検出・書き出しも未確認です。Mac mini でのビルドと動作確認が「初回確認」を兼ねます（手順は README.md を参照）。

## 2. 成果物一覧

apps/highlight-studio/ 配下に以下を配置しています。

- **Sources 20ファイル・4,361行**（2026-12-02 修正後の実測。内訳: App 2 / Engine 11 / Player 2 / Views 5）
  - App: AppState.swift（377行・修正で +2）・HighlightStudioApp.swift
  - Engine: Models / Import（ImportService・ProxyService）/ Analysis（AnalysisEngine）/ Audio（AudioAnalysisService）/ Timeline（Document・AutoEditEngine・CompositionBuilder）/ Compositor（HighlightCompositor）/ Export（ExportService）/ Exchange（ExchangeService）
  - Player: PlayerController・PreviewPlayerView
  - Views: ContentView・SidebarView・TimelineView・HighlightsListView・Sheets
- **README.md**（135行）: Mac mini 用ビルド手順書
- **docs/design.md**: 設計書 v0.1.0。2026-12-02 に xcodeproj 関連の文言を修正（本書 §4 の修正3 参照）
- **docs/research.md**: researcher による技術調査
- **HighlightStudio/Package.swift**（SwiftPM 用）・**project.yml**（XcodeGen 用・任意）・**Info.plist**（.app 化用）
- **HighlightStudio/scripts/**: verify.sh・make_app_bundle.sh の2件
- **HighlightStudio/tools/gen_xcodeproj.py**: ソース一覧から Xcode プロジェクトを生成するツール
- .gitignore

**`HighlightStudio.xcodeproj` は未生成です。** Mac 側で初回に `python3 tools/gen_xcodeproj.py` を実行して生成してください（README の経路1どおり。決定論的生成のため再実行は安全です）。

## 3. 統合検証の結果（builder・reviewer が独立に実施）

1. **契約照合**: design.md §5 の型 9 個・§6 のサービス 8 本を実装と突き合わせ → **完全一致・違反 0 件**（プロパティ名・型・既定値・引数ラベル・async/throws 有無まで一致）
2. **シンボル衝突**: トップレベル型 43 個＋private 定義 6 個で重複 **0 件**。`@main` は 1 か所のみ
   - SwiftUI 標準の `TimelineView` と同名のアプリ内型がありますが、呼び出しは無引数の `TimelineView()` でアプリ内型に解決されるため問題ありません（該当ファイルの先頭に注意書きあり）
3. **呼び出し整合**: Engine 8 サービスの全呼び出しと、Views→AppState の約 60 参照を確認 → **未定義参照なし**
4. **括弧バランス**: 全 20 ファイルで中括弧の開閉数が一致

## 4. レビュー結果と修正（2026-12-02 実施・3件）

reviewer の指摘を受け、builder が 3 件を修正しました。いずれも最小限の変更で、design.md の型契約（§5・§6）は 1 文字も変更していません。

### 修正1【高】AudioAnalysisService.swift:41 — FFT の log2n を 11 → 10 に修正

- 旧値（log2n=11 ＝ 2048 点）では 2048 complex 変換に対し split バッファが 1024 Float ずつしかなく、境界外アクセス（ヒープ破壊・クラッシュ）の恐れがありました。
- windowSize=1024 に対応する log2n=10 へ変更し、binCount=513（N/2+1）と整合させました。
- 修正後は FFT 経路（setup → ctoz → fft_zip → vdist）の整合を確認済みです。

### 修正2【高】AppState.swift exportVideo — 書き出し解像度が反映されていなかった問題

- 値コピーした `exportDocument` に、シートで選択した `exportResolution` を反映するようにしました。
- 旧実装ではピッカーの選択が無効で、「元の解像度」を選んでも常に fullHD で書き出される状態でした。

### 修正3【中】design.md §3・§9 — xcodeproj の文言を実態どおりに修正

- 「xcodeproj 生成済み・同梱」という文言を「**未生成。初回に Mac 側で gen_xcodeproj.py で生成**」に修正しました（README・実ファイル構成と矛盾していたため）。
- §5・§6 の契約部分は変更していません。

## 5. 修正しなかった既知事項（将来課題）

reviewer が指摘したうち、実害が限定的と判断して修正していない項目です。推測を含む箇所は「恐れ」「未確認」と表記しています。

### 【中】CompositionBuilder の映像トラック偶奇割り当て（CompositionBuilder.swift:122 付近）

- 中間クリップを約 1 秒未満にトリミングすると、クリップ i と i+2 が同一トラックで重なり `insertTimeRange` が throw する恐れがあります。
- ただし `try` で throw するため `makeComposition` 全体がエラー終了（フェイルファスト）となり、**クラッシュではありません**。AVFoundation 側の失敗形態は Mac 未確認です。

### 【低】設計書と実装の差異（実装は research.md 準拠）

- §7.3 正規化順序: 実装は「各指標を min-max 正規化 → 重み付き和」（research.md §5 と同じ方式。design.md の「全体で1本」と食い違い）
- §7.5「音楽の長さに合わせ」は未実装（音楽はタイムライン長で打ち切り）
- §7.9「ドキュメント変更時の自動再構築」は trim/move/delete で省略（手動の「プレビュー再構築」ボタンで代替）
- original 解像度の上限が「短辺 2160」のため、縦動画では縦辺が 2160 を超え得る（縦 4K ソースで 2160x3840 出力の可能性）

### 【低】その他の細かい項目

- faceFPS の実効値が約 4fps（設計値 3fps の近似。`Int(8/3) = 2` 間引きによるもの）
- `AppState.updateClip` が UI から未呼び出しの死にコード
- 解析設定シートで minSegment > maxSegment を設定可能（クラッシュはしないが意味が逆転する）
- BPM 範囲チェックの非対称（lag 範囲は BPM≈184 まで許すが、採用チェックは 60〜180 でフォールバック）
- `ExchangeService.writeJSON` の music.path が常に null（BeatInfo 契約に URL が無いため）
- `AutoEditEngine.Options.snapToBeats` が未参照（常に拍スナップ有効＝既定 true と同等の挙動）
- テロップ用 `textImageCache` が無制限に成長し得る（長時間セッションでメモリを消費）

### Swift 5 言語モードの並行性リスク（警告の可能性・断定なし）

- `PlayerController.deinit` の非分離アクセス
- ExportService の進捗ポーリング Task が非 Sendable な `AVAssetExportSession` をキャプチャ
- `HighlightCompositor.renderContext` がロック無しで共有

## 6. Mac mini 側で確認すべきこと（未確認リスト）

ビルドから順に確認してください。結果は worklog.md への追記と、必要に応じた README の修正で反映する想定です。

```bash
cd HighlightStudio
bash scripts/verify.sh              # 1. コンパイル確認（swift build）
python3 tools/gen_xcodeproj.py      # 2. Xcode プロジェクト生成 → Xcode 15 で開く
bash scripts/make_app_bundle.sh     # 3. .app を作成して起動し動作確認
```

- [ ] `swift build` / Xcode ビルドの通過。Vision の VN* 系・`AVAssetExportSession` 旧 API の deprecation 警告は出る可能性がありますが、意図的な旧 API 使用のため**警告でビルドは通る見込み**です（README §7 にも記載済み）
- [ ] 修正後のビート検出（Log2N=10 化）の実挙動（BPM 精度・拍位置）
- [ ] original 解像度での書き出しの実機確認
- [ ] `gen_xcodeproj.py` の実行と、生成物を Xcode 15 で開けるか
- [ ] プリセット＋カスタム videoComposition 併用時の出力解像度（design.md §11 の未決事項のまま）
- [ ] 縦動画のプロキシ縦横
- [ ] 5.3K HEVC（HEVCBestQuality）の書き出し性能
- [ ] .app バンドル実行時の Space・Delete ショートカット

## 7. GitHub 反映について

- **GitHub には未反映です**（タスク指示によりチームは反映せず、別途ランナーが反映します）。
- 反映対象の候補:
  - 修正のあった既存 3 ファイル: `HighlightStudio/Sources/Engine/Audio/AudioAnalysisService.swift`、`HighlightStudio/Sources/App/AppState.swift`、`docs/design.md`
  - 新規: 本書（`apps/highlight-studio/SUMMARY.md`）

## 8. 資料の取り扱い上の注意

- docs/research.md の出典 URL は記憶ベース・未アクセスの但し書き付きです。URL の一次確認は未実施です。
- research.md の「未確認」タグの箇所を前提とした断定は、本書・実装ともに行っていません（実装は design.md §10 の安全策に従い、未確認の新しめ API を避けています）。
- 実装の詳細は docs/design.md（契約）、ビルド手順は README.md、経緯は worklog.md を参照してください。
