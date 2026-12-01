/**
 * 行方不明者データ（persons.json の1レコード）の検証・並べ替え・絞り込み（依存ライブラリなし）。
 * ブラウザ（app.js）と Node（tools/validate-data.js・tests/）の両方から使う。
 */
import { isValidDate, isValidDateOrJstIso } from './dates.js';

/** 現在の状態。この順序で画面に並べる */
export const STATUS = Object.freeze([
  { value: '捜索中', label: '捜索中' },
  { value: '無事発見', label: '無事発見' },
  { value: '死亡で発見', label: '死亡で発見' },
  { value: 'その他判明', label: 'その他判明' },
]);

/** status として受理する4値 */
export const STATUS_VALUES = Object.freeze(STATUS.map((item) => item.value));

/** 解決済みとみなす状態（捜索中以外の3つ） */
export const RESOLVED_VALUES = Object.freeze(STATUS_VALUES.filter((value) => value !== '捜索中'));

/** sex として受理する3値 */
export const SEX_VALUES = Object.freeze(['男', '女', '不明']);

const HTTPS_URL = /^https:\/\/\S+$/;
const ID_FORMAT = /^[A-Za-z0-9-]+$/;

/** 必須（null 不可）の文字列フィールド */
const REQUIRED_TEXT_FIELDS = Object.freeze(['id', 'name', 'summary', 'source_name', 'source_url', 'status', 'status_source_url', 'added_at', 'last_checked_at']);

function isFilledText(value) {
  return typeof value === 'string' && value.trim() !== '';
}

function isDateOrNull(value) {
  return value === null || isValidDateOrJstIso(value);
}

/**
 * 1レコードを検証し、問題のメッセージ一覧を返す（空配列なら問題なし）。
 * メッセージは「<field>: 説明」の形。呼び出し側（validatePersons・validateData）が
 * 「persons[i].<field>: ...」のように位置を前置きする。
 */
export function normalizePerson(person) {
  if (!person || typeof person !== 'object' || Array.isArray(person)) {
    return ['レコードがオブジェクトである必要があります'];
  }
  const errors = [];

  for (const field of REQUIRED_TEXT_FIELDS) {
    if (!isFilledText(person[field])) errors.push(`${field}: 必須です（空にできない）`);
  }
  if (isFilledText(person.id) && !ID_FORMAT.test(person.id)) {
    errors.push('id: 半角英数とハイフンだけにしてください');
  }
  if (isFilledText(person.name) && person.name.trim().length > 100) {
    errors.push('name: 長すぎます（100文字以内にしてください）');
  }

  if (person.age !== null && !Number.isInteger(person.age)) {
    errors.push('age: 整数 または null にしてください');
  } else if (Number.isInteger(person.age) && (person.age < 0 || person.age > 150)) {
    errors.push('age: 0〜150の整数にしてください');
  }

  if (!SEX_VALUES.includes(person.sex)) {
    errors.push(`sex: ${SEX_VALUES.join(' / ')} のどれかにしてください`);
  }

  if (person.prefecture !== null && !isFilledText(person.prefecture)) {
    errors.push('prefecture: 都道府県の正式名 または null にしてください');
  }
  if (person.city !== null && !isFilledText(person.city)) {
    errors.push('city: 市区町村名 または null にしてください');
  }

  if (person.missing_date !== null && !isValidDate(person.missing_date)) {
    errors.push('missing_date: YYYY-MM-DD 形式 または null にしてください');
  }

  if (isFilledText(person.source_url) && !HTTPS_URL.test(person.source_url.trim())) {
    errors.push('source_url: https:// で始まるURLにしてください');
  }
  if (isFilledText(person.status_source_url) && !HTTPS_URL.test(person.status_source_url.trim())) {
    errors.push('status_source_url: https:// で始まるURLにしてください（null は不可）');
  }

  if (isFilledText(person.status) && !STATUS_VALUES.includes(person.status)) {
    errors.push(`status: ${STATUS_VALUES.join(' / ')} のどれかにしてください`);
  }

  if (person.status_detail !== null && !isFilledText(person.status_detail)) {
    errors.push('status_detail: 現状の説明 または null にしてください');
  }

  for (const field of ['added_at', 'status_updated_at', 'last_checked_at']) {
    if (!isDateOrNull(person[field])) {
      errors.push(`${field}: YYYY-MM-DD または YYYY-MM-DDThh:mm:ss+09:00 形式${field === 'status_updated_at' ? '（または null）' : ''}にしてください`);
    }
  }

  return errors;
}

