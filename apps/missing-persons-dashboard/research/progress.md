# 行方不明者データ網羅収集 進捗（ボードタスク id 13）

- 実行日: 2026-12-01（初回）／2026-12-02（2回目: 秋田のPDF抽出に成功・3件登録）
- 方針: 47都道府県警察の公式サイトを地域ブロックごとに調査。
  1. robots.txt を確認（Disallow パスにはアクセスしない）
  2. 行方不明者の公表ページ（公開捜査・情報提供呼びかけ）を特定
  3. 掲載事例（氏名・年齢・性別・日時・場所・出典URL）を抽出して `candidates.json` にためる
  4. ブロック単位で `site/data/persons.json` に反映（重複は氏名＋missing_date で判定）
- ブロック構成: ①北海道・東北 ②関東・甲信越 ③中部（北陸・東海） ④近畿 ⑤中国・四国 ⑥九州・沖縄

## 拉致特設リストとの重複排除（2026-12-02 実施・タスク④）

- **秋田県警の特設ページ（到達・取得成功）**: `https://www.police.pref.akita.lg.jp/kenkei/inform/abduction`
  （「拉致の可能性を排除できない事案に係る方々」警備部外事課・2020-07-01設置、コンテンツ番号505）
  掲載5名: **石田清・木村かをる・薩摩勝博・佐藤正行・松橋恵美子**（五十音順。氏名・生年月日・失踪日等の
  詳細は個別ページ内で、indexページには氏名のみ）
- **兵庫県警の特設ページ（12-02のsitemap.xml取得で発見）**: `/rachi/index.htm` ＋ `/rachi/data/` 配下の
  個別ページ28件（スラグ: aki・akita・hamano・hasegawa・hirota・hukumoto・inada_s・inada_y・kakehi・
  kaneda・kato・kim・kiyozaki・kuwamura・matusima・morimoto・nakamura・nisiyasu・oka・simawaki・
  sinooka・sumimoto・takami・toyota・tujimoto・tumagari・yamamoto・yamashita）＋ `/teikyo/rachi/index.htm`
- **重複判定（氏名＋missing_date）**: 既存の persons.json 4件（横浜の女子生徒・郡山の小野里優悟さん・
  富山の吉田さつきさん・徳島の26歳女性。いずれも2026年の事例）と、上記の拉致特設の氏名は**一致なし**。
  今回の実行で persons.json への新規登録は0件のため、**重複登録は発生していない**
- 方針の確認: 拉致特設の名簿そのものは「行方不明者届が提出されている行方不明者」の公開捜査とは別枠
  （外事課管理）のため、ダッシュボードには**通常登録しない**。県警公開捜査側に同一人物が載った場合のみ
  通常分として1件登録し、備考で拉致特設ページを出典に加える
- 警察庁（www.npa.go.jp）は12-01時点で接続不可のため、警察庁版のリストは未確認。内閣官房
  rachi.go.jp は12-02に確認予定（結果は下記に追記）
- **追記（12-02 07:52）: rachi.go.jp の robots.txt も接続エラー**（error id `…3e4d91…`）。
  政府系サイト（警察庁・内閣官房）はこの環境からは取得不可の可能性が高い。
  拉致リストの一次ソース確認はランナー側で実施のこと。県警レベルの特設リスト（秋田5名・兵庫28件）
  での重複判定は上記のとおり完了（重複なし）

## 状態の意味

- `未着手` / `調査中` / `公表ページ確認` / `抽出済み`（candidates.json へ反映済み）/ `公表なし`（今回確認した範囲で一般公開の事例一覧なし）/ `PDF等・未確認`（掲載はあるが PDF などで今回読めない）/ `アクセス不可`（サイトエラー・robots など）

## ブロック①北海道・東北

