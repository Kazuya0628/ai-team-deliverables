import test from 'node:test';
import assert from 'node:assert/strict';

import { readFile } from 'node:fs/promises';

import { validateData } from '../tools/validate-data.js';

/** 以下はテスト用の架空データ（実在の人物とは関係ありません） */
function makeData(overrides = {}) {
  return {
    schemaVersion: 1,
    updatedAt: '2026-12-01T00:00:00+09:00',
    persons: [
      {
        id: 'example-001',
        name: 'サンプル 太郎',
        age: 70,
        sex: '男',
        prefecture: '東京都',
        city: '青梅市',
        missing_date: '2026-11-20',
        summary: 'テスト用の架空の状況説明',
        source_name: 'サンプル新聞',
        source_url: 'https://example.com/news/1',
        status: '捜索中',
        status_detail: null,
        status_source_url: 'https://example.com/news/1',
        added_at: '2026-11-25T09:00:00+09:00',
        status_updated_at: null,
        last_checked_at: '2026-12-01',
      },
    ],
    ...overrides,
  };
}

test('validateData: 正しいデータはエラー0件', () => {
  assert.deepEqual(validateData(makeData()), []);
  assert.deepEqual(validateData(makeData({ persons: [] })), [], '0件でも問題なし');
});

test('validateData: schemaVersion・updatedAt・persons の形式を検査する', () => {
  assert.match(validateData(makeData({ schemaVersion: 2 })).join('|'), /schemaVersion/);
  assert.match(validateData(makeData({ updatedAt: 'invalid' })).join('|'), /updatedAt/);
  assert.match(validateData(makeData({ persons: null })).join('|'), /persons は配列/);
  const wrongShape = validateData([]);
  assert.equal(wrongShape.length, 1);
  assert.match(wrongShape[0], /^persons\.json: /);
});

test('validateData: レコードの問題は persons[i].<field> の形で1件ずつ返す', () => {
  const data = makeData();
  data.persons[0].status = '不明';
  data.persons[0].source_url = 'http://example.com/news/1';
  data.persons[0].age = '70';
  const errors = validateData(data);
  assert.equal(errors.length, 3);
  // normalizePerson の検査順（age → source_url → status）どおりに返る
  assert.match(errors[0], /^persons\[0\]\.age: /);
  assert.match(errors[1], /^persons\[0\]\.source_url: /);
  assert.match(errors[2], /^persons\[0\]\.status: /);
});

test('validateData: 2件目以降の添字も正しい', () => {
  const data = makeData();
  data.persons.push({
    ...data.persons[0],
    id: 'example-002',
    name: 'サンプル 花子',
    sex: '女',
    prefecture: '北海道',
    city: null,
    missing_date: null,
    status: '無事発見',
    status_detail: '無事保護された',
    status_updated_at: '2026-11-28T18:00:00+09:00',
    last_checked_at: '2026-12-01',
  });
  assert.deepEqual(validateData(data), [], '日付 null・status_updated_at あり・status_detail ありでも問題なし');
  data.persons.push({ ...data.persons[0], id: 'example-003', status: '不明' });
  const errors = validateData(data);
  assert.equal(errors.length, 1, '1つの問題は1エラーとして返す');
  assert.match(errors[0], /^persons\[2\]\.status: /);
});

test('validateData: 実際の persons.json が検証を通る', async () => {
  const text = await readFile(new URL('../site/data/persons.json', import.meta.url), 'utf8');
  const data = JSON.parse(text);
  const errors = validateData(data);
  assert.deepEqual(errors, [], errors.join(' / '));
  assert.equal(data.schemaVersion, 1);
  assert.ok(Array.isArray(data.persons));
});
