// «Загрузки»: серии без интернета на любом компьютере, как на телефоне. Файлы качает основной процесс (dl.rs),
// здесь — вкладка, значки на сериях, «Скачать все», настройки и запуск скачанной серии в обычном плеере.
import * as D from './data.js';
import { openPlayer } from './player.js';
import { esc, toast, plural, chooseTranslation, modal } from './app.js';
import * as Sv from './servers.js';
import * as F from './fillers.js';
import * as Sh from './shiki.js';

const $ = (s, el = document) => el.querySelector(s);
let enabled = false, items = [];
const listeners = new Set();
export const isEnabled = () => enabled;
export const find = id => items.find(d => d.id === id);
export const onChange = fn => { listeners.add(fn); return () => listeners.delete(fn); };

const QUALITIES = [[480, '480p'], [720, '720p'], [1080, '1080p'], [100000, 'Лучшее']];
const quality = () => D.S.get('dl-quality', 720);
const autoDelete = () => D.S.get('dl-autodelete', false);
const size = n => n >= 1e9 ? (n / 1e9).toFixed(1).replace('.', ',') + ' ГБ' : (n ? Math.max(1, Math.round(n / 1e6)) : 0) + ' МБ';
const ico = {
  dl: '<svg viewBox="0 0 24 24"><path d="M12 4v11M7 10.5l5 5 5-5M5 20h14"/></svg>',
  ok: '<svg viewBox="0 0 24 24"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>',
  wait: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="8"/><path d="M12 8v4l2.5 2.5"/></svg>',
  warn: '<svg viewBox="0 0 24 24"><path d="M12 4 2.5 20h19z"/><path d="M12 10v4.5M12 17.5v.5"/></svg>',
  play: '<svg class="fill" viewBox="0 0 24 24"><path d="M7 4.8v14.4a1 1 0 0 0 1.5.86l12-7.2a1 1 0 0 0 0-1.72l-12-7.2A1 1 0 0 0 7 4.8z"/></svg>',
  trash: '<svg viewBox="0 0 24 24"><path d="M4.5 7h15M9.5 7V4.5h5V7M6.5 7l1 13h9l1-13"/></svg>',
  retry: '<svg viewBox="0 0 24 24"><path d="M20 12a8 8 0 1 1-2.4-5.7M20 4v4h-4"/></svg>'
};

export async function init() {
  enabled = !!window.yoru.dl;
  if (!enabled) return;
  $('#nav-downloads').hidden = false;
  items = await window.yoru.dl.list();
  window.yoru.dl.onChanged(list => { items = list; paint(); });
  window.yoru.dl.onDone(d => toast(`Скачано: ${D.item(d.series).title} — ${d.episodeTitle}`));
  window.yoru.dl.onServerFailed(h => Sv.failed('https://' + h + '/'));
  cleanWatched();
  paint();
}
function paint() {
  trackSpeed();
  const busy = items.filter(d => d.state === 'queued' || d.state === 'running').length;
  const c = $('#nav-downloads .count');
  if (c.hidden !== !busy) c.hidden = !busy;
  if (c.textContent !== String(busy)) c.textContent = busy;
  paintMarks();
  listeners.forEach(fn => fn());
}

// Значок загрузки на карточке серии: скачать / в очереди / проценты / готово / ошибка.
export function mark(epId) {
  if (!enabled) return '';
  const d = find(epId);
  const [cls, inner, title] = !d ? ['', ico.dl, 'Скачать серию']
    : d.state === 'done' ? ['ok', ico.ok, 'Скачано — смотреть без интернета']
    : d.state === 'failed' ? ['bad', ico.warn, d.error]
    : d.state === 'running' && d.total ? ['run', `<b>${Math.floor(d.bytes / d.total * 100)}</b>`, 'Скачивается']
    : ['run', ico.wait, 'В очереди'];
  return `<span class="ep-dl ${cls}" data-dl="${epId}" title="${esc(title)}">${inner}</span>`;
}
// Значок заменяем, только если он правда изменился, — прогресс приходит каждую секунду.
const tpl = document.createElement('template');
function paintMarks() {
  document.querySelectorAll('.ep-dl[data-dl]').forEach(el => {
    tpl.innerHTML = mark(+el.dataset.dl);
    const n = tpl.content.firstElementChild;
    if (!n) el.remove(); else if (!el.isEqualNode(n)) el.replaceWith(n);
  });
}