| 県 | 状態 | 公表ページ / 出典 | 掲載 | 備考 |
|---|---|---|---|---|
| 北海道 | 調査中 | | | robots.txt 確認済み（MJ12bot への指定のみ、一般の Disallow なし）。/sitemap.xml は 404、/sitemap_index.xml は未確認。**追記（12-02）: /sitemap_index.xml も404（07:38）→ 標準パスのXMLサイトマップ無し確定。/api/sitemap.xml（秋田系CMSの候補パス）も接続エラー（07:48、error id `…f35b9c…`）※10分前には同ホストに到達できており、パス由来かタイミングか未分離。行方不明者ページのURL特定は未達。次回はランナー側でトップページ→「安全なくらし＞捜査活動・情報提供」から辿るのが確実。12-02 08:43: r.jina.ai 経由も接続エラー（jinaの取得元IPもブロック）→ web.archive.org 挟み経路（09:40 JST 以降）で再試行の予定** |
| 青森 | 接続不可 | | | robots.txt も接続エラー（2回目実行 21:30、error id `…b048…`）。1回目実行と同結果。**geoブロックの可能性が高まり確度上がる**（ドメインは `police.pref.aomori.lg.jp` が正式と考えられる） |
| 岩手 | 接続不可 | | | robots.txt も接続エラー（2回目実行 21:31、error id `…02951c…`）。ドメイン `police.pref.iwate.jp` で不变。geoブロックの可能性が高まり確度上がる |
| 宮城 | 調査中 | | | robots.txt 確認済み（Disallow: /choumon/ のみ。対象ページは取得可）。行方不明者ページのURL特定が次。**追記（12-02）: /api/sitemap.xml は07:46に接続エラー、08:07の再試行では正常404（＝本日も到達可・同パスは存在せず確定）。/sitemap.xml（12-01に404済み）と合わせ、標準のXMLサイトマップは無し。トップに「情報提供のお願い」セクションあり（12-01確認）。次回はランナー側で「情報提供のお願い」配下からURLを辿るのが確実。12-02 08:40・08:55: r.jina.ai 経由の取得は2回とも接続エラー（jinaの取得元IPもブロックの可能性）。web.archive.org を挟む経路は jina 側のarchive.orgドメインブロック（〜09:40 JST・他ユーザーの濫用による）で試行不可 → 解除後に再試行の予定** |
| 秋田 | 抽出済み（3/6件） | https://www.police.pref.akita.lg.jp/kenkei/inform/missing（行方不明者公開コーナー） | 6件（PDF） | 公開捜査6件: 由利本荘署R3年9号／仙北署R1年18号・H27年20号／大館署H29年43号／秋田東署H28年21号／能代署R7年8号。**12-02 朝: r.jina.ai 経由でPDF本体URLを特定・3件を抽出して persons.json に登録**（佐藤弘一・奈良シナ・伊藤淑子。下記「秋田 PDF からの抽出」参照）。残り3件は能代・由利本荘（PDFファイル名が日本語でURL形式チェックに拒否）と秋田東（URL推測不成立）→ 国内環境で取得・読み取りのこと。**追記（12-01 21時台・2回目実行）: `/api/sitemap.xml` を再取得し全URL一覧を獲得。ただし拉致特設 `kenkei/inform/abduction`（石田・木村・薩摩・佐藤・松橋の5個別ページ）と `/kenkei/statistics/missing`（行方不明者統計）を発見** |
| 山形 | 接続不可 | | | robots.txt も接続エラー（2回目実行 21:32、error id `…b150…`。計3回試行）。ドメイン `police.pref.yamagata.yamagata.jp` は県の正式ドメインと考えられる。geoブロックの可能性が高まり確度上がる |
| 福島 | 接続不可 | | | robots.txt も接続エラー（2回目実行 21:33、error id `…2044b1…`。計5回試行）。geoブロックの可能性が高まり確度上がる |

## 秋田 PDF 本体URLの特定（2026-12-02 朝の実行・r.jina.ai 経由で成功）

- **r.jina.ai（`https://r.jina.ai/<対象URL>` 形式）を Web リーダー経由で取得したところ、
  markdown のリンクURL（`[テキスト](URL)` 形式）がそのまま本文テキストとして返った**。
  これがリンクURL特定の実質的な解決策になる（12-02 07:33 の接続エラーは一時的なものだった）
