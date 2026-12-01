# 実行サマリー: 行方不明者の網羅収集（ボードタスク id 13）

- 実行日: 2026-12-01
- 担当: researcher（親セッションが Web 取得を代行。チーム役割に沿って進行）
- 対象: 47都道府県警察の公開捜査（行方不明者公表）＋直近の未解決報道事例
- 詳細な進捗台帳: `research/progress.md`／URL候補一覧: `research/url-candidates.md`

## 実行結果（ひとことで）

- **persons.json への新規登録: 0件**（既存1件・横浜の事例は変更なし）
- 理由: 取得手段（Web リーダー）に重大な制約があり、**47県のページURL発見が今回の主ボトルネック**になった。
  掲載詳細（氏名・年齢等）が PDF の県は今回読めないため、登録まで至らなかった
- 一方で、**次回以降の実行を高速化する成功パターン（robots.txt → sitemap.xml → 公表ページ）を確立**し、
  1県（秋田）で公表ページのURLと掲載状況（6件・PDF）まで確定した

## 調査済みの県（今回）

| 県 | 到達点 | 事実 |
|---|---|---|
| 北海道 | robots 確認・トップページ確認 | robots は一般ボットに Disallow なし。sitemap.xml／sitemap_index.xml は 404（XML無し）。行方不明者ページのURLは未特定 |
| 宮城 | robots・トップページ確認 | robots は /choumon/ のみ不許可。sitemap.xml は 404。トップに「情報提供のお願い」セクションあり（URLは未特定） |
| 秋田 | **公表ページ到達** | `https://www.police.pref.akita.lg.jp/kenkei/inform/missing`（行方不明者公開コーナー）。**公開捜査6件**（由利本荘署R3年9号／仙北署R1年18号・H27年20号／大館署H29年43号／秋田東署H28年21号／能代署R7年8号）を確認。**詳細はPDF内につき読めず・未登録** |
| 青森 | 接続失敗 | police.pref.aomori.lg.jp がリーダー経由で接続エラー（ドメイン要確認） |
| 岩手 | 接続失敗 | police.pref.iwate.jp が接続エラー（ドメイン要確認） |
| 山形 | 接続不可 | police.pref.yamagata.yamagata.jp が接続エラー（2回試行）。ドメイン自体の要確認 |
| 福島 | 接続不可 | police.pref.fukushima.lg.jp が接続エラー（4回試行）。サイト側の問題か geoブロックの可能性 |

## 環境の実測（今回の学び・次回に活かす）

1. Web リーダーは出力に**リンクURLを含まない**。nav からの遷移・HTMLサイトマップからの発見は不可
2. **成功パターン**: robots.txt の `Sitemap:` 行 → sitemap.xml が「素通しテキスト」として返る県はURL一覧が取れる
   → 行方不明者ページを特定 → 本文取得（秋田で実証。秋田のCMSは「assets/front」系）
3. **geoブロック仮説（最重要）**: 成功ホスト（北海道・秋田・宮城・47news・example.com）と失敗ホスト
   （青森・岩手・福島・山形・茨城・栃木・警察庁・archive.org）の分離が、地方性では説明できない。
   **サイト側の海外IP拒否（geoブロック）の差の可能性が高い** → geoブロック県はこの環境からは
   取得不可の可能性があり、日本国内からの取得手段（ランナー側環境など）での実行が必要
4. 検索エンジン・CDX API・Wikipedia日本語記事はリーダーの URL 形式チェックまたは robots で不可
5. WebSearch/WebFetch/curl/node/npm はこの環境では承認必須で実行不可。検証は jq のみ（インライン式のみ可）
6. 並行リクエストはまとめて失敗しやすい。1リクエスト×60秒以上の間隔が有効
7. 47news は robots.txt（2026-04-09更新）で AIボット全不許可 → 前回レポート §8.2 の報道系経路は閉じた。
   **報道ベースの追加分（二次募集）は今回未着手**
8. PDF（公開捜査の詳細がPDFの県）は今回の環境では読めない

## 検証結果

- persons.json は**今回変更していない**（1件のまま）。
  変更前の状態で `jq` による静的検証（必須フィールド・URL形式・status値・id形式）を実施し問題なし
- `npm run validate` / `npm test` は本環境で node 実行が承認必須のため**未確認**。
  データ変更がないため前回確認（2026-12-01・28件全通過）から変わらないはずだが、
  ランナー側で再実行して確認してほしい

## 残作業（次回への引き継ぎ）

1. 秋田の6件: PDF読取ができる環境で氏名・年齢・行方不明日等を抽出して登録
2. ブロック①残り（北海道・青森・岩手・山形・福島）とブロック②〜⑥: 未着手。
   まず各県の robots.txt 1リクエストで取得可否（geoブロック判定）を確認し、
   取得可なら robots.txt → sitemap.xml → 公表ページの順で進める。
   **geoブロック県は日本国内からの取得手段が必要**（今回の環境からは接続不可）
   青森・岩手・山形はドメイン自体の確認から
3. ブロック②〜⑥（関東・甲信越／中部／近畿／中国・四国／九州・沖縄）: 未着手。
   `research/url-candidates.md` に記憶ベースのURL候補（要確認）を用意済み
4. 北朝鮮拉致特設リスト（警察庁・内閣官房、秋田は県警内に特設ページあり）との重複排除
5. 報道ベースの未解決事例の収集（47news 不使用の代替経路の検討）
6. 詳細手順は `research/progress.md` の「実行環境メモ」参照

## 成果物の場所

- `apps/missing-persons-dashboard/research/progress.md` — 県別の進捗台帳
- `apps/missing-persons-dashboard/research/url-candidates.md` — 47県のURL候補（要確認）
- `apps/missing-persons-dashboard/research/check-persons.jq` — jq版のスキーマ検証（参考実装）
- `apps/missing-persons-dashboard/research/execution-summary.md` — このファイル
- GitHub への反映はランナー（はやちゃん）が行う（リポジトリ `Kazuya0628/ai-team-deliverables` の `apps/missing-persons-dashboard/research/`）
