/**
 * missing-persons-dashboard の画面ロジック（依存ライブラリなし）。
 * 検証・絞り込み・並べ替え・日数計算のルールは ../js/core/ の各モジュールにあり、
 * このファイルはデータの読み込みと表示、絞り込み操作の受け付けだけを担う。
 */
import { elapsedDays, formatDateJa, parseDate, todayJst } from '../js/core/dates.js';
import { countByStatus, filterPersons, prefectures, sortByStatusOrder, STATUS, STATUS_VALUES, validatePersons } from '../js/core/persons.js';

/** status → CSS の修飾子（色の割り当て）。app.css の .tile--*・.badge--* と対応する */
const STATUS_CLASS = {
  捜索中: 'searching',
  無事発見: 'good',
  '死亡で発見': 'critical',
  その他判明: 'warning',
};

const state = {
  /** 検証を通った事例データ */
  persons: [],
  /** データに現れる都道府県（チップに使う） */
  prefs: [],
  /** 現在の絞り込み（null は「すべて」） */
  filter: { status: null, pref: null },
  /** 表示対象から外した件数（項目が足りないデータ） */
  skipped: 0,
  /** データ読み込みに失敗したときのエラー */
  loadError: null,
};

/* ---------- 小さな部品 ---------- */

function byId(id) {
  return document.getElementById(id);
}

/** 要素を作る。attrs の text は文字列、class はクラス名、dataset は data-* 属性。それ以外は属性として設定する */
function el(tag, attrs = {}, children = []) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs)) {
    if (value === undefined || value === null || value === false) continue;
    if (key === 'text') node.textContent = String(value);
    else if (key === 'class') node.className = String(value);
    else if (key === 'dataset') Object.assign(node.dataset, value);
    else node.setAttribute(key, value === true ? '' : String(value));
  }
  const list = Array.isArray(children) ? children : [children];
  for (const child of list) {
    if (child === undefined || child === null || child === false) continue;
    node.append(child);
  }
  return node;
}

async function loadJson(url) {
  const response = await fetch(url, { cache: 'no-cache' });
  if (!response.ok) throw new Error(`${url.pathname} を読み込めませんでした（HTTP ${response.status}）`);
  return response.json();
}

/* ---------- 絞り込みの入出力 ---------- */

/** URLのクエリパラメータから絞り込みを読む。使うのは status と pref だけ */
function readFilterFromLocation() {
  const params = new URLSearchParams(window.location.search);
  const status = params.get('status');
  const pref = params.get('pref');
  return {
    status: status !== null && STATUS_VALUES.includes(status) ? status : null,
    pref: pref !== null && pref !== '' ? pref : null,
  };
}

/** 現在の絞り込みをURLに反映する（共有・再読み込みのため）。失敗しても表示は続ける */
function writeFilterToLocation(filter) {
  const params = new URLSearchParams();
  if (filter.status !== null) params.set('status', filter.status);
  if (filter.pref !== null) params.set('pref', filter.pref);
  const query = params.toString();
  try {
    window.history.replaceState(null, '', `${window.location.pathname}${query ? `?${query}` : ''}${window.location.hash}`);
  } catch (error) {
    // file:// などで書き換えられない場合は、URLへの反映だけあきらめる
  }
}

function setFilter(next) {
  state.filter = next;
  writeFilterToLocation(next);
  render();
}

function onStatusSelect(status) {
  setFilter({ ...state.filter, status: state.filter.status === status ? null : status });
}

function onPrefSelect(pref) {
  setFilter({ ...state.filter, pref: state.filter.pref === pref ? null : pref });
}

/* ---------- 表示 ---------- */

function render() {
  const today = todayJst(new Date());
  const filtered = filterPersons(state.persons, state.filter);
  renderTiles(state.persons);
  renderChips();
  renderResults(filtered, today);
}

