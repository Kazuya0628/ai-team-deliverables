# highlight-studio — ビルド手順（Mac mini 用）

GoPro Quik スタジオ風の自動ハイライト編集アプリ（macOS ネイティブ）。動画を取り込むとハイライト区間を自動抽出し、音楽のビートに同期した自動編集を MP4 で書き出せます。ハイライト候補は AI 連携用の JSON として書き出し・読み込みも可能です。

- 仕様の詳細: [docs/design.md](docs/design.md)（設計書・§9 ビルド構成）
- 技術調査の経緯: [docs/research.md](docs/research.md)（§8 アプリ構成・ビルド）

> **検証ステータス（確定前の文書です）**: 本 README は Mac でのビルド検証が未実施の状態で作成した初版です。アプリ本体（`Sources/` 配下）の文法確認は Linux 開発 VM で行いましたが、macOS アプリのビルドと実機動作は確認できていません。**Mac mini で本書の手順を実行することが初回確認を兼ねます。**

## 1. 動作要件

| 項目 | 要件 |
|---|---|
| Mac | Apple Silicon（M4 を想定） |
| macOS | 14 Sonoma 以降 |
| Xcode | 15 以降。経路2（SwiftPM）は Xcode 付属の Command Line Tools のみでも可 |
| Apple ID / Developer Program | 不要（署名はアドホック `CODE_SIGN_IDENTITY = "-"`） |

- バンドル ID: `com.aiteam.highlightstudio`
- Swift 言語モード: 5.0（Package.swift は tools-version 5.9）
- 最低デプロイターゲット: macOS 14.0
- 外部ライブラリ依存なし（システムフレームワークのみ）

## 2. ビルド手順（3 経路）

### 経路1: Xcode で開く（推奨）

`HighlightStudio.xcodeproj` は同梱されていません。初回に生成ツールを実行して作成します。

```bash
# 1. プロジェクトフォルダへ移動
cd HighlightStudio

# 2. Xcode プロジェクトを生成（出力の最後に "self-verification OK" があることを確認）
python3 tools/gen_xcodeproj.py

# 3. Xcode で開く
open HighlightStudio.xcodeproj

# 4. Xcode 左上の ▶ ボタン（⌘R）でビルド＆実行
```

- 署名は生成されるプロジェクトに「Sign to Run Locally」相当（アドホック・`CODE_SIGN_IDENTITY = "-"`）が設定済みのため、Developer アカウントの設定は不要です。
- 生成ツールは `Sources/` 配下の .swift 一覧から決定論的にプロジェクトを作ります。実行のたびに同じ内容が出力され、再実行は安全です。

### 経路2: SwiftPM でビルド（Xcode 無しでも可）

```bash
# 1. プロジェクトフォルダへ移動
cd HighlightStudio

# 2. デバッグビルドでコンパイル確認（"verify: swift build OK" と出れば成功）
bash scripts/verify.sh

# 3. リリースビルドを行い build/HighlightStudio.app に梱包
bash scripts/make_app_bundle.sh

# 4. 起動
open build/HighlightStudio.app
```

- `swift build -c release` 単体でもビルドは可能です（その場合は .app バンドルは作られません）。
- スクリプトは実行可能ビットが立っていない可能性があるため、`bash scripts/verify.sh` のように bash 経由で呼ぶのが確実です。`chmod +x scripts/*.sh` としておけば `./scripts/verify.sh` の形式でも実行できます。

### 経路3: XcodeGen（任意）

`xcodegen` がインストールされていれば `project.yml` からプロジェクトを生成できます（未インストールの場合は `brew install xcodegen`）。

```bash
cd HighlightStudio
xcodegen generate
```

## 3. ソース一覧が変わったとき

`Sources/` 配下に .swift ファイルを追加・削除・移動したら、`python3 tools/gen_xcodeproj.py` を再実行してください。決定論的生成のため再実行は安全です（ソース一覧が同じならバイト単位で同じ出力になります）。経路2（SwiftPM）では `Package.swift` が `Sources/` 配下をまとめて扱うため、再実行は不要です。