- 秋田・行方不明者公開コーナー（`/kenkei/inform/missing`）に掲載の PDF は下記5件。
  ベースパス: `https://www.police.pref.akita.lg.jp/uploads/public/pages_0000000421_00/`
  1. 由利本荘署 R3年9号: `由利本荘警察署・渡部和子.pdf`（%エンコード形: `%E7%94%B1%E5%88%A9%E6%9C%AC%E8%8D%98%E8%AD%A6%E5%AF%9F%E7%BD%B2%E3%83%BB%E6%B8%A1%E9%83%A8%E5%92%8C%E5%AD%90.pdf`）— **ファイル名に氏名「渡部和子」**
  2. 仙北署 R1年18号: `001_r01-18.pdf`
  3. 大館署 H29年43号: `002_h29-43.pdf`
  4. 仙北署 H27年20号: `006_h27-20.pdf`
  5. 能代署 R7年8号（616KB）: `070505【能代】秋田県警察ホームページ行方不明者公表.jtdc_の_JUST_Calc.pdf`（%エンコード形: `070505%E3%80%90%E8%83%BD%E4%BB%A3%E3%80%91%E7%A7%8B%E7%94%B0%E7%9C%8C%E8%AD%A6%E5%AF%9F%E3%83%9B%E3%83%BC%E3%83%A0%E3%83%9A%E3%83%BC%E3%82%B8%E8%A1%8C%E6%96%B9%E4%B8%8D%E6%98%8E%E8%80%85%E5%85%AC%E8%A1%A8.jtdc_%E3%81%AE_JUST_Calc.pdf`）
- **注意: r.jina.ai の応答には「秋田東署 H28年21号」の項目が無い**（12-02 朝のリーダー直接取得では6件確認済み・70KB）。
  キャッシュ差か掲載減か未確認 → 直接取得での再確認が必要
  **→ 解決（12-02 朝・リーダー直接取得）: 現在も6件掲載（秋田東署 平成28年第21号 [70KB] 含む）。
  r.jina.ai に5件しか見えなかったのはキャッシュが古いだけ**
- 秋田東のPDFファイル名は ASCII パターン推測が可能: 既知が `001_r01-18.pdf`（仙北R1-18）・`002_h29-43.pdf`（大館H29-43）・`006_h27-20.pdf`（仙北H27-20）で、空き番は 003〜005 → `003_h28-21.pdf`〜`005_h28-21.pdf` の順に試行する価値がある
  **→ 推測結果（12-02 朝）: `003_h28-21.pdf`・`004_h28-21.pdf` は両方とも応答エラー（ファイル不在の可能性大）。連番が飛び飛びのため推測は不成立。秋田東のPDF URLはランナー側でページのHTML（`<a href>`）から1発で確認できるため、国内環境で取得・読み取りのこと**
- 兵庫の写真（`/sodan/missing/image/*.jpg|png`）はリーダーで取得できるが、
  **中身は中国語の自動キャプションになり氏名等の文字が正確に読めない**（23-703-44.jpg で実測）。
  兵庫8件の抽出は従来どおりランナー側の目視・OCRが必要
- **r.jina.ai は PDF もテキスト化できる**（`https://r.jina.ai/<PDFのURL>` で本文が返る）。
  ただし OCR/翻訳ノイズが混じる（漢字の誤変換・ページ番号と事件番号の混同など）ので、
  氏名・年齢・失踪日は複数箇所で整合確認してから採用する

## 秋田 PDF からの抽出（2026-12-02 実行分・r.jina.ai 経由）

| 公開捜査 | 氏名 | 年齢 | 性別 | 失踪日 | 場所など | ノイズ対策のメモ |
|---|---|---|---|---|---|---|
| 仙北署 R1年18号（001_r01-18.pdf） | 佐藤弘一 | 79 | 男 | 2021-10-14（令和3年10月14日） | 仙北市田沢湖生保沢。紺色ジャンパー、ベージュのズボン、黒の長靴。認知症の既往あり | PDF内に「公表日: 令和3年10月18日」「事件番号: 令和3年第20号」とあるが、リンクテキストは「令和元年第18号」で矛盾 → 番号はリンク側を採用。地名「生保泽」は OCR ノイズで「生保沢」が正式 |
| 大館署 H29年43号（002_h29-43.pdf） | 奈良 シナ（なら しな） | 86 | 女 | 2017-11-23（平成29年11月23日） | 大館市内の自宅から所在不明。ベージュの防寒着・黒ズボン・黒防寒靴・黒帽子・水色の手提げカバン。身長約150cm、やせ型、耳までのパーマの黒髪 | テキストはクリーン（受理 平成29年11月24日・平成29年第43号と整合） |
| 仙北署 H27年20号（006_h27-20.pdf） | 伊藤 淑子（いとう よしこ） | 76（当時） | 不明（PDF内に性別の記載なし） | 2015-09-19（平成27年9月19日） | 仙北市の玉川温泉から所在不明。茶色と白の長袖シャツ・灰色ズボン・ピンクのスニーカー。身長145cm、細身、白髪交じり | 受理 平成27年9月20日・平成27年第20号と整合。性別は記載がなく推測しない |

