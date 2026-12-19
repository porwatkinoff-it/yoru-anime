// Фильтры поиска. Без текста их применяет сервер; вместе с текстом он chips не учитывает, поэтому найденное отбираем здесь.
const STATUSES = [['1', 'Онгоинг'], ['0', 'Завершён']];
const KINDS = [['tv', 'ТВ-сериал'], ['movie', 'Фильм'], ['ona', 'ONA'], ['ova', 'OVA'], ['special', 'Спецвыпуск']];
const SEASONS = ['Зима', 'Весна', 'Лето', 'Осень'].map(s => [s, s]);
const GENRES = [[1, 'Экшен'], [2, 'Приключения'], [4, 'Комедия'], [8, 'Драма'], [10, 'Фэнтези'], [22, 'Романтика'], [24, 'Фантастика'], [36, 'Повседневность'], [62, 'Исекай'], [7, 'Детектив'],
  [37, 'Сверхъестественное'], [23, 'Школа'], [30, 'Спорт'], [18, 'Меха'], [40, 'Психологическое'], [41, 'Триллер'], [14, 'Ужасы'], [13, 'Исторический'], [19, 'Музыка'], [63, 'Ияшикей'],
  [76, 'Выживание'], [27, 'Сёнен'], [42, 'Сейнен'], [25, 'Сёдзё'], [43, 'Дзёсей'], [38, 'Военное'], [17, 'Боевые искусства'], [31, 'Супер сила'], [29, 'Космос'], [82, 'Городское фэнтези'],
  [6, 'Демоны'], [32, 'Вампиры'], [21, 'Самураи'], [66, 'Махо-сёдзё'], [72, 'Реинкарнация'], [78, 'Путешествие во времени'], [20, 'Пародия'], [35, 'Гарем']].map(([id, t]) => [String(id), t]);
const thisYear = () => new Date().getFullYear();
// Период хранится строкой «с-по». С октября известен и зимний сезон следующего года.
function periods() {
  const out = [];
  for (let y = thisYear() + (new Date().getMonth() >= 9 ? 1 : 0); y >= 2010; y--) out.push([`${y}-${y}`, String(y)]);
  return [...out, ['2000-2009', '2000-е'], ['1990-1999', '1990-е'], ['1900-1989', 'До 1990']];
}
const span = p => p.split('-').map(Number);
const oneYear = p => p && span(p)[0] === span(p)[1];

export const empty = () => ({ status: '', kinds: [], season: '', period: '', genres: [] });
export const copy = f => ({ ...f, kinds: [...f.kinds], genres: [...f.genres] });
export const active = f => !!(f.status || f.kinds.length || f.season || f.period || f.genres.length);
// Нажатие на вариант. Сезон бывает только у конкретного года: без него берём текущий, а с десятилетием сезон снимаем.
export function toggle(f, group, value) {
  if (group === 'kinds' || group === 'genres') f[group] = f[group].includes(value) ? f[group].filter(v => v !== value) : [...f[group], value];
  else f[group] = f[group] === value ? '' : value;
  if (group === 'season' && f.season && !oneYear(f.period)) f.period = `${thisYear()}-${thisYear()}`;
  if (group === 'period' && !oneYear(f.period)) f.season = '';
}
const kindCodes = f => f.kinds.includes('special') ? [...f.kinds, 'tv_special'] : f.kinds;
const seasonYear = f => `${f.season} ${span(f.period)[0]}`;
export function params(f) {
  const p = {}, chips = [];
  if (f.genres.length) chips.push('genre@=' + f.genres.join(','));
  if (f.kinds.length) chips.push('type=' + kindCodes(f).join(','));
  if (f.season) p.season = seasonYear(f); else if (f.period) chips.push('yearseason=' + f.period);
  if (f.status) p.isAiring = +f.status;
  if (chips.length) p.chips = chips.join(';');
  return p;
}
export function matches(f, raw) {
  if (f.status && String(+raw.isAiring) !== f.status) return false;
  if (f.kinds.length && !kindCodes(f).includes(raw.type)) return false;
  if (f.season) { if (raw.season !== seasonYear(f)) return false; }
  else if (f.period) { const [a, b] = span(f.period); if (!(raw.year >= a && raw.year <= b)) return false; }
  const has = new Set((raw.genres || []).map(g => String(g.id)));
  return f.genres.every(g => has.has(g));
}
const groups = () => [['status', 'Статус', STATUSES], ['kinds', 'Тип', KINDS], ['season', 'Сезон', SEASONS], ['period', 'Год', periods()], ['genres', 'Жанры', GENRES, 'Если выбрать несколько, покажем аниме, где есть все сразу']];
const on = (f, group, v) => Array.isArray(f[group]) ? f[group].includes(v) : f[group] === v;
export const tags = f => groups().flatMap(([group, , list]) => list.filter(([v]) => on(f, group, v)).map(([value, title]) => ({ group, value, title })));
export const title = f => { const t = tags(f); return t.length === 1 ? t[0].title : 'По фильтрам'; };
export const formHTML = f => groups().map(([group, name, list, note]) => `<h4>${name}</h4>${note ? `<p class="hint">${note}</p>` : ''}<div class="chips" role="group" aria-label="${name}">${list.map(([v, t]) =>
  `<button type="button" class="chip ${on(f, group, v) ? 'on' : ''}" aria-pressed="${on(f, group, v)}" data-group="${group}" data-value="${v}">${t}</button>`).join('')}</div>`).join('');