/** 状態別の件数タイル4枚。押すとその状態で絞り込む（もう一度押すと解除） */
function renderTiles(persons) {
  const counts = countByStatus(persons);
  const total = persons.length;
  const container = byId('status-tiles');
  container.replaceChildren();
  for (const item of STATUS) {
    const selected = state.filter.status === item.value;
    container.append(
      el('button', {
        type: 'button',
        class: `tile tile--${STATUS_CLASS[item.value]}${selected ? ' tile--selected' : ''}`,
        'aria-pressed': selected ? 'true' : 'false',
        dataset: { status: item.value },
        title: `${item.label}の事例だけを表示する`,
      }, [
        el('span', { class: 'tile__label', text: item.label }),
        el('span', { class: 'tile__value', text: String(counts[item.value]) }),
        el('span', { class: 'tile__note', text: total === 0 ? '事例 0件' : `全体の${Math.round((counts[item.value] / total) * 100)}%` }),
      ]),
    );
  }
}

function chipButton({ text, selected, dataset, onSelect }) {
  const button = el('button', {
    type: 'button',
    class: `chip${selected ? ' chip--active' : ''}`,
    'aria-pressed': selected ? 'true' : 'false',
    dataset,
    text,
  });
  button.addEventListener('click', onSelect);
  return button;
}

/** 絞り込みチップ。状態は「すべて」＋4状態、都道府県は「すべて」＋データに現れる都道府県 */
function renderChips() {
  const statusBox = byId('status-chips');
  statusBox.replaceChildren();
  statusBox.append(
    chipButton({ text: 'すべて', selected: state.filter.status === null, dataset: { filter: 'status', value: '' }, onSelect: () => onStatusSelect(state.filter.status) }),
  );
  for (const item of STATUS) {
    statusBox.append(
      chipButton({ text: item.label, selected: state.filter.status === item.value, dataset: { filter: 'status', value: item.value }, onSelect: () => onStatusSelect(item.value) }),
    );
  }

  const prefBox = byId('pref-chips');
  prefBox.replaceChildren();
  prefBox.append(
    chipButton({ text: 'すべて', selected: state.filter.pref === null, dataset: { filter: 'pref', value: '' }, onSelect: () => onPrefSelect(state.filter.pref) }),
  );
  for (const pref of state.prefs) {
    prefBox.append(
      chipButton({ text: pref, selected: state.filter.pref === pref, dataset: { filter: 'pref', value: pref }, onSelect: () => onPrefSelect(pref) }),
    );
  }
}

function statusBadge(status) {
  const item = STATUS.find((entry) => entry.value === status);
  return el('span', { class: `badge badge--${STATUS_CLASS[status] || 'unknown'}`, text: item ? item.label : String(status) });
}

/** 「2026-11-28」→ '2026年11月28日'。日付が不明なら '不明' */
function dateText(value) {
  const dateStr = parseDate(value);
  return dateStr ? formatDateJa(dateStr) : '不明';
}

function placeText(person) {
  if (!person.prefecture && !person.city) return '不明';
  return `${person.prefecture ?? '不明'}${person.city ? person.city : ''}`;
}

function ageSexText(person) {
  const age = Number.isInteger(person.age) ? `${person.age}歳` : '年齢不明';
  return `${age}・${person.sex}`;
}

/** 1事例のカード */
function renderCard(person, { today }) {
  const elapsed = elapsedDays(person, { today });
  const spec = [
    ['所在地', placeText(person)],
    ['行方不明日', dateText(person.missing_date)],
    ['経過日数', elapsed.label],
    ['最終確認日', dateText(person.last_checked_at)],
  ];

  const links = [el('a', { class: 'person__source', href: person.source_url, target: '_blank', rel: 'noopener' }, `出典: ${person.source_name}`)];
  if (person.status_source_url && person.status_source_url !== person.source_url) {
    links.push(el('a', { class: 'person__source', href: person.status_source_url, target: '_blank', rel: 'noopener' }, '現状の出典'));
  }

  return el('article', { class: `person person--${STATUS_CLASS[person.status] || 'unknown'}` }, [
    el('div', { class: 'person__head' }, [
      statusBadge(person.status),
      el('h4', { class: 'person__name', text: person.name }),
      el('p', { class: 'person__age', text: ageSexText(person) }),
    ]),
    el('p', { class: 'person__summary', text: person.summary }),
    person.status_detail ? el('p', { class: 'person__detail', text: `現状: ${person.status_detail}` }) : null,
    el('dl', { class: 'person__spec' }, spec.map(([term, text]) =>
      el('div', { class: 'person__spec-row' }, [el('dt', { text: term }), el('dd', { text })]))),
    el('p', { class: 'person__links' }, links),
  ]);
}