**取得できなかった2件（この環境の制約）**:

- 能代署 R7年8号（最新・616KB）と由利本荘署 R3年9号（ファイル名から氏名「渡部和子」のみ判明・年齢日時不明につき未登録）の
  2件は、**ファイル名に日本語を含むURLのためリーダーの URL 形式チェック（%エンコード・非ASCIIの両方）で拒否**された。
  r.jina.ai 経由でも同様。**ASCII のみのURL（001_r01-18.pdf 等）は取得成功**している。
  → この2件は日本国内環境（ランナー側）でPDFを取得・読み取りのこと（URL は上記のとおり）

## 実行環境メモ（2026-12-01 18:57 時点）

- WebSearch / WebFetch / curl / node / python は承認必須で実行不可（親セッションでも承認が降りなかった）。Web 取得は MCP Web リーダー、検証は jq のみ
- Web リーダーが 18:48〜18:56 に一時障害（全ホスト Network error）。18:56 に 1 成功（hokkaido sitemap.xml の 404 応答＝通信は成立）。以後も断続。同一URLの失敗が短時間キャッシュされる形跡あり → 60秒以上空けて単発再試行する
- このため取得は「1リクエスト×間隔60秒超」ペース。47県の一括完遂は困難な見込み。ブロック単位での部分完了＋残りの引き継ぎ記録を優先する
- 追加診断（19:05 時点）: 成功が police.pref.hokkaido.lg.jp に偏る（4成功）。青森・岩手・宮城・警察庁・web.archive.org は 0/10。原因切り分け中: (a) リーダー自体の断続障害 (b) 各県警サイトが海外IPをブロック（geoブロック）の可能性。軽量サイト（example.com）と 47news（前回実績あり）でテスト予定
- リーダーの URL 形式チェックが厳しく、クエリ文字列つきURL（CDX API など）は「URL Format エラー」で不可。検索エンジンは robots.txt 不許可のため使用せず
- リーダーの制約（実測）: (1) markdown/text 出力に**リンクURLが含まれない**（navページからの遷移でURL特定ができない）。with_links_summary は効かない (2) XML（sitemap.xml）はパースエラーになる可能性（秋田で確認、再試行要） (3) 失敗応答が短時間キャッシュされる
- 47news の robots.txt は 2026-04-09 更新で AIボット（ClaudeBot 等）に `Disallow: /` → **報道系の47news経路は今回は使用中止**（前回レポート§8.2の経路は使えなくなった）。報道ベースの追加分は今回未着手とする
- **追記（2026-12-02 08:00・タスク⑤の代替経路調査）**: NHK（www3.nhk.or.jp）の robots.txt を確認。
  **AIボット（GPTBot・ChatGPT-User・ClaudeBot・Google-Extended・Applebot-Extended・anthropic-ai・cohere-ai・
  CCBot・ICC-Crawler・Bytespider・OAI-SearchBot・PerplexityBot・Meta-ExternalAgent）に `Disallow: /`＝全不許可**。
  47news と同じ理由で NHK は**不使用**と判断（チーム規約の robots.txt 遵守に基づく）。
  なお `User-agent: *` には `/*/r/` のみ Disallow で一般クローラーには寛容。Sitemap 行あり
  （news/sitemap-news-index.xml）。サイト自体への到達は可能（geoブロックではない）
- 結論: 報道ベース収集は (a) robots でAIボット不許可の大手は多い（47news・NHK確認済み）
  (b) 検索エンジンがこの環境では使えないため、事例URLの発見自体が困難。
  **ランナー側の国内環境＋検索付きの実行が現実的**。その際も robots.txt を各社確認してから取得すること
