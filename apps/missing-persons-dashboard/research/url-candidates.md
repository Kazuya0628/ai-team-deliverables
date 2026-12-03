# 県警 行方不明者公表ページ URL候補リスト（要確認）

- 作成: 2026-12-01（タスク id 13）。担当: researcher
- **このリストは記憶に基づく推定で、2026-12-01 時点でアクセス検証できていない**。
  次回実行時に1件ずつ `robots.txt 確認 → ページ取得 → 掲載事例抽出` で検証すること。
  検証できたものだけを candidates.json / persons.json に反映する（未検証のまま載せない）
- 基本方針: 各県警の行方不明者公表ページは「行方不明者に関する情報」「公開捜査」「情報提供のお願い」
  「事件・事故情報（捜査協力）」などの名称で存在することが多い。ページがない県（警視庁など）は
  プレスリリース・報道での個別追跡になる
- 掲載形式が PDF の県がある（Web リーダーでは PDF の読み取りは未確認。次回環境で要確認）

## ブロック①北海道・東北

| 県 | ドメイン（既知の実績） | ページ候補（未検証） |
|---|---|---|
| 北海道 | police.pref.hokkaido.lg.jp（2026-03 リニューアル） | 「安全なくらし＞捜査活動・情報提供」配下。更新情報一覧ページから行方不明者関連を辿る。sitemap.xml は 404 を確認済み。**12-02（3回目実行）: トップの jina 経由取得は500で未達。archive.org 挟み経路も jina→archive.org の500で未遂（jina の archive.org ドメインブロック自体は解除済みを確認）。次回は jina 再試行または国内環境で** |
| 青森 | police.pref.aomori.lg.jp？ | 「行方不明者に関する情報」。ドメイン自体が未確認（接続エラー） |
| 岩手 | police.pref.iwate.jp？ | 「行方不明者に関する情報」。ドメイン未確認（接続エラー） |
| 宮城 | police.pref.miyagi.jp（robots 確認済み） | **✅ 検証済み・登録済み（2026-12-02）: `https://www.police.pref.miyagi.jp/kentai/yukuehumei/yukuehumei.html`（行方不明者情報提供のお願い・県民安全対策課）。掲載19件を persons.json に登録。残課題は各人の詳細PDFのURL特定** |
| 秋田 | police.pref.akita.lg.jp（robots 確認済み） | robots の Sitemap: 行に /api/sitemap.xml（XML読取は未解決）。「情報提供」系ページを探す |
| 山形 | police.pref.yamagata.yamagata.jp | 「行方不明者に関する情報」 |
| 福島 | police.pref.fukushima.lg.jp | 「行方不明者に関する情報」 |

## ブロック②関東・甲信越

| 県 | ドメイン候補 | ページ候補（未検証） |
|---|---|---|
| 茨城 | police.pref.ibaraki.jp または lg.jp | 「行方不明者に関する情報」 |
| 栃木 | police.pref.tochigi.lg.jp | 「行方不明者に関する情報」 |
| 群馬 | police.pref.gunma.jp | 「行方不明者に関する情報」 |
| 埼玉 | police.pref.saitama.lg.jp | 「行方不明者に関する情報」。**12-02（3回目実行）: トップページの jina 経由取得に成功したがナビ展開が出力されずURL未発見。`/sitemap.html` の確認が次（jina 500で未確認）。パスは `a0030` 等の短コード形式で推測不可** |
| 千葉 | police.chiba.jp | 「行方不明者に関する情報」 |
| 東京 | keishicho.metro.tokyo.lg.jp | 一般一覧なし。「行方不明者の捜索」手続きページ（/tetsuzuki/missing/ 配下と推定）＋特異事案はプレスで個別追跡 |
| 神奈川 | police.pref.kanagawa.lg.jp | 「行方不明者に関する情報」（既存登録の横浜の事例と突き合わせ要） |
| 新潟 | police.pref.niigata.lg.jp | 「行方不明者に関する情報」 |
| 山梨 | police.pref.yamanashi.lg.jp | 「行方不明者に関する情報」 |
| 長野 | police.pref.nagano.lg.jp | 「行方不明者に関する情報」 |

