import test from 'node:test';
import assert from 'node:assert/strict';

import {
  RESOLVED_VALUES,
  STATUS_VALUES,
  countByStatus,
  filterPersons,
  normalizePerson,
  prefectures,
  sortByStatusOrder,
  STATUS,
  validatePersons,
} from '../site/js/core/persons.js';

/**
 * 以下の人物データはすべて架空のテストフィクスチャです（実在の人物とは関係ありません）。
 * site/data/persons.json には書きません。
 */
function makePerson(overrides = {}) {
  return {
    id: 'example-001',
    name: 'サンプル 太郎',
    age: 70,
    sex: '男',
    prefecture: '東京都',
    city: '青梅市',
    missing_date: '2026-11-20',
    summary: '自宅近くの山中で最後に目撃された（架空のテスト用データ）',
    source_name: 'サンプル新聞',
    source_url: 'https://example.com/news/1',
    status: '捜索中',
    status_detail: null,
    status_source_url: 'https://example.com/news/1',
    added_at: '2026-11-25T09:00:00+09:00',
    status_updated_at: null,
    last_checked_at: '2026-12-01',
    ...overrides,
  };
}

test('STATUS: 4値が決まった順序で入っている', () => {
  assert.deepEqual(STATUS_VALUES, ['捜索中', '無事発見', '死亡で発見', 'その他判明']);
  assert.deepEqual(RESOLVED_VALUES, ['無事発見', '死亡で発見', 'その他判明']);
  assert.deepEqual(
    STATUS.map((item) => item.value),
    STATUS_VALUES,
    'ラベル付きの定数と値のリストが一致する',
  );
});

test('normalizePerson: 正しいレコードは問題なし', () => {
  assert.deepEqual(normalizePerson(makePerson()), []);
});

test('normalizePerson: 必須フィールドが足りないと field 名の理由を返す', () => {
  const noName = makePerson({ name: undefined });
  assert.match(normalizePerson(noName).join('|'), /^name: /);
  assert.match(normalizePerson(makePerson({ status_source_url: null })).join('|'), /status_source_url: .*null 不可|status_source_url: 必須/);
  assert.match(normalizePerson(makePerson({ summary: '  ' })).join('|'), /^summary: /);
  assert.deepEqual(normalizePerson(null), ['レコードがオブジェクトである必要があります']);
  assert.deepEqual(normalizePerson([makePerson()]), ['レコードがオブジェクトである必要があります']);
});

test('normalizePerson: 値の形式がおかしい場合は弾く', () => {
  assert.match(normalizePerson(makePerson({ id: '例_1' })).join('|'), /^id: /, '半角英数とハイフン以外');
  assert.match(normalizePerson(makePerson({ age: '70' })).join('|'), /^age: /, '文字列の年齢');
  assert.match(normalizePerson(makePerson({ age: 70.5 })).join('|'), /^age: /, '小数の年齢');
  assert.match(normalizePerson(makePerson({ age: -1 })).join('|'), /^age: /);
  assert.deepEqual(normalizePerson(makePerson({ age: null })).join('|'), '', 'age は null を許す');
  assert.match(normalizePerson(makePerson({ sex: '男性' })).join('|'), /^sex: /);
  assert.match(normalizePerson(makePerson({ missing_date: '2026/11/20' })).join('|'), /^missing_date: /);
  assert.equal(normalizePerson(makePerson({ missing_date: null })).length, 0, 'missing_date は null を許す');
  assert.match(normalizePerson(makePerson({ source_url: 'http://example.com/x' })).join('|'), /^source_url: /, 'http は不可');
  assert.match(normalizePerson(makePerson({ status: '捜索継続' })).join('|'), /^status: /);
  assert.match(normalizePerson(makePerson({ status_detail: '' })).join('|'), /^status_detail: /, '空文字は null か説明にする');
  assert.equal(normalizePerson(makePerson({ status_detail: '沿岸で発見' })).length, 0);
  assert.match(normalizePerson(makePerson({ added_at: '2026-11-25 09:00:00+09:00' })).join('|'), /^added_at: /);
  assert.match(normalizePerson(makePerson({ last_checked_at: 'invalid' })).join('|'), /^last_checked_at: /);
  assert.equal(normalizePerson(makePerson({ status_updated_at: null })).length, 0, 'status_updated_at は null を許す');
  assert.match(normalizePerson(makePerson({ status_updated_at: '2026-11-28T09:00:00Z' })).join('|'), /^status_updated_at: /, 'Z 付きは不可');
  assert.match(normalizePerson(makePerson({ prefecture: '  ' })).join('|'), /^prefecture: /);
  assert.equal(normalizePerson(makePerson({ prefecture: null, city: null })).length, 0, '所在地は null を許す');
});

test('validatePersons: ファイル全体を検証し、persons[i].<field> の形で返す', () => {
  const errors = validatePersons({
    schemaVersion: 1,
    updatedAt: '2026-12-01T00:00:00+09:00',
    persons: [makePerson(), makePerson({ id: 'bad', status: '不明' })],
  });
  assert.equal(errors.length, 1);
  assert.match(errors[0], /^persons\[1\]\.status: /);
});

