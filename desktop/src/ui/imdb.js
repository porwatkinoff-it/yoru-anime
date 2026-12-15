// Оценка IMDb на странице аниме. Её отдаёт seriesgraph.com (поиск по TMDB, на странице сериала — оценка IMDb
// и номер на MyAnimeList). Сопоставление проверяем, чтобы не показать оценку чужого сериала:
//  1) номер MyAnimeList у seriesgraph совпал с нашим;
//  2) или совпали название и год начала (One Piece, Hunter x Hunter 2011 — у них номера MAL нет);
//  3) или это продолжение: франшиза на Шикимори та же (на TMDB второй сезон — часть того же сериала).
// Ответ хранится неделю, «не нашли» — три дня. Спрашиваем только при открытии страницы аниме.
import * as D from './data.js';

const S = D.S;
const DAY = 86400e3;
const KEY = 'imdb';
const SG = 'https://seriesgraph.com';
const SHIKI = 'https://shikimori.io/api/animes/';
const cache = S.get(KEY, {});            // malId → [время, оценка (0 — не нашли), голоса]
const loading = new Map();

const fresh = v => v && Date.now() - v[0] < (v[1] ? 7 * DAY : 3 * DAY);

async function text(url) {
  for (let i = 0; i < 3; i++) {
    const r = await window.yoru.text(url);
    if (!r.error) return r.data;
    if (!/429/.test(r.error) || i === 2) throw new Error(r.error);
    await new Promise(f => setTimeout(f, 700 * (i + 1)));
  }
}
const shiki = async id => JSON.parse(await text(SHIKI + id));

// Данные сериала со страницы seriesgraph (Next.js кладёт их в страницу строкой JSON).
export function show(html) {
  const s = String(html).replace(/\\"/g, '"');
  const mal = s.match(/"malInfo":(?:\{"malId":(\d+)|null)/);
  const info = s.slice(Math.max(0, s.indexOf('"showInfo":{')));
  const num = re => +((info.match(re) || [])[1] || 0);
  return {
    mal: mal && mal[1] ? +mal[1] : 0,
    vote: num(/"voteAverage":([\d.]+)/),
    count: num(/"voteCount":(\d+)/),
    year: num(/"firstAirDate":"(\d{4})/),
    name: (info.match(/"name":"([^"]+)"/) || [])[1] || '',
  };
}

const norm = s => String(s || '').toLowerCase().replace(/\(\d{4}\)\s*$/, '').replace(/[^a-z0-9]+/g, '');
// «Jujutsu Kaisen 2nd Season» → «Jujutsu Kaisen»: так TMDB находит сам сериал.
const base = s => s.replace(/\s*(season\s*\d+|\d+(st|nd|rd|th)\s*season|part\s*\d+)\s*$/i, '').trim();

async function find(mal) {
  const a = await shiki(mal);
  const names = [...new Set([...(a.english || []), a.name].filter(Boolean))];
  const seen = new Set(), found = [];
  for (const q of [...new Set(names.map(base))]) {
    const r = JSON.parse(await text(`${SG}/api/shows/search?searchTerm=${encodeURIComponent(q)}`));
    for (const x of (r.results || []).slice(0, 4))
      if (!seen.has(x.id) && (x.original_language === 'ja' || (x.origin_country || []).includes('JP'))) { seen.add(x.id); found.push(x.id); }
  }
  const pages = [];
  for (const id of found.slice(0, 3)) {
    const p = show(await text(`${SG}/show/${id}`));
    if (p.mal === mal) return p;
    pages.push(p);
  }
  const year = +(a.aired_on || '').slice(0, 4);
  const byName = pages.find(p => p.year === year && names.some(n => norm(n) === norm(p.name)));
  if (byName) return byName;
  if (!a.franchise) return null;
  const same = [];
  for (const p of pages) if (p.mal && (!year || p.year <= year) && (await shiki(p.mal)).franchise === a.franchise) same.push(p);
  return same.sort((x, y) => y.year - x.year)[0] || null;
}

// Оценка IMDb (число) или 0, если её нет или ещё не загрузили.
export const get = mal => (cache[mal] && cache[mal][1]) || 0;

export function load(mal) {
  if (!(mal > 0)) return Promise.resolve(0);
  if (fresh(cache[mal])) return Promise.resolve(get(mal));
  if (loading.has(mal)) return loading.get(mal);
  const p = find(mal).then(p => {
    cache[mal] = [Date.now(), p && p.vote > 0 ? p.vote : 0, p ? p.count : 0];
    S.set(KEY, cache);
    return get(mal);
  }, () => get(mal)).finally(() => loading.delete(mal));
  loading.set(mal, p);
  return p;
}