## ブロック③中部（北陸・東海）

| 県 | ドメイン候補 | ページ候補（未検証） |
|---|---|---|
| 富山 | police.pref.toyama.lg.jp | 「行方不明者に関する情報」 |
| 石川 | police.pref.ishikawa.lg.jp | 「行方不明者に関する情報」 |
| 福井 | police.pref.fukui.lg.jp | 「行方不明者に関する情報」 |
| 岐阜 | police.pref.gifu.lg.jp | 「行方不明者に関する情報」 |
| 静岡 | police.pref.shizuoka.lg.jp | 「行方不明者に関する情報」 |
| 愛知 | police.pref.aichi.jp または pref.aichi.jp/police | 「行方不明者に関する情報」 |

## ブロック④近畿

| 県 | ドメイン候補 | ページ候補（未検証） |
|---|---|---|
| 三重 | police.pref.mie.lg.jp | 「行方不明者に関する情報」 |
| 滋賀 | police.pref.shiga.lg.jp | 「行方不明者に関する情報」 |
| 京都 | police.pref.kyoto.lg.jp（phoenix サブドメインの可能性） | 「行方不明者に関する情報」 |
| 大阪 | police.pref.osaka.lg.jp | 「行方不明者に関する情報」 |
| 兵庫 | police.pref.hyogo.lg.jp | 「行方不明者に関する情報」 |
| 奈良 | police.pref.nara.lg.jp | 「行方不明者に関する情報」 |
| 和歌山 | police.pref.wakayama.lg.jp | 「行方不明者に関する情報」 |

## ブロック⑤中国・四国

| 県 | ドメイン候補 | ページ候補（未検証） |
|---|---|---|
| 鳥取 | police.pref.tottori.lg.jp | 「行方不明者に関する情報」 |
| 島根 | police.pref.shimane.lg.jp | 「行方不明者に関する情報」 |
| 岡山 | police.pref.okayama.lg.jp | 「行方不明者に関する情報」 |
| 広島 | police.pref.hiroshima.lg.jp | 「行方不明者に関する情報」 |
| 山口 | police.pref.yamaguchi.lg.jp | 「行方不明者に関する情報」 |
| 徳島 | police.pref.tokushima.lg.jp | 「行方不明者に関する情報」 |
| 香川 | police.pref.kagawa.lg.jp | 「行方不明者に関する情報」 |
| 愛媛 | police.pref.ehime.lg.jp | 「行方不明者に関する情報」 |
| 高知 | police.pref.kochi.lg.jp | 「行方不明者に関する情報」 |

## ブロック⑥九州・沖縄

| 県 | ドメイン候補 | ページ候補（未検証） |
|---|---|---|
| 福岡 | police.pref.fukuoka.lg.jp | 「行方不明者に関する情報」 |
| 佐賀 | police.pref.saga.lg.jp | 「行方不明者に関する情報」 |
| 長崎 | police.pref.nagasaki.lg.jp | 「行方不明者に関する情報」 |
| 熊本 | police.pref.kumamoto.lg.jp | 「行方不明者に関する情報」 |
| 大分 | police.pref.oita.lg.jp | 「行方不明者に関する情報」 |
| 宮崎 | police.pref.miyazaki.lg.jp | 「行方不明者に関する情報」 |
| 鹿児島 | police.pref.kagoshima.lg.jp | 「行方不明者に関する情報」 |
| 沖縄 | police.pref.okinawa.lg.jp | 「行方不明者に関する情報」 |

## 拉致特設リストの扱い

- 警察庁の特別失踪者（北朝鮮拉致疑い・内閣官房 rachi.go.jp 配下のリスト）は、
  通常の県警公開捜査と重複する場合に通常分として1件だけ登録し、二重登録しない
- 今回は未着手（次回、県警分完了後に確認）