// Клик по значку на странице аниме.
export async function episodeClick(it, ep) {
  const d = find(ep.id);
  if (d?.state === 'done') return play(d);
  if (d?.state === 'failed') return window.yoru.dl.retry(d.id);
  if (d) return toast('Серия уже скачивается — смотрите вкладку «Загрузки»');
  if (!(await window.yoru.signedIn())) return toast('Войдите в аккаунт Anime 365, чтобы скачивать');
  let list;
  try { list = await D.translations(ep, it); } catch (e) { return toast(e.message); }
  if (!list.length) return toast('Для этой серии пока нет переводов');
  chooseTranslation(ep, list, D.rememberedTranslation(it), t => download(it, ep, t));
}
const enqueue = (it, ep, t) => window.yoru.dl.enqueue({
  id: ep.id, seriesId: it.id, series: it.raw, episodeTitle: ep.title, episodeNumber: ep.number, episodeKind: ep.kind || '',
  translationId: t.id, translationTitle: t.name || t.group, translationKind: t.kind, translationSignature: t.signature, quality: quality(),
  server: Sv.auto() ? Sv.best() || '' : ''
});
export async function download(it, ep, t) {
  const r = await enqueue(it, ep, t);
  if (r.error) return toast(r.error);
  // Перевод запоминаем, но аниме не считаем начатым — как на телефоне.
  D.S.set('tr-' + it.id, t.signature);
  toast(r.data.state === 'done' ? 'Эта серия уже скачана' : `«${ep.title}» скачивается — без интернета она будет во вкладке «Загрузки»`);
}

// ---------- «Скачать все» на странице аниме ----------
// Как на телефоне: перевод выбирается один раз (запомненный — сразу), остальные серии встают в очередь
// тем же переводом. У каждой серии свои id переводов, поэтому ищем ту же команду, иначе тот же тип.
const adding = new Map();   // id аниме → { done, total }, пока серии ставятся в очередь
export function allLabel(it, eps) {
  const a = adding.get(it.id);
  if (a) return `${ico.dl}В очередь: ${a.done} из ${a.total}…`;
  const n = eps.filter(e => find(e.id)?.state === 'done').length;
  return (n === eps.length ? ico.ok : ico.dl) + (!n ? 'Скачать все' : n === eps.length ? 'Все скачаны' : `Скачано ${n} из ${eps.length}`);
}
export async function downloadAll(it, eps) {
  if (adding.has(it.id)) return toast('Серии уже ставятся в очередь');
  // Не скачавшиеся раньше — заново.
  const failed = eps.map(e => find(e.id)).filter(d => d?.state === 'failed');
  failed.forEach(d => window.yoru.dl.retry(d.id));
  const left = eps.filter(e => !find(e.id));
  if (!left.length) return toast(failed.length ? `Повторяю: ${failed.length} ${plural(failed.length, 'серия', 'серии', 'серий')}` : eps.every(e => find(e.id)?.state === 'done') ? 'Все серии уже скачаны — они во вкладке «Загрузки»' : 'Серии уже скачиваются — смотрите вкладку «Загрузки»');
  if (!(await window.yoru.signedIn())) return toast('Войдите в аккаунт Anime 365, чтобы скачивать');
  const unwatched = left.filter(e => !D.isDone(e.id));
  const pick = list => new Promise(ok => {
    // Просмотренные среди нескачанных есть — спрашиваем, качать ли их тоже.
    if (!unwatched.length || unwatched.length === list.length) return ok(list);
    const md = modal(`<h3>Скачать серии</h3><p class="hint">Скачанные серии смотрятся без интернета. Они хранятся в папке приложения.</p>
      <button class="tr" data-n="unwatched"><span class="name">Непросмотренные</span><span class="tag">${unwatched.length}</span></button>
      <button class="tr" data-n="all"><span class="name">Все нескачанные</span><span class="tag">${list.length}</span></button>`);
    md.el.addEventListener('click', e => { const b = e.target.closest('[data-n]'); if (!b) return; md.close(); ok(b.dataset.n === 'all' ? list : unwatched); });
  });
  const todo = await pick(left);
  let list;
  try { list = await D.translations(todo[0], it); } catch (e) { return toast(e.message); }
  if (!list.length) return toast('Для этой серии пока нет переводов');
  const remembered = D.rememberedTranslation(it), known = list.find(t => t.signature === remembered);
  if (known) queueAll(it, todo, known);
  else chooseTranslation({ title: 'Скачать все серии' }, list, remembered, t => queueAll(it, todo, t));
}
async function queueAll(it, eps, t) {
  D.S.set('tr-' + it.id, t.signature);
  const a = { done: 0, total: eps.length };
  adding.set(it.id, a); paint();
  let ok = 0, missed = 0, error = '';
  for (const ep of eps) {
    let tr = ep === eps[0] ? t : null;
    if (!tr) {
      try { const ts = await D.translations(ep, it); tr = ts.find(x => x.signature === t.signature) || ts.find(x => x.kind === t.kind); } catch {}
    }
    if (tr) { const r = await enqueue(it, ep, tr); if (r.error) error = r.error; else ok++; } else missed++;
    a.done++; paint();
  }
  adding.delete(it.id); paint();
  if (!ok && error) return toast(error);
  toast(`В очереди: ${ok} ${plural(ok, 'серия', 'серии', 'серий')}${missed ? ` · ${missed} без этого перевода` : ''} — смотрите вкладку «Загрузки»`);
}