- **追記（12-02 08:03）: Yahoo!ニュース（news.yahoo.co.jp）の robots.txt も確認。AIボット約30種
  （ClaudeBot・anthropic-ai・Claude-Web・Claude-SearchBot・Claude-User・GPTBot・CCBot ほか）に
  `Disallow: /`＝全不許可。Sitemap 行あり（sitemaps.xml・article.xml）。→ こちらも不使用。
  これで大手報道系3社（47news・NHK・Yahoo!ニュース）がすべてAIボット不許可と確認。
  **タスク⑤（報道ベース収集の代替経路）の結論: この環境では不可、ランナー側での実施が必要**。
  なお既存の persons.json が Yahoo 等の記事URLを出典に持つこと自体は問題なし（参照としての記載）
- URL特定の現状の手段: 各県警サイトの sitemap.xml（XML読めなければ断ち切られる）/ robots.txt の Sitemap: 行 / トップページのテキスト（セクション名のみ） / Wikipedia の記事（markdown でリンクURLが残る可能性あり→「公開捜査」記事で県警ページURLの発見を試みる）
- **成功パターンが確立（19:21 実測）**: 秋田の `robots.txt` に `Sitemap: /api/sitemap.xml` の行 → XMLをリーダーが素通しのテキストとして返す（URL一覧が取得できる！）→ 行方不明者ページ（`/kenkei/inform/missing`）を特定 → ページ本文を取得。**XMLが素通しテキストで返るケースは使える**
- 失敗パターン: 並行リクエスト（同ターンに複数call）はまとめて同じエラーIDで失敗しやすい → **1リクエストずつ、60秒以上空けて**送る
- 秋田のCMSは「assets/front」系の新CMS。同じCMSの県警サイトは robots.txt に Sitemap: 行がある可能性が高い → robots.txt を毎県必ず確認する価値がある
- **追記（2026-12-02 対照試験・再取得成功）**: 秋田の行方不明者ページは本日も到達可。6件の公開捜査を再確認（由利本荘R3年9号／仙北R1年18号・H27年20号／大館H29年43号／秋田東H28年21号[70KB]／能代R7年8号[616KB]）。**リーダー出力がJSON形式に変化しており、画像・外部リソース（CSS等）のURLは出力に含まれるようになったが、`<a href>` のリンク先は依然出力されず** → PDF本体のURL特定は今回も不可。r.jina.ai 経由でのリンク付き取得も試したが接続エラー（07:33、error id `…f2f4db…`）。**PDF読取は日本国内からの実行が必要**（能代署R7年8号が最新・616KB）

## ブロック②関東・甲信越

| 県 | 状態 | 公表ページ / 出典 | 掲載 | 備考 |
|---|---|---|---|---|
| 茨城 | 接続不可 | | | robots.txt も接続エラー（2回目実行 21:36、error id `…cb49a…`） |
| 栃木 | 接続不可 | | | robots.txt も接続エラー（2回目実行 21:37、error id `…aa23a7…`） |
| 群馬 | 接続不可 | | | robots.txt が接続エラー（21:39、error id `…a9707…`） |
| 埼玉 | 調査中 | | | **到達成功（21:41）**。robots.txt 自体は不在（カスタム404ページが返る）→ 取得制約なし・Sitemap行なし。ナビは「暮らしの安全」配下に行方不明者情報がある構造。2021-03-01 リニューアル済み。行方不明者ページのURL特定が次。**追記（12-02 07:35）: /sitemap.xml もカスタム404（XML無し確定）。404ページのナビから「捜査にご協力を」セクションと「拉致の可能性を排除できない事案」（県警内に拉致特設ページあり）の存在を確認。次はHTMLサイトマップ（/sitemap/ 候補）かパス推測で公表ページを特定。12-02 08:38・08:39: r.jina.ai 経由のトップページ取得は2回とも接続エラー（jinaの取得元IPもブロックの可能性）→ web.archive.org 挟み経路（09:40 JST 以降）で再試行の予定** |
| 千葉 | 接続不可 | | | police.chiba.jp の robots.txt が接続エラー（21:42、error id `…a9a9bf…`） |
| 東京 | 接続不可 | | | keishicho.metro.tokyo.lg.jp の robots.txt が接続エラー（21:43、error id `…a1f918…`）。一般一覧なしの可能性（特異事案はプレス個別追跡） |
| 神奈川 | 接続不可 | | | robots.txt が接続エラー（21:44、error id `…d94ec4…`）。既存登録の横浜の事例との突き合わせは既存データのみで実施（県警ページ到達不可のため） |
| 新潟 | 接続不可 | | | robots.txt が接続エラー（21:46、error id `…391c0a…`） |
| 山梨 | 接続不可 | | | robots.txt が接続エラー（21:47、error id `…faf03…`） |
| 長野 | 接続不可 | | | robots.txt が接続エラー（21:48、error id `…bade0…`） |

