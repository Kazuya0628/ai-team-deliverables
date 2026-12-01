import test from 'node:test';
import assert from 'node:assert/strict';

import {
  daysBetween,
  elapsedDays,
  formatDateJa,
  isValidDate,
  isValidDateOrJstIso,
  parseDate,
  todayJst,
} from '../site/js/core/dates.js';

const at = (iso) => new Date(iso);

test('isValidDate: 実在する日付だけを受理する', () => {
  assert.equal(isValidDate('2026-11-28'), true);
  assert.equal(isValidDate('2024-02-29'), true);
  assert.equal(isValidDate('2026-02-29'), false, 'うるう年ではない年');
  assert.equal(isValidDate('2026-13-01'), false);
  assert.equal(isValidDate('2026-11-2'), false, '2桁でない');
  assert.equal(isValidDate(null), false);
});

test('isValidDateOrJstIso: 日付と +09:00 付きの日時だけを受理する', () => {
  assert.equal(isValidDateOrJstIso('2026-12-01'), true);
  assert.equal(isValidDateOrJstIso('2026-12-01T09:30:00+09:00'), true);
  assert.equal(isValidDateOrJstIso('2026-02-29'), false, '実在しない日付');
  assert.equal(isValidDateOrJstIso('2026-02-29T00:00:00+09:00'), false);
  assert.equal(isValidDateOrJstIso('2026-12-01T09:30:00Z'), false, 'Z 付きはデータとして使わない');
  assert.equal(isValidDateOrJstIso('2026-12-01T09:30:00'), false, 'タイムゾーンなしは不可');
  assert.equal(isValidDateOrJstIso('2026-12-01 09:30:00+09:00'), false);
  assert.equal(isValidDateOrJstIso(123), false);
});

test('parseDate: YYYY-MM-DD と +09:00 付き ISO の両方を受理し、JST の「日」を返す', () => {
  assert.equal(parseDate('2026-11-28'), '2026-11-28');
  assert.equal(parseDate('2026-11-28T06:00:00+09:00'), '2026-11-28', '+09:00 は JST として日付部分をそのまま使う');
  assert.equal(parseDate('2026-11-28T23:59:00+09:00'), '2026-11-28');
  assert.equal(parseDate('2026-02-30'), null, '実在しない日付');
  assert.equal(parseDate('2026-11-28T09:00:00Z'), null, '他のタイムゾーンは受理しない');
  assert.equal(parseDate('not-a-date'), null);
  assert.equal(parseDate(null), null);
});

test('todayJst: 日本時間で日付を判定する（UTC の日付とは異なる場合を含む）', () => {
  assert.equal(todayJst(at('2026-11-30T09:00:00Z')), '2026-11-30', 'JST 18:00');
  assert.equal(todayJst(at('2026-11-30T15:01:00Z')), '2026-12-01', 'JST 12-01 00:01（UTC はまだ30日）');
  assert.equal(todayJst(at('2026-11-30T14:59:59Z')), '2026-11-30', 'JST 23:59:59');
  assert.throws(() => todayJst(new Date('invalid')), TypeError);
});

test('daysBetween: 日数差分（月またぎ・年またぎ・うるう年）', () => {
  assert.equal(daysBetween('2026-11-28', '2026-12-01'), 3);
  assert.equal(daysBetween('2026-12-01', '2026-12-01'), 0);
  assert.equal(daysBetween('2026-12-01', '2026-11-28'), -3, '逆方向は負');
  assert.equal(daysBetween('2026-12-31', '2027-01-01'), 1, '年またぎ');
  assert.equal(daysBetween('2024-02-28', '2024-03-01'), 2, 'うるう年');
  assert.throws(() => daysBetween('2026-02-30', '2026-12-01'), TypeError);
});

test('formatDateJa: 日本語表示にする', () => {
  assert.equal(formatDateJa('2026-11-28'), '2026年11月28日');
  assert.equal(formatDateJa('2026-01-05'), '2026年1月5日', '0埋めを外す');
  assert.equal(formatDateJa('2026-11-28T10:00:00+09:00'), '2026年11月28日');
  assert.equal(formatDateJa('2026-13-01'), '');
  assert.equal(formatDateJa(null), '');
  assert.equal(formatDateJa(undefined), '');
});

test('elapsedDays: 捜索中は missing_date から今日まで', () => {
  const person = { status: '捜索中', missing_date: '2026-11-24', status_updated_at: null };
  assert.deepEqual(elapsedDays(person, { today: '2026-12-01' }), { label: '行方不明から7日', days: 7 });
  assert.deepEqual(elapsedDays({ ...person, missing_date: '2026-12-01' }, { today: '2026-12-01' }), { label: '行方不明から0日', days: 0 }, '当日は0日');
  assert.deepEqual(elapsedDays({ ...person, missing_date: '2026-11-30' }, { today: '2026-12-01' }), { label: '行方不明から1日', days: 1 }, '月またぎ');
});

test('elapsedDays: 解決済みは missing_date から status_updated_at まで', () => {
  const person = { status: '無事発見', missing_date: '2026-11-24', status_updated_at: '2026-11-28T18:00:00+09:00' };
  assert.deepEqual(elapsedDays(person, { today: '2026-12-01' }), { label: '発見まで4日', days: 4 }, 'status_updated_at が日時でも日付部分で計算');
  assert.deepEqual(
    elapsedDays({ status: '死亡で発見', missing_date: '2026-11-24', status_updated_at: '2026-11-28' }, { today: '2026-12-01' }),
    { label: '発見まで4日', days: 4 },
    '日付だけでも同じ',
  );
});

test('elapsedDays: 日付が不明のときは「不明」を出す', () => {
  assert.deepEqual(elapsedDays({ status: '捜索中', missing_date: null }, { today: '2026-12-01' }), { label: '行方不明日: 不明', days: null });
  const fallback = elapsedDays({ status: '捜索中', missing_date: '2026-11-24' }, { today: null });
  assert.equal(typeof fallback.days, 'number', 'today が無効でも実行時の今日で計算して壊れない');
  assert.ok(Number.isInteger(fallback.days) && fallback.days >= 0, '日数は0以上の整数');
  assert.match(fallback.label, /^行方不明から\d+日$/);
  assert.deepEqual(
    elapsedDays({ status: '無事発見', missing_date: '2026-11-24', status_updated_at: null }, { today: '2026-12-01' }),
    { label: '発見日: 不明', days: null },
  );
});

test('elapsedDays: today を省略すると実行時の今日（JST）を使う', () => {
  const person = { status: '捜索中', missing_date: todayJst(), status_updated_at: null };
  const result = elapsedDays(person);
  assert.equal(typeof result.days, 'number');
  assert.ok(Number.isInteger(result.days) && result.days >= 0);
  assert.match(result.label, /^行方不明から\d+日$/);
});