## 4. 検証用スクリプト

| スクリプト | 内容 |
|---|---|
| `scripts/verify.sh` | `swift build`（デバッグ構成）を回してコンパイルが通るか確認する |
| `scripts/make_app_bundle.sh` | `swift build -c release` の成果物を `build/HighlightStudio.app` に梱包する。Info.plist のコピー、PkgInfo の生成、アドホック codesign を行う（署名に失敗しても警告のみで続行） |

## 5. 初回起動時の注意

- **Gatekeeper**: ローカルでビルドした .app には基本 quarantine 属性が付かないため、そのまま開けます。どこかからダウンロードした .app を開けない場合は次のコマンドで属性を外してください。

  ```bash
  xattr -d com.apple.quarantine /path/to/HighlightStudio.app
  ```

- **ファイルアクセス許可**: 動画や音声ファイルの保存場所によっては、macOS のアクセス許可ダイアログ（TCC）が表示されることがあります。「許可」を選んでください。

## 6. 使い方（v0.1 の操作フロー）

1. サイドバーの「動画を追加」で GoPro の MP4 を読み込む（プロキシは自動生成）
2. 「解析実行」でハイライト候補を抽出する（進捗が表示される）
3. 必要に応じて「曲を追加」で音楽を読み込み、ビートを検出する（任意）
4. 「自動編集」で候補区間をビート同期でタイムラインに配置する
5. タイムラインで手動調整する（トリミング・並べ替え・削除）
6. 「書き出し」で MP4 を保存する（コーデック H.264/HEVC と解像度を選択）

**AI 連携**: 候補区間（スコア・理由つき）を JSON で書き出せます。逆に、外部 AI が作成した JSON を読み込んで候補として取り込むこともできます（「AI連携…」ボタン）。

## 7. トラブルシューティング

- **`gen_xcodeproj.py` が失敗する**: ターミナル出力に `[verify] ERROR: ...` がないか確認してください。ツールは生成後に自己検証を行い、失敗時は非ゼロで終了します。エラー内容を確認してから再実行してください。
- **`swift build` がエラーになる**: macOS SDK のバージョンを確認してください（macOS 14 以降の SDK が必要）。`xcode-select -p` で選択中のツールチェーンを確認できます。
- **プロキシの保存先**: `~/Library/Application Support/HighlightStudio/Proxies/`（元動画ごとに 720p H.264 を生成）
- **deprecated 警告が出る**: Vision の旧 API（`VN*` 系）と `AVAssetExportSession` の旧エクスポート API は、macOS 14 ターゲットで動作実績のある旧 API を意図的に使用しています。警告は出ますがビルドは通ります。
- **Info.plist を手で編集した場合**: `plutil -lint Info.plist` で文法を検証できます。

## 8. 開発環境の注記

この成果物は Linux 開発 VM 上で開発・文法確認を行いました。**Linux では macOS アプリのビルド検証ができない**ため、`swift build`・Xcode ビルド・実機動作の確認は Mac mini 側で行う前提です（冒頭の検証ステータスの通り、Mac でのビルド検証は未実施です）。

Mac での初回確認は、次のチェックリストに沿って行ってください。

```bash
# 1. コンパイル確認
cd HighlightStudio
bash scripts/verify.sh

# 2. .app の作成と起動
bash scripts/make_app_bundle.sh
open build/HighlightStudio.app

# 3. 動作確認（1 本の動画で一連の流れを通す）
#    - 動画を追加 → プロキシ生成 → 解析実行
#    - 自動編集 → タイムラインで 1 クリップ手動調整
#    - 書き出し（MP4）→ 保存したファイルが再生できること
```

確認結果は worklog.md への追記と、必要に応じた本 README の修正で反映してください。