/** 一覧。捜索中を上のセクション、解決済みを下のセクションに出す。どちらも0件なら空の状態を出す */
function renderResults(filtered, today) {
  const { missing, resolved } = sortByStatusOrder(filtered);
  const empty = byId('list-empty');

  byId('missing-count').textContent = missing.length > 0 ? `（${missing.length}件）` : '';
  byId('resolved-count').textContent = resolved.length > 0 ? `（${resolved.length}件）` : '';

  const missingList = byId('missing-list');
  const resolvedList = byId('resolved-list');
  missingList.replaceChildren(...missing.map((person) => renderCard(person, { today })));
  resolvedList.replaceChildren(...resolved.map((person) => renderCard(person, { today })));

  byId('missing-section').hidden = missing.length === 0;
  byId('resolved-section').hidden = resolved.length === 0;

  if (missing.length === 0 && resolved.length === 0) {
    empty.replaceChildren(
      el('p', { text: '該当する事例はまだ登録されていません' }),
      el('p', { class: 'results__empty-note', text: '報道・警察発表で確認できた事例から順に登録します。絞り込み中の場合は、条件を「すべて」に変えてみてください。' }),
    );
    empty.hidden = false;
  } else {
    empty.replaceChildren();
    empty.hidden = true;
  }

  const scope = [];
  if (state.filter.status !== null) scope.push(`状態: ${state.filter.status}`);
  if (state.filter.pref !== null) scope.push(`都道府県: ${state.filter.pref}`);
  byId('results-summary').textContent =
    `絞り込み結果: ${filtered.length}件${scope.length > 0 ? `（${scope.join('・')}）` : ''}／表示できる登録: ${state.persons.length}件`;
}

function renderDataMeta(raw) {
  const parts = [];
  const updatedAt = raw && typeof raw.updatedAt === 'string' ? formatDateJa(parseDate(raw.updatedAt)) : '';
  if (updatedAt) parts.push(`データ最終更新: ${updatedAt}`);
  if (state.skipped > 0) parts.push(`※ ${state.skipped}件は必須項目が足りないため表示していません`);
  byId('data-meta').textContent = parts.join('／');
}

function renderLoadError(error) {
  state.loadError = error;
  const box = byId('load-error');
  box.replaceChildren(
    el('p', { text: '事例データを読み込めませんでした。' }),
    el('p', {
      text: 'ファイルをブラウザで直接開いた場合は、HTTP サーバーを通して開いてください（README の「ローカルで確認する」参照）。',
    }),
    el('p', { text: `エラー: ${error instanceof Error ? error.message : String(error)}` }),
  );
  box.hidden = false;
  console.error(error);
}

/* ---------- 起動 ---------- */

function bindEvents() {
  byId('status-tiles').addEventListener('click', (event) => {
    const tile = event.target.closest('button[data-status]');
    if (tile) onStatusSelect(tile.dataset.status);
  });
}

async function init() {
  state.filter = readFilterFromLocation();
  bindEvents();
  render();

  try {
    const raw = await loadJson(new URL('../data/persons.json', import.meta.url));
    const errors = validatePersons(raw);
    const fileErrors = errors.filter((message) => !message.startsWith('persons['));
    const recordErrors = errors.filter((message) => message.startsWith('persons['));
    if (fileErrors.length > 0) throw new Error(fileErrors.join(' / '));

    const skippedIndexes = new Set(recordErrors.map((message) => Number(/^persons\[(\d+)\]/.exec(message)?.[1])));
    state.persons = Array.isArray(raw.persons) ? raw.persons.filter((_, index) => !skippedIndexes.has(index)) : [];
    state.skipped = skippedIndexes.size;
    state.prefs = prefectures(state.persons);
    state.loadError = null;
    for (const message of recordErrors) console.warn(`[missing-persons-dashboard] 表示できないデータがあります → ${message}`);
    renderDataMeta(raw);
  } catch (error) {
    state.persons = [];
    state.prefs = [];
    state.skipped = 0;
    renderLoadError(error);
  }
  render();
}

init().catch((error) => {
  console.error(error);
  const box = byId('load-error');
  if (box) {
    box.hidden = false;
    box.textContent = 'アプリの初期化に失敗しました。ページを再読み込みしてください。';
  }
});