// Просмотренные удаляются сами, если включено в настройках.
export function cleanWatched() {
  if (!enabled || !autoDelete()) return;
  const ids = items.filter(d => d.state === 'done' && D.isDone(d.id)).map(d => d.id);
  if (ids.length) window.yoru.dl.remove(ids);
}

// ---------- Просмотр скачанной серии ----------
export function play(d) {
  const it = D.item(d.series);
  const ep = { id: d.id, title: d.episodeTitle, number: d.episodeNumber };
  const t = { id: d.translationId, kind: d.translationKind, signature: d.translationSignature || d.translationKind + '|' };
  D.remember(t, ep, it);
  // Следующая — следующая по номеру скачанная серия этого аниме.
  const next = items.filter(x => x.seriesId === d.seriesId && x.state === 'done' && x.episodeNumber > d.episodeNumber).sort((a, b) => a.episodeNumber - b.episodeNumber)[0];
  openPlayer({
    options: [{ id: 'local', url: window.yoru.dlUrl ? window.yoru.dlUrl(d.video) : 'yoru://dl/' + encodeURIComponent(d.video), height: d.height, alternatives: [] }],
    downloads: [], offline: true,
    subtitles: d.subtitles || null,
    loadSubs: async () => { const r = await window.yoru.dl.text(d.id); if (r.error) throw new Error(r.error); return r.data; },
    title: it.title, episodeTitle: ep.title, key: 'position-' + t.id, episodeId: ep.id
  }, {
    next: next ? next.episodeTitle : null,
    onClose: goNext => { cleanWatched(); if (goNext && next) play(next); }
  });
}

// Скорость скачивания: по приросту байтов за последние несколько секунд (сглаживаем).
const rates = new Map();   // id → { bytes, at, speed }
function trackSpeed() {
  const now = Date.now();
  for (const d of items) {
    if (d.state !== 'running') { rates.delete(d.id); continue; }
    const r = rates.get(d.id);
    if (!r) { rates.set(d.id, { bytes: d.bytes, at: now, speed: 0 }); continue; }
    const dt = (now - r.at) / 1000;
    if (dt < 0.8) continue;
    const v = Math.max(0, (d.bytes - r.bytes) / dt);
    r.speed = r.speed ? r.speed * .6 + v * .4 : v; r.bytes = d.bytes; r.at = now;
  }
}
const speedText = d => { const v = rates.get(d.id)?.speed || 0; return v > 0 ? ' · ' + (v >= 1e6 ? (v / 1e6).toFixed(1).replace('.', ',') + ' МБ/с' : Math.round(v / 1e3) + ' КБ/с') : ''; };

