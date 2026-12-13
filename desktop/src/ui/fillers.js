// Филлеры и рекапы в списке серий. Ни Anime 365, ни Шикимори их не знают, а на MyAnimeList пометки есть
// в списке серий (myanimelist.net/anime/<id>/_/episode, по 100 серий на страницу). Jikan, который отдаёт
// то же самое в JSON, из России не открывается, поэтому читаем саму страницу через Rust (window.yoru.text).
// Ответ хранится: у онгоинга сутки, у вышедшего — две недели.
import * as D from './data.js';

const S = D.S;
const DAY = 86400e3;
const KEY = 'fillers';
const cache = S.get(KEY, {});            // malId → [время, онгоинг 1/0, [филлеры], [рекапы]]
const loading = new Map();

const fresh = v => v && Date.now() - v[0] < (v[1] ? DAY : 14 * DAY);

// Номера серий с пометками на одной странице списка; rows — сколько серий на ней было.
export function parse(html) {
  const filler = [], recap = [];
  const rows = String(html).split('class="episode-list-data').slice(1);
  for (const row of rows) {
    const n = +(row.match(/episode-number[^>]*data-raw="(\d+)"/) || [])[1];
    if (!(n > 0)) continue;
    const head = row.slice(0, Math.max(0, row.indexOf('episode-aired')) || row.length);
    if (/icon-episode-type-bg">\s*Filler\s*</.test(head)) filler.push(n);
    else if (/icon-episode-type-bg">\s*Recap\s*</.test(head)) recap.push(n);
  }
  return { filler, recap, rows: rows.length };
}

async function fetchAll(mal) {
  const filler = [], recap = [];
  for (let offset = 0; offset < 3000; offset += 100) {
    const r = await window.yoru.text(`https://myanimelist.net/anime/${mal}/_/episode${offset ? '?offset=' + offset : ''}`);
    if (r.error) { if (offset && /404/.test(r.error)) break; throw new Error(r.error); }
    const p = parse(r.data);
    filler.push(...p.filler); recap.push(...p.recap);
    if (p.rows < 100) break;
    await new Promise(f => setTimeout(f, 600));
  }
  return { filler, recap };
}

// Пометки для сериала: { filler: Set, recap: Set } или null, если их ещё нет. ongoing — выходит ли сейчас.
export function get(mal) {
  const v = cache[mal];
  return v ? { filler: new Set(v[2]), recap: new Set(v[3]) } : null;
}

export function load(mal, ongoing) {
  if (!(mal > 0)) return Promise.resolve(null);
  if (fresh(cache[mal])) return Promise.resolve(get(mal));
  if (loading.has(mal)) return loading.get(mal);
  const p = fetchAll(mal).then(({ filler, recap }) => {
    cache[mal] = [Date.now(), ongoing ? 1 : 0, filler, recap];
    S.set(KEY, cache);
    return get(mal);
  }, () => get(mal)).finally(() => loading.delete(mal));
  loading.set(mal, p);
  return p;
}

// Метка для серии с номером n (только для обычных серий, не спецвыпусков).
export function tag(marks, n) {
  if (!marks || !(n > 0)) return '';
  if (marks.filler.has(n)) return '<span class="ep-kind filler" title="Филлер — серия не по манге (MyAnimeList)">Филлер</span>';
  if (marks.recap.has(n)) return '<span class="ep-kind recap" title="Рекап — пересказ прошлых серий (MyAnimeList)">Рекап</span>';
  return '';
}
