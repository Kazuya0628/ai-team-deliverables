/**
 * persons.json / candidates の静的検証（jq版）。
 * アプリ本体の validatePersons（site/js/core/persons.js）と同じルールのサブセットを
 * jq だけで実装したもの。node が実行できない環境向け。
 *
 * 使い方:
 *   jq -c -f research/check-persons.jq <JSONファイル>
 * 出力: 問題があれば "persons[i].<field>: ..." の文字列（1行1件）。なければ何も出ない。
 * 終了コード: 問題0件のときのみ 0（問題が1件でも出力すると jq -e は非ゼロになる）
 */

def required: [.id, .name, .summary, .source_name, .source_url, .status, .status_source_url, .added_at, .last_checked_at] | map(select(type != "string" or (|gsub("^\\s+|\\s+$";"") == "")))[];

def isDate: (type == "string") and (test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") or test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\\+09:00$"));
def isDay: (type == "string") and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$");
def isHttps: (type == "string") and test("^https://\\S+$");

# ファイル全体を配列に束ねて問題を列挙する
[ . as $data
  | (if ($data | type) != "object" then "persons.json: オブジェクトである必要があります" else empty end),
    (if $data.schemaVersion != 1 then "persons.json: schemaVersion は 1 にしてください" else empty end),
    (if ($data.updatedAt | isDate | not) then "persons.json: updatedAt に +09:00 付き日時を書いてください" else empty end),
    (if ($data.persons | type) != "array" then "persons.json: persons は配列にしてください" else empty end),
  ] as $fileErrors
| ($data.persons // []) as $persons
| [ $fileErrors[],
    ($persons | to_entries[] |
      . as $e | .value as $p | $e.key as $i |
      (if ($p | required) | length > 0 then ($p | required)[] | "persons[\($i)].\(tostring): 必須です（空にできない）" else empty end),
      (if (($p.id | type == "string") and ($p.id | test("^[A-Za-z0-9-]+$") | not)) then "persons[\($i)].id: 半角英数とハイフンだけにしてください" else empty end),
      (if (($p.name | type == "string") and ($p.name | length > 100)) then "persons[\($i)].name: 長すぎます（100文字以内）" else empty end),
      (if (($p.age | type) != "number" and $p.age != null) or (($p.age | type == "number") and ($p.age | floor) != $p.age) then "persons[\($i)].age: 整数 または null にしてください" else empty end),
      (if ($p.age | type == "number") and ($p.age < 0 or $p.age > 150) then "persons[\($i)].age: 0〜150の整数にしてください" else empty end),
      (if (["男","女","不明"] | index($p.sex)) == null then "persons[\($i)].sex: 男/女/不明 のどれかにしてください" else empty end),
      (if ($p.prefecture != null and (($p.prefecture | type) != "string" or ($p.prefecture | gsub("^\\s+|\\s+$";"") == ""))) then "persons[\($i)].prefecture: 都道府県名または null" else empty end),
      (if ($p.city != null and (($p.city | type) != "string" or ($p.city | gsub("^\\s+|\\s+$";"") == ""))) then "persons[\($i)].city: 市区町村名または null" else empty end),
      (if ($p.missing_date != null and ($p.missing_date | isDay | not)) then "persons[\($i)].missing_date: YYYY-MM-DD または null" else empty end),
      (if ($p.source_url | isHttps | not) then "persons[\($i)].source_url: https:// で始まるURL" else empty end),
      (if ($p.status_source_url | isHttps | not) then "persons[\($i)].status_source_url: https:// で始まるURL（null不可）" else empty end),
      (if (["捜索中","無事発見","死亡で発見","その他判明"] | index($p.status)) == null then "persons[\($i)].status: 捜索中/無事発見/死亡で発見/その他判明 のどれかに" else empty end),
      (if ($p.status_detail != null and (($p.status_detail | type) != "string" or ($p.status_detail | gsub("^\\s+|\\s+$";"") == ""))) then "persons[\($i)].status_detail: 説明または null" else empty end),
      (if ($p.added_at | isDate | not) then "persons[\($i)].added_at: 日付形式が不正" else empty end),
      (if ($p.last_checked_at | isDate | not) then "persons[\($i)].last_checked_at: 日付形式が不正" else empty end),
      (if ($p.status_updated_at != null and ($p.status_updated_at | isDate | not)) then "persons[\($i)].status_updated_at: 日付形式が不正" else empty end)
    ),
    # id の重複
    ($persons | map(.id) | to_entries | group_by(.value)[] | select(length > 1) | "persons: id 重複 \(.[0].value) ×\(length)")
  ]