// ---------- Вкладка «Загрузки» ----------
export function DownloadsView(_r, alive, main) {
  const page = document.createElement('div'); page.className = 'page'; main.append(page);
  let space = null;
  const refreshSpace = () => window.yoru.dl.space().then(s => { space = s; if (alive()) draw(); });
  const state = d => d.state === 'done' ? `${d.height ? d.height + 'p · ' : ''}${size(d.total || d.bytes)}`
    : d.state === 'failed' ? `<span class="bad">${esc(d.error)}</span>`
    : d.state === 'running' ? (d.total ? `${Math.floor(d.bytes / d.total * 100)}% · ${size(d.bytes)} из ${size(d.total)}${speedText(d)}` : 'Подготовка…')
    : 'В очереди';
  // Филлер, рекап и оценка серии с MyAnimeList (если пометки этого аниме уже загружены). Трейлеры и спецвыпуски — без них:
  // у них свой номер. У загрузок до 2.3.11 вида серии нет, их считаем обычными сериями.
  const marksOf = new Map();
  const extra = d => d.episodeKind === 'preview' || d.episodeKind === 'special' || !(d.episodeNumber > 0) || d.episodeNumber % 1;
  const kinds = d => { const m = extra(d) ? null : marksOf.get(d.seriesId); return m ? F.tag(m, d.episodeNumber) + F.score(m, d.episodeNumber) : ''; };
  const row = d => `<div class="dl-row ${d.state}"><button class="dl-main" data-act="${d.state === 'done' ? 'play' : d.state === 'failed' ? 'retry' : ''}" data-id="${d.id}">
      <span class="dl-ico">${d.state === 'done' ? ico.play : d.state === 'failed' ? ico.retry : ico.wait}</span>
      <span style="min-width:0"><b>${esc(d.episodeTitle)}</b>${kinds(d) ? `<span class="dl-kinds">${kinds(d)}</span>` : ''}<small>${esc(d.translationTitle)} · ${state(d)}</small></span>
      ${d.state === 'running' && d.total ? `<i class="dl-bar" style="width:${d.bytes / d.total * 100}%"></i>` : ''}</button>
    <button class="btn icon danger" data-act="remove" data-id="${d.id}" title="Удалить">${ico.trash}</button></div>`;
  // Набор строк и их состояния; пока он прежний, обновляем только проценты.
  let shape = '';
  const shapeOf = () => items.map(d => `${d.id}:${d.state}:${d.total ? 1 : 0}`).join(',');
  const draw = () => {
    shape = shapeOf();
    const groups = new Map();
    for (const d of items) { if (!groups.has(d.seriesId)) groups.set(d.seriesId, []); groups.get(d.seriesId).push(d); }
    for (const list of groups.values()) { const it = D.item(list[0].series); if (it.malId > 0) marksOf.set(it.id, F.get(it.malId)); }
    page.innerHTML = `<div class="page-head"><h1>Загрузки</h1></div>
      ${items.length ? [...groups.values()].map(list => {
        const it = D.item(list[0].series);
        list.sort((a, b) => a.episodeNumber - b.episodeNumber || a.created - b.created);
        const done = list.filter(d => d.state === 'done').length;
        return `<section class="dl-series"><div class="dl-head"><img src="${esc(it.posterSmall)}" alt="" loading="lazy" decoding="async"><div style="min-width:0"><h2>${esc(it.title)}</h2><span>Скачано: ${done} ${plural(done, 'серия', 'серии', 'серий')}${done < list.length ? ` · ещё ${list.length - done} не готово` : ''}</span></div>
          <button class="btn danger" data-act="remove-series" data-id="${it.id}">Удалить все</button></div>${list.map(row).join('')}</section>`;
      }).join('') : `<div class="state"><div><b>Здесь пока пусто</b>Нажмите ${ico.dl.replace('<svg', '<svg class="inline"')} на серии, чтобы смотреть её без интернета.</div></div>`}
      <div class="panel"><h2>Настройки загрузок</h2>
        <div class="kv"><span>Качество</span><div class="seg">${QUALITIES.map(([q, l]) => `<button data-q="${q}" class="${quality() === q ? 'on' : ''}">${l}</button>`).join('')}</div></div>
        <label class="kv"><span>Удалять просмотренные</span><input type="checkbox" id="autodel" ${autoDelete() ? 'checked' : ''}></label>
        ${space ? `<div class="kv"><span>Занято</span><b>${size(space.used)}</b></div><div class="kv"><span>Свободно на диске</span><b>${space.free ? size(space.free) : '—'}</b></div>` : ''}
      </div>`;
    $('#autodel', page).onchange = e => { D.S.set('dl-autodelete', e.target.checked); cleanWatched(); };
  };
  page.addEventListener('click', e => {
    const q = e.target.closest('[data-q]'); if (q) { D.S.set('dl-quality', +q.dataset.q); draw(); toast('Новое качество — для следующих загрузок'); return; }
    const b = e.target.closest('[data-act]'); if (!b || !b.dataset.act) return;
    const id = +b.dataset.id, d = find(id);
    if (b.dataset.act === 'play' && d) play(d);
    if (b.dataset.act === 'retry') window.yoru.dl.retry(id);
    if (b.dataset.act === 'remove') window.yoru.dl.remove(id).then(refreshSpace);
    if (b.dataset.act === 'remove-series') window.yoru.dl.remove(items.filter(x => x.seriesId === id).map(x => x.id)).then(refreshSpace);
  });
  const progress = () => {
    for (const d of items) {
      if (d.state !== 'running') continue;
      const b = page.querySelector(`.dl-main[data-id="${d.id}"]`); if (!b) continue;
      const small = b.querySelector('small'), text = `${d.translationTitle} · ${state(d)}`;
      if (small.textContent !== text) small.textContent = text;
      const bar = b.querySelector('.dl-bar'); if (bar) bar.style.width = d.bytes / d.total * 100 + '%';
    }
  };
  const off = onChange(() => {
    if (!alive()) return off();
    if (shapeOf() === shape) return progress();
    const y = main.scrollTop; draw(); main.scrollTop = y;
  });
  draw(); refreshSpace();
  // Пометки, которых ещё нет или которые устарели, догружаем (без сети — просто остаются прежние).
  const seen = new Set();
  for (const d of items) {
    if (seen.has(d.seriesId)) continue; seen.add(d.seriesId);
    const it = D.item(d.series); if (!(it.malId > 0)) continue;
    F.load(it.malId, Sh.ongoing(it)).then(m => { if (!m || !alive() || F.same(m, marksOf.get(it.id))) return; const y = main.scrollTop; draw(); main.scrollTop = y; });
  }
}
