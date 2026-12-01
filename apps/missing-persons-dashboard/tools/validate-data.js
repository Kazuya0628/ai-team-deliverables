/**
 * データファイル（site/data/persons.json）を検証するコマンドラインスクリプト。
 * 検証本体は site/js/core/persons.js の validatePersons（画面と同じルール）を使うので、
 * ここで問題なければ画面にも同じように出る。
 *
 * 使い方（このアプリのフォルダで）: npm run validate または node tools/validate-data.js
 * 終了コード: 0 = 問題なし／1 = 問題あり、または読み込み失敗
 *
 * 検証本体の validateData(data) は export しているので、node:test からも呼べる。
 * CLI として直接実行されたときだけ、読み込みと exit を行う（import 側には影響しない）。
 */
import { readFile } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';

import { countByStatus, STATUS_VALUES, validatePersons } from '../site/js/core/persons.js';

const DATA_FILE = new URL('../site/data/persons.json', import.meta.url);

/**
 * persons.json の中身を検証し、エラー文字列の配列を返す（空配列なら問題なし）。
 * 読み込みや exit は行わないので、テストから安全に呼べる。
 */
export function validateData(data) {
  return validatePersons(data);
}

/** CLI の本体。データを読み込み、問題があれば1件ずつ stderr に出して exit 1 */
export async function main() {
  let data;
  try {
    data = JSON.parse(await readFile(DATA_FILE, 'utf8'));
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    console.error(`persons.json を読み込めません: ${message}`);
    process.exit(1);
  }

  const errors = validateData(data);
  if (errors.length > 0) {
    for (const error of errors) console.error(`NG: ${error}`);
    process.exit(1);
  }

  const counts = countByStatus(data.persons);
  const summary = STATUS_VALUES.map((value) => `${value} ${counts[value]}件`).join('／');
  console.log(`persons.json: ${data.persons.length}件、問題なし（${summary}・updatedAt ${data.updatedAt}）`);
  process.exit(0);
}

/* node tools/validate-data.js で直接実行されたときだけ CLI として動かす */
const isMain = process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;
if (isMain) {
  await main();
}