test('validatePersons: ファイル自体の形式がおかしい場合は全体の理由を返す', () => {
  assert.match(validatePersons(null).join('|'), /オブジェクト/);
  assert.match(validatePersons({ schemaVersion: 2, updatedAt: '2026-12-01', persons: [] }).join('|'), /schemaVersion/);
  assert.match(validatePersons({ schemaVersion: 1, updatedAt: '2026-12-01', persons: {} }).join('|'), /persons は配列/);
  assert.match(validatePersons({ schemaVersion: 1, updatedAt: 'invalid', persons: [] }).join('|'), /updatedAt/);
});

test('validatePersons: id の重複は弾く', () => {
  const errors = validatePersons({
    schemaVersion: 1,
    updatedAt: '2026-12-01',
    persons: [makePerson(), makePerson({ city: null })],
  });
  assert.equal(errors.length, 1);
  assert.match(errors[0], /^persons\[1\]\.id: 重複/);
});

test('sortByStatusOrder: 捜索中を先に、行方不明日の新しい順（null は末尾）', () => {
  const persons = [
    makePerson({ id: 'old', missing_date: '2026-11-10' }),
    makePerson({ id: 'nodate', missing_date: null }),
    makePerson({ id: 'resolved-a', status: '無事発見', status_updated_at: '2026-11-21' }),
    makePerson({ id: 'new', missing_date: '2026-11-25' }),
  ];
  const result = sortByStatusOrder(persons);
  assert.deepEqual(result.missing.map((p) => p.id), ['new', 'old', 'nodate']);
  assert.deepEqual(result.resolved.map((p) => p.id), ['resolved-a']);
  assert.notEqual(result.missing, persons, '元の配列は並べ替えない');
  assert.deepEqual(persons.map((p) => p.id), ['old', 'nodate', 'resolved-a', 'new']);
});

test('sortByStatusOrder: 解決済みは status_updated_at の新しい順（null は末尾・日時も比較）', () => {
  const persons = [
    makePerson({ id: 'r-null', status: '死亡で発見', status_updated_at: null }),
    makePerson({ id: 'r-old', status: '無事発見', status_updated_at: '2026-11-20' }),
    makePerson({ id: 'r-day', status: 'その他判明', status_updated_at: '2026-11-21T00:00:00+09:00' }),
    makePerson({ id: 'r-time', status: 'その他判明', status_updated_at: '2026-11-21T18:00:00+09:00' }),
  ];
  assert.deepEqual(sortByStatusOrder(persons).resolved.map((p) => p.id), ['r-time', 'r-day', 'r-old', 'r-null']);
});

test('sortByStatusOrder: 同じ日なら added_at・id の順で安定させる', () => {
  const persons = [
    makePerson({ id: 'b', missing_date: '2026-11-20', added_at: '2026-11-26' }),
    makePerson({ id: 'a', missing_date: '2026-11-20', added_at: '2026-11-27' }),
    makePerson({ id: 'c', missing_date: '2026-11-20', added_at: '2026-11-27' }),
  ];
  assert.deepEqual(sortByStatusOrder(persons).missing.map((p) => p.id), ['a', 'c', 'b'], '登録が新しい順・さらに id 順');
});

test('filterPersons: status と pref で絞り込む（null はすべて）', () => {
  const persons = [
    makePerson({ id: 'a', prefecture: '東京都', status: '捜索中' }),
    makePerson({ id: 'b', prefecture: '大阪府', status: '無事発見' }),
    makePerson({ id: 'c', prefecture: '東京都', status: '無事発見' }),
    makePerson({ id: 'd', prefecture: null, status: '捜索中' }),
  ];
  assert.deepEqual(filterPersons(persons, { status: null, pref: null }).map((p) => p.id), ['a', 'b', 'c', 'd']);
  assert.deepEqual(filterPersons(persons, { status: '捜索中', pref: null }).map((p) => p.id), ['a', 'd']);
  assert.deepEqual(filterPersons(persons, { status: null, pref: '東京都' }).map((p) => p.id), ['a', 'c']);
  assert.deepEqual(filterPersons(persons, { status: '捜索中', pref: '東京都' }).map((p) => p.id), ['a']);
  assert.deepEqual(filterPersons(persons, { status: '死亡で発見', pref: null }), []);
  assert.deepEqual(filterPersons(persons), persons, '条件を省略したらすべて');
});

test('countByStatus: 4状態の件数を出す（出ていない状態は0）', () => {
  const persons = [
    makePerson({ id: 'a', status: '捜索中' }),
    makePerson({ id: 'b', status: '捜索中' }),
    makePerson({ id: 'c', status: '死亡で発見' }),
  ];
  assert.deepEqual(countByStatus(persons), { 捜索中: 2, 無事発見: 0, 死亡で発見: 1, その他判明: 0 });
  assert.deepEqual(countByStatus([]), { 捜索中: 0, 無事発見: 0, 死亡で発見: 0, その他判明: 0 });
});

test('prefectures: 都道府県を重複なく五十順で返す（null は含めない）', () => {
  const persons = [
    makePerson({ id: 'a', prefecture: '福岡県' }),
    makePerson({ id: 'b', prefecture: '東京都' }),
    makePerson({ id: 'c', prefecture: '東京都' }),
    makePerson({ id: 'd', prefecture: null }),
    makePerson({ id: 'e', prefecture: '大阪府' }),
  ];
  assert.deepEqual(prefectures(persons), ['大阪府', '東京都', '福岡県']);
  assert.deepEqual(prefectures([]), []);
});
