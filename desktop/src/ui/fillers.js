// Филлеры, рекапы и оценки серий. Ни Anime 365, ни Шикимори их не знают, а на MyAnimeList всё это есть
// в списке серий (myanimelist.net/anime/<id>/_/episode, по 100 серий на страницу). Jikan, который отдаёт
// то же самое в JSON, из России не открывается, поэтому читаем саму страницу через Rust (window.yoru.text).
// Ответ хранится: у онгоинга сутки, у вышедшего — две недели.
import * as D from './data.js';

const S = D.S;
const DAY = 86400e3;
const KEY = 'fillers';
const cache = S.get(KEY, {});            // malId → [время, онгоинг 1/0, [филлеры], [рекапы], {номер: оценка 1–5}]
const loading = new Map();

// Записи 2.3.10 без оценок (их 4 поля) считаем устаревшими.
const fresh = v => v && v.length >= 5 && Date.now() - v[0] < (v[1] ? DAY : 14 * DAY);

// Номера серий с пометками и оценки серий (опрос MyAnimeList, от 1 до 5) на одной странице списка;
// rows — сколько серий на ней было.
export function parse(html) {
  const filler = [], recap = [], score = {};
  const rows = String(html).split('class="episode-list-data').slice(1);
  for (const row of rows) {
    const n = +(row.match(/episode-number[^>]*data-raw="(\d+)"/) || [])[1];
    if (!(n > 0)) continue;
    const s = +(row.match(/episode-poll[^>]*data-raw="([\d.]+)"/) || [])[1];
    if (s > 0) score[n] = s;
    const head = row.slice(0, Math.max(0, row.indexOf('episode-aired')) || row.length);
    if (/icon-episode-type-bg">\s*Filler\s*</.test(head)) filler.push(n);
    else if (/icon-episode-type-bg">\s*Recap\s*</.test(head)) recap.push(n);
  }
  return { filler, recap, score, rows: rows.length };
}

async function fetchAll(mal) {
  const filler = [], recap = [], score = {};
  for (let offset = 0; offset < 3000; offset += 100) {
    const r = await window.yoru.text(`https://myanimelist.net/anime/${mal}/_/episode${offset ? '?offset=' + offset : ''}`);
    if (r.error) { if (offset && /404/.test(r.error)) break; throw new Error(r.error); }
    const p = parse(r.data);
    filler.push(...p.filler); recap.push(...p.recap); Object.assign(score, p.score);
    if (p.rows < 100) break;
    await new Promise(f => setTimeout(f, 600));
  }
  return { filler, recap, score };
}

// Пометки для сериала: { filler: Set, recap: Set, score: {номер: оценка} } или null, если их ещё нет.
export function get(mal) {
  const v = cache[mal];
  return v ? { filler: new Set(v[2]), recap: new Set(v[3]), score: v[4] || {} } : null;
}

export function load(mal, ongoing) {
  if (!(mal > 0)) return Promise.resolve(null);
  if (fresh(cache[mal])) return Promise.resolve(get(mal));
  if (loading.has(mal)) return loading.get(mal);
  const p = fetchAll(mal).then(({ filler, recap, score }) => {
    cache[mal] = [Date.now(), ongoing ? 1 : 0, filler, recap, score];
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

// Оценка серии: на MyAnimeList зрители ставят от 1 до 5, показываем по десятибалльной, как остальные оценки.
export function score(marks, n) {
  const s = marks && n > 0 ? marks.score[n] : 0;
  if (!(s > 0)) return '';
  const ten = s * 2;
  return `<span class="ep-score ${D.scoreClass(ten)}" title="Оценка серии на MyAnimeList: ${s.toFixed(2).replace('.', ',')} из 5">★ ${ten.toFixed(1).replace('.', ',')}</span>`;
}

// Одинаковые ли пометки и оценки (чтобы не перерисовывать страницу зря).
export const same = (a, b) => !!a && !!b && JSON.stringify([...a.filler, 0, ...a.recap, a.score]) === JSON.stringify([...b.filler, 0, ...b.recap, b.score]);