/**
 * データファイル全体を検証する。
 * 戻り値はエラー文字列の配列（「persons[i].<field>: 説明」「persons.json: 説明」の形）。空配列なら問題なし。
 */
export function validatePersons(data) {
  const errors = [];
  if (!data || typeof data !== 'object' || Array.isArray(data)) {
    return ['persons.json: オブジェクトである必要があります'];
  }
  if (data.schemaVersion !== 1) errors.push('persons.json: schemaVersion は 1 にしてください');
  if (!isValidDateOrJstIso(data.updatedAt)) {
    errors.push('persons.json: updatedAt に YYYY-MM-DD または +09:00 付きの日時を書いてください');
  }
  if (!Array.isArray(data.persons)) {
    errors.push('persons.json: persons は配列にしてください');
    return errors;
  }

  const seenIds = new Set();
  data.persons.forEach((person, index) => {
    for (const message of normalizePerson(person)) {
      errors.push(`persons[${index}].${message}`);
    }
    if (person && typeof person.id === 'string' && person.id !== '') {
      if (seenIds.has(person.id)) errors.push(`persons[${index}].id: 重複しています（${person.id}）`);
      seenIds.add(person.id);
    }
  });
  return errors;
}

/**
 * 「捜索中」を先に別グループで、「解決済み」を後のグループにして返す。
 * - 捜索中: missing_date の新しい順（null は末尾。同日なら added_at の新しい順、さらに id 順）
 * - 解決済み: status_updated_at の新しい順（null は末尾。同様のタイブレーク）
 * 戻り値は { missing: [...], resolved: [...] }。
 */
export function sortByStatusOrder(persons) {
  const list = Array.isArray(persons) ? persons : [];
  const missing = [];
  const resolved = [];
  for (const person of list) {
    (person && person.status === '捜索中' ? missing : resolved).push(person);
  }
  const byKey = (a, b, field) => {
    const av = typeof a[field] === 'string' ? a[field] : '';
    const bv = typeof b[field] === 'string' ? b[field] : '';
    if (av !== bv) return av < bv ? 1 : -1; // 新しい（文字列として大きい）を先に。''（null 相当）は末尾
    const aa = typeof a.added_at === 'string' ? a.added_at : '';
    const ba = typeof b.added_at === 'string' ? b.added_at : '';
    if (aa !== ba) return aa < ba ? 1 : -1;
    const ai = typeof a.id === 'string' ? a.id : '';
    const bi = typeof b.id === 'string' ? b.id : '';
    return ai < bi ? -1 : ai > bi ? 1 : 0;
  };
  missing.sort((a, b) => byKey(a, b, 'missing_date'));
  resolved.sort((a, b) => byKey(a, b, 'status_updated_at'));
  return { missing, resolved };
}

/**
 * 絞り込み。条件は { status, pref }（いずれも値または null）。
 * status は status と完全一致、pref は prefecture と完全一致。null は「すべて」。
 */
export function filterPersons(persons, { status = null, pref = null } = {}) {
  const list = Array.isArray(persons) ? persons : [];
  return list.filter((person) => {
    if (!person) return false;
    if (status !== null && person.status !== status) return false;
    if (pref !== null && person.prefecture !== pref) return false;
    return true;
  });
}

/** 4状態ごとの件数を返す（登録されていない状態は 0）。例: { '捜索中': 2, '無事発見': 0, ... } */
export function countByStatus(persons) {
  const counts = {};
  for (const value of STATUS_VALUES) counts[value] = 0;
  const list = Array.isArray(persons) ? persons : [];
  for (const person of list) {
    if (person && STATUS_VALUES.includes(person.status)) counts[person.status] += 1;
  }
  return counts;
}

/** データに現れる都道府県を重複なく返す（五十順。null は含めない） */
export function prefectures(persons) {
  const list = Array.isArray(persons) ? persons : [];
  const found = new Set();
  for (const person of list) {
    if (person && typeof person.prefecture === 'string' && person.prefecture.trim() !== '') {
      found.add(person.prefecture.trim());
    }
  }
  return [...found].sort((a, b) => a.localeCompare(b, 'ja'));
}
