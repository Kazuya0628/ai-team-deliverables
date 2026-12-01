/**
 * 日付ユーティリティ（依存ライブラリなし。ブラウザと Node の両方で動く）。
 *
 * - 'YYYY-MM-DD' は日本時間（JST）の午前0時として扱う
 * - 日付どうしの計算は UTC 基準で行う（実行環境のタイムゾーンに左右されないようにするため）
 * - 「今日」の判定だけは日本時間（JST）で行う
 */

export const TZ = 'Asia/Tokyo';
export const DAY_MS = 24 * 60 * 60 * 1000;

const ISO_DATE = /^(\d{4})-(\d{2})-(\d{2})$/;
/** タイムゾーン付き（+09:00 など）または Z 付きの ISO 8601 日時。+09:00 付きのみをデータとして受理する */
const ISO_DATETIME_JST = /^(\d{4})-(\d{2})-(\d{2})T\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?\+09:00$/;

/** 'YYYY-MM-DD' 形式で、実在する日付なら true（例: '2026-02-30' は false） */
export function isValidDate(value) {
  if (typeof value !== 'string') return false;
  const m = ISO_DATE.exec(value);
  if (!m) return false;
  const y = Number(m[1]);
  const mo = Number(m[2]);
  const d = Number(m[3]);
  const dt = new Date(Date.UTC(y, mo - 1, d));
  return dt.getUTCFullYear() === y && dt.getUTCMonth() === mo - 1 && dt.getUTCDate() === d;
}

/** 'YYYY-MM-DD' または 'YYYY-MM-DDThh:mm:ss+09:00' のどちらかの形式なら true（実在する日付かどうかも見る） */
export function isValidDateOrJstIso(value) {
  if (typeof value !== 'string') return false;
  if (ISO_DATE.test(value)) return isValidDate(value);
  const m = ISO_DATETIME_JST.exec(value);
  if (!m) return false;
  return isValidDate(`${m[1]}-${m[2]}-${m[3]}`);
}

function toUtc(dateStr) {
  if (!isValidDate(dateStr)) {
    throw new TypeError(`日付は 'YYYY-MM-DD' 形式で指定してください（${String(dateStr)}）`);
  }
  const [y, m, d] = dateStr.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d));
}

/**
 * 'YYYY-MM-DD' と 'YYYY-MM-DDThh:mm:ss+09:00' の両方を受理して、JST での「日」（'YYYY-MM-DD'）を返す。
 * +09:00 の日時は JST で解釈するので、日付部分がそのまま「日」になる（他のタイムゾーン表記は受理しない）。
 * 無効な値は null。
 */
export function parseDate(value) {
  if (typeof value !== 'string') return null;
  if (ISO_DATE.test(value)) return isValidDate(value) ? value : null;
  const m = ISO_DATETIME_JST.exec(value);
  if (!m) return null;
  const dateStr = `${m[1]}-${m[2]}-${m[3]}`;
  return isValidDate(dateStr) ? dateStr : null;
}

function partsInTz(now, options) {
  if (!(now instanceof Date) || Number.isNaN(now.getTime())) {
    throw new TypeError('now は有効な Date である必要があります');
  }
  const parts = new Intl.DateTimeFormat('en-US', { timeZone: TZ, ...options }).formatToParts(now);
  const pick = (type) => {
    const part = parts.find((p) => p.type === type);
    return part ? part.value : '';
  };
  return {
    year: pick('year'),
    month: pick('month'),
    day: pick('day'),
  };
}

/** 日本時間（JST）での「今日」を 'YYYY-MM-DD' で返す */
export function todayJst(now = new Date()) {
  const p = partsInTz(now, { year: 'numeric', month: '2-digit', day: '2-digit' });
  return `${p.year}-${p.month}-${p.day}`;
}

/** to が from から何日後か（to が前なら負の数）。どちらも 'YYYY-MM-DD'（JST のその日の0時として計算） */
export function daysBetween(from, to) {
  return Math.round((toUtc(to).getTime() - toUtc(from).getTime()) / DAY_MS);
}

/** 'YYYY-MM-DD' → '2026年11月28日'（無効な値は ''） */
export function formatDateJa(value) {
  const dateStr = parseDate(value);
  if (!dateStr) return '';
  const [, m, d] = dateStr.split('-').map(Number);
  return `${dateStr.slice(0, 4)}年${m}月${d}日`;
}

/**
 * 経過日数の表示文言を返す。
 * - 捜索中（'status' が '捜索中'）: missing_date から today まで「行方不明から◯日」
 * - 解決済み: missing_date から status_updated_at まで「発見まで◯日」
 * - missing_date が不明（null・無効）なら '行方不明日: 不明'
 * - 解決済みで status_updated_at が不明なら '発見日: 不明'
 * 戻り値は { label, days }。days は数値（不明なら null）。
 */
export function elapsedDays(person, { today } = {}) {
  const missing = parseDate(person && person.missing_date);
  if (!missing) return { label: '行方不明日: 不明', days: null };

  if (person.status === '捜索中') {
    const base = isValidDate(today) ? today : todayJst();
    const days = Math.max(0, daysBetween(missing, base));
    return { label: `行方不明から${days}日`, days };
  }

  const resolved = parseDate(person.status_updated_at);
  if (!resolved) return { label: '発見日: 不明', days: null };
  const days = Math.max(0, daysBetween(missing, resolved));
  return { label: `発見まで${days}日`, days };
}