## geoブロック仮説（19:31 時点の総括・重要）

- **成功したホスト**: police.pref.hokkaido.lg.jp（4回）／police.pref.akita.lg.jp（3回）／police.pref.miyagi.jp（2回）／www.47news.jp／example.com
- **失敗し続けたホスト**: police.pref.aomori.lg.jp・police.pref.iwate.jp・police.pref.fukushima.lg.jp・police.pref.yamagata.yamagata.jp・police.pref.ibaraki.lg.jp・police.pref.tochigi.lg.jp・www.npa.go.jp・web.archive.org
- 成功・失敗が地理ブロック（地方）では説明できない（成功の秋田・宮城と失敗の青森・岩手・福島・山形は同じ東北）ため、**各サイト側の海外IPへの対応（geoブロック・CDN設定）の差**が濃厚
- 意味: この環境（海外リージョンの Web リーダー）からは、geoブロック県のサイトは**恒久的に取得不可**の可能性。geoブロック県分は**日本国内からの取得手段（ランナー側環境など）での実行**が必要
- 検証方法（次回）: 各県の robots.txt 1リクエストで判定可。成功なら同経路（sitemap→ページ）で進める

## ブロック③中部（北陸・東海）

| 県 | 状態 | 公表ページ / 出典 | 掲載 | 備考 |
|---|---|---|---|---|
| 富山 | 接続不可 | | | robots.txt が接続エラー（21:50、error id `…b905bb…`） |
| 石川 | 接続不可 | | | robots.txt が接続エラー（21:51、error id `…987d0…`） |
| 福井 | 接続不可 | | | robots.txt が接続エラー（21:53、error id `…a184a6…`） |
| 岐阜 | 接続不可 | | | robots.txt が接続エラー（21:54、error id `…894f0…`） |
| 静岡 | 接続不可 | | | robots.txt が接続エラー（21:56、error id `…a91044…`） |
| 愛知 | 接続不可 | | | police.pref.aichi.jp の robots.txt が接続エラー（21:57、error id `…a8e084…`） |

## ブロック④近畿

| 県 | 状態 | 公表ページ / 出典 | 掲載 | 備考 |
|---|---|---|---|---|
| 三重 | 接続不可 | | | robots.txt が接続エラー（21:59、error id `…a494f0…`） |
| 滋賀 | 接続不可 | | | robots.txt が接続エラー（22:00、error id `…af14b8…`） |
| 京都 | 接続不可 | | | robots.txt が接続エラー（22:01、error id `…358cd7…`） |
| 大阪 | 接続不可 | | | robots.txt が接続エラー（22:03、error id `…71bad3…`） |
| 兵庫 | 公表ページ確認 | https://www.police.pref.hyogo.lg.jp/sodan/missing/index.htm（行方不明者を捜しています） | 8件（写真内・未抽出） | **公表ページ確定（12-02 07:45）**。県警本部人身安全対策課企画指導係（TEL 078-341-7441）。「行方不明者届が提出されている方々の情報をホームページで公開」と明記。**掲載8件は写真（氏名・年齢等は画像内に焼き込み、本文テキストに無いため今回読めず）**。写真URLは `image/23-703-44.jpg`・`28-721-27.jpg`・`28-703-70.jpg`・`29-705-23.jpg`・`30-753-24.png`・`30-714-316.png`・`01-721-164.png`・`04-714-82.jpg`（ファイル名に年号・受理番号らしきコード）。**抽出は画像OCRかランナー側の目視が必要**。併せて `sitemap.xml` が素通しテキストで取得成功（全URL一覧獲得・12-02 07:42）。拉致特設: `/rachi/index.htm` ＋ `/rachi/data/` 配下の個別ページ28件（aki・akita・hamano・hasegawa・hirota・hukumoto・inada_s・inada_y・kakehi・kaneda・kato・kim・kiyozaki・kuwamura・matusima・morimoto・nakamura・nisiyasu・oka・simawaki・sinooka・sumimoto・takami・toyota・tujimoto・tumagari・yamamoto・yamashita）＋ `/teikyo/rachi/index.htm`。公開捜査（事件系）: `/teikyo/sosa/index.htm`（個別 jiken1〜jiken753-19980411） |
| 奈良 | 接続不可 | | | robots.txt が接続エラー（22:06、error id `…f847399…`） |
| 和歌山 | 接続不可 | | | robots.txt が接続エラー（22:07、error id `…aa6577…`） |

## ブロック⑤中国・四国（2026-12-02 スイープ）

| 県 | 状態 | 公表ページ / 出典 | 掲載 | 備考 |
|---|---|---|---|---|
| 鳥取 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 06:08、error id `…bc5563…`）。ドメイン候補 `police.pref.tottori.lg.jp`。県サイト配下（`www.pref.tottori.lg.jp/police/`）の可能性あり・要確認 |
| 島根 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:10 JST、error id `…c54785…`）。ドメイン候補 `police.pref.shimane.lg.jp` |
| 岡山 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:11 JST、error id `…840a9…`）。ドメイン候補 `police.pref.okayama.lg.jp` |
| 広島 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:12 JST、error id `…66dfaf…`）。ドメイン候補 `police.pref.hiroshima.lg.jp` |
| 山口 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:14 JST、error id `…aa6aed…`）。ドメイン候補 `police.pref.yamaguchi.lg.jp` |
| 徳島 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:15 JST、error id `…f54506…`）。ドメイン候補 `police.pref.tokushima.lg.jp` |
| 香川 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:16 JST、error id `…6f71ea…`）。ドメイン候補 `police.pref.kagawa.lg.jp` |
| 愛媛 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:18 JST、error id `…dc9ff8…`）。ドメイン候補 `police.pref.ehime.lg.jp` |
| 高知 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:19 JST、error id `…61caa7…`）。ドメイン候補 `police.pref.kochi.lg.jp`。**ブロック⑤は9県すべて接続不可で終了（geoブロック仮説と整合）** |

## ブロック⑥九州・沖縄（2026-12-02 スイープ）

| 県 | 状態 | 公表ページ / 出典 | 掲載 | 備考 |
|---|---|---|---|---|
| 福岡 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:20 JST、error id `…f5d343…`）。ドメイン候補 `police.pref.fukuoka.lg.jp` |
| 佐賀 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:22 JST、error id `…529ca4…`）。ドメイン候補 `police.pref.saga.lg.jp` |
| 長崎 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:23 JST、error id `…37065b…`）。ドメイン候補 `police.pref.nagasaki.lg.jp` |
| 熊本 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:25 JST、error id `…5c3104…`）。ドメイン候補 `police.pref.kumamoto.lg.jp` |
| 大分 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:26 JST、error id `…974786…`）。ドメイン候補 `police.pref.oita.lg.jp` |
| 宮崎 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:27 JST、error id `…1e6abc…`）。ドメイン候補 `police.pref.miyazaki.lg.jp` |
| 鹿児島 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:29 JST、error id `…78e90d…`）。ドメイン候補 `police.pref.kagoshima.lg.jp` |
| 沖縄 | 接続不可 | | | robots.txt が接続エラー（2026-12-02 07:30 JST、error id `…ba0441…`）。ドメイン候補 `police.pref.okinawa.lg.jp`。**ブロック⑥は8県すべて接続不可で終了** |

## ブロック⑤⑥スイープの総括（2026-12-02 07:10〜07:31）

- 中国・四国9県＋九州・沖縄8県＝**17県すべてがリーダー経由で接続エラー**（1県1リクエスト・65秒間隔で実施）。
  ドメイン候補は `police.pref.<ローマ字>.lg.jp` 形式で統一して試した
- 接続エラーの error id はリクエストごとに異なり、リーダー自体の全断（他ホストも含め全滅）とは
  異なる挙動。北海道・秋田・宮城・埼玉・兵庫が同日に接続可であること（下記）と併せると、
  **geoブロック仮説（サイト側の海外IP拒否）と整合する結果**
- この17県の取得は**日本国内からの実行**（ランナー側環境など）を前提に引き継ぐ。
  国内からは robots.txt → sitemap.xml → 公表ページの順で、1県あたり数リクエストで進められる見込み
