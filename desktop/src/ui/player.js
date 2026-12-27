// Плеер: видео с запасными ссылками, качество, скорость, субтитры ASS, пропуск заставки и следующая серия.
import * as D from './data.js';
import * as Sv from './servers.js';
import { toAss } from './subtitles.js';

const SPEEDS = [0.75, 1, 1.25, 1.5, 2];
const SKIP = 88, NEXT_AT = 90, COUNTDOWN = 10;
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const fmt = s => { s = Math.max(0, Math.floor(s || 0)); const h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = String(s % 60).padStart(2, '0'); return h ? `${h}:${String(m).padStart(2, '0')}:${x}` : `${m}:${x}`; };
const svg = {
  play: '<svg class="fill" viewBox="0 0 24 24"><path d="M7 4.8v14.4a1 1 0 0 0 1.5.86l12-7.2a1 1 0 0 0 0-1.72l-12-7.2A1 1 0 0 0 7 4.8z"/></svg>',
  pause: '<svg class="fill" viewBox="0 0 24 24"><rect x="6" y="4.5" width="4.2" height="15" rx="1.2"/><rect x="13.8" y="4.5" width="4.2" height="15" rx="1.2"/></svg>',
  back10: '<svg viewBox="0 0 24 24"><path d="M4 12a8 8 0 1 0 2.4-5.7M4 4v4h4"/><text x="12" y="15.5" font-size="7" text-anchor="middle" fill="currentColor" stroke="none" font-weight="700">10</text></svg>',
  fwd10: '<svg viewBox="0 0 24 24"><path d="M20 12a8 8 0 1 1-2.4-5.7M20 4v4h-4"/><text x="12" y="15.5" font-size="7" text-anchor="middle" fill="currentColor" stroke="none" font-weight="700">10</text></svg>',
  close: '<svg viewBox="0 0 24 24"><path d="M15 5l-7 7 7 7"/></svg>',
  vol: '<svg viewBox="0 0 24 24"><path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z"/><path d="M15.5 9a4 4 0 0 1 0 6M18 6.5a7.5 7.5 0 0 1 0 11"/></svg>',
  mute: '<svg viewBox="0 0 24 24"><path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z"/><path d="m16 9.5 5 5M21 9.5l-5 5"/></svg>',
  subs: '<svg viewBox="0 0 24 24"><rect x="3" y="5.5" width="18" height="13" rx="2.5"/><path d="M7 13.5h4M13 13.5h4M7 10h10"/></svg>',
  gear: '<svg viewBox="0 0 24 24"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/></svg>',
  skip: '<svg viewBox="0 0 24 24"><path d="M5 6l7 6-7 6zM13 6l7 6-7 6z"/></svg>',
  dl: '<svg viewBox="0 0 24 24"><path d="M12 4v11M7 10.5l5 5 5-5M5 20h14"/></svg>',
  fs: '<svg viewBox="0 0 24 24"><path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/></svg>',
  unfs: '<svg viewBox="0 0 24 24"><path d="M9 4v5H4M15 4v5h5M9 20v-5H4M15 20v-5h5"/></svg>',
  pip: '<svg viewBox="0 0 24 24"><rect x="2.5" y="4.5" width="19" height="15" rx="2.5"/><rect class="fill" x="12" y="11.5" width="7" height="5.5" rx="1" fill="currentColor" stroke="none"/></svg>',
  unpip: '<svg viewBox="0 0 24 24"><path d="M4 9V4h5M20 15v5h-5M4 4l6.5 6.5M20 20l-6.5-6.5"/></svg>',
  eps: '<svg viewBox="0 0 24 24"><path d="M8 6.5h12M8 12h12M8 17.5h12"/><circle cx="4" cy="6.5" r=".6"/><circle cx="4" cy="12" r=".6"/><circle cx="4" cy="17.5" r=".6"/></svg>',
  next: '<svg class="fill" viewBox="0 0 24 24"><path d="M5 5.5v13a1 1 0 0 0 1.5.86L16 13.7V18a1 1 0 0 0 2 0V6a1 1 0 0 0-2 0v4.3L6.5 4.64A1 1 0 0 0 5 5.5z"/></svg>'
};

// Где субтитрам ASS нужен новый кадр. Статичная строка между своим началом и концом не меняется:
// меняются только границы строк и анимация — \t, \move и \fad в своих окнах, а караоке, Banner и Scroll всю строку.
function assTimeline(text) {
  const at = text.indexOf('[Events]'); if (at < 0) return null;
  const time = s => { const m = /(\d+):(\d+):(\d+)[.:](\d+)/.exec(s); return m ? m[1] * 3600 + m[2] * 60 + +m[3] + m[4] / 100 : NaN; };
  let fmt = null; const cuts = [], moving = [];
  for (const raw of text.slice(at + 8).split('\n')) {
    const line = raw.trimStart();
    if (line[0] === '[') break;
    if (line.startsWith('Format:')) fmt = line.slice(7).split(',').map(s => s.trim().toLowerCase());
    if (!fmt || !line.startsWith('Dialogue:')) continue;
    const f = line.slice(9).split(','), get = k => f[fmt.indexOf(k)] || '';
    const a = time(get('start')), b = time(get('end'));
    if (!(b > a)) continue;
    cuts.push(a, b);
    const body = f.slice(fmt.indexOf('text')).join(','), dur = (b - a) * 1000;
    // Окна анимации в мс от начала строки — по тем же правилам, что у libass; непонятный тег — вся строка.
    let spans = /^\s*(banner|scroll)/i.test(get('effect')) || /\\(k[fot]?|K)\s*\d/.test(body) ? null : [];
    for (const [, tag, args] of body.matchAll(/\\(t|move|fade?)\s*\(([^\\)]*)/g)) {
      if (!spans) break;
      const n = args.split(',').map(x => parseFloat(x)), bad = n.findIndex(x => !isFinite(x)), cnt = bad < 0 ? n.length : bad;
      if (tag === 't' && (cnt === 2 || cnt === 3)) spans.push([n[0], n[1] || dur]);
      else if (tag === 'move' && cnt === 6 && (n[4] > 0 || n[5] > 0)) spans.push([n[4], n[5]]);
      else if (tag !== 't' && tag !== 'move' && cnt === 2) spans.push([0, n[0]], [dur - n[1], dur]);
      else if (tag !== 't' && tag !== 'move' && cnt === 7) spans.push([n[3], n[4]], [n[5], n[6]]);
      else spans = null;
    }
    if (!spans) { moving.push([a, b]); continue; }
    for (const [x, y] of spans) {
      const from = a + Math.max(0, Math.min(x, y)) / 1000, to = a + Math.min(dur, Math.max(x, y)) / 1000;
      if (to > from) { cuts.push(from, to); moving.push([from, to]); }
    }
  }
  if (!fmt) return null;
  cuts.sort((x, y) => x - y);
  moving.sort((x, y) => x[0] - y[0]);
  const runs = [];
  for (const m of moving) { const l = runs[runs.length - 1]; if (l && m[0] <= l[1]) l[1] = Math.max(l[1], m[1]); else runs.push(m); }
  // Сколько элементов массива не позже t — двоичным поиском.
  const count = (list, t, key) => { let lo = 0, hi = list.length; while (lo < hi) { const mid = (lo + hi) >> 1; if (key(list[mid]) <= t) lo = mid + 1; else hi = mid; } return lo; };
  return {
    cut: t => { const k = count(cuts, t, x => x); return [cuts[k - 1] ?? -Infinity, cuts[k] ?? Infinity]; },
    moving: t => { const k = count(runs, t, r => r[0]); return k > 0 && t < runs[k - 1][1]; }
  };
}

let current = null;
// Следующая серия открывается в том же маленьком окне: новый плеер забирает режим картинки в картинке.
let keepPip = false, keepPipTimer;
export function openPlayer(pb, opts) { current?.close(false); current = new Player(pb, opts); }

class Player {
  constructor(pb, { next, onClose, download, episodes }) {
    this.pb = pb; this.nextTitle = next; this.onClose = onClose; this.saveOffline = download; this.episodes = episodes;
    this.options = pb.options;
    const want = D.S.get('quality', 0);
    this.option = (want && this.options.find(o => o.height <= want)) || this.options[0];
    this.urls = [this.option.url, ...this.option.alternatives]; this.urlIndex = 0;
    this.subsOn = !!pb.subtitles; this.subDelay = 0;
    this.countdown = null; this.dismissedNext = false; this.lastSave = 0; this.closed = false;
    this.build();
    this.load(this.resumeAt());
  }
  resumeAt() {
    const ms = D.S.get(this.pb.key, 0);
    return ms > 5000 ? ms / 1000 : 0;
  }
  build() {
    const el = this.el = document.createElement('div');
    el.id = 'player';
    el.innerHTML = `<video playsinline preload="auto"></video>
      <div class="p-loading"><div class="spinner"></div></div>
      <div class="p-chrome">
        <div class="p-top"><button class="pbtn" data-a="close" title="Назад (Esc)">${svg.close}</button><div class="titles"><b>${esc(this.pb.title)}</b><span>${esc(this.pb.episodeTitle)}</span></div></div>
        <div class="p-bottom">
          <div class="p-seek"><div class="track"><div class="buf"></div><div class="fill"></div><div class="knob"></div></div><div class="tip"></div></div>
          <div class="p-row">
            <button class="pbtn big" data-a="toggle" title="Пауза (пробел)">${svg.pause}</button>
            <button class="pbtn" data-a="back" title="−10 с (←)">${svg.back10}</button>
            <button class="pbtn" data-a="fwd" title="+10 с (→)">${svg.fwd10}</button>
            <button class="pbtn" data-a="mute" title="Звук (M)">${svg.vol}</button><input class="p-volume" type="range" min="0" max="1" step="0.02">
            <span class="time">0:00 / 0:00</span>
            <div class="p-spacer"></div>
            <button class="pbtn" data-a="skip" title="Пропустить заставку (S)">${svg.skip}<span>+${SKIP} с</span></button>
            ${this.episodes ? `<button class="pbtn" data-a="eps" title="Серии (E)">${svg.eps}</button>` : ''}
            ${this.nextTitle ? `<button class="pbtn" data-a="next" title="Следующая серия (N)">${svg.next}</button>` : ''}
            ${this.pb.subtitles ? `<button class="pbtn" data-a="subs" title="Субтитры">${svg.subs}</button>` : ''}
            <button class="pbtn" data-a="settings" title="Качество и скорость">${svg.gear}</button>
            ${this.saveOffline ? `<button class="pbtn" data-a="download" title="Скачать серию">${svg.dl}</button>` : ''}
            ${window.yoru.pip ? `<button class="pbtn" data-a="pip" title="Картинка в картинке — поверх всех окон (P)">${svg.pip}</button>` : ''}
            <button class="pbtn" data-a="fs" title="Во весь экран (F)">${svg.fs}</button>
          </div>
        </div>
      </div>
      <button class="pill" data-a="next">${svg.next}<span></span></button>
      <div class="p-flash"></div>`;
    document.body.append(el);
    const v = this.v = el.querySelector('video');
    const q = s => el.querySelector(s);
    this.ui = { fill: q('.fill'), knob: q('.knob'), time: q('.time'), buf: q('.buf'), pill: q('.pill'), toggle: q('[data-a=toggle]') };
    this.idle = false; this.poked = -Infinity;
    v.volume = D.S.get('volume', 1); v.muted = D.S.get('muted', false);
    v.playbackRate = D.S.get('speed', 1);
    el.querySelector('.p-volume').value = v.volume;
    this.listen();
    this.poke();
    this.media();
    if (keepPip) { keepPip = false; clearTimeout(keepPipTimer); this.setPipUi(true); }
  }
  // Медиаклавиши, наушники и «Сейчас играет» в системе (macOS, Windows, Linux MPRIS).
  media() {
    const ms = navigator.mediaSession; if (!ms) return;
    const v = this.v;
    try {
      ms.metadata = new MediaMetadata({ title: this.pb.episodeTitle || '', artist: this.pb.title || '', album: 'Yoru', artwork: this.pb.poster ? [{ src: this.pb.poster, sizes: '512x768' }] : [] });
      const set = (a, f) => { try { ms.setActionHandler(a, f); } catch {} };
      set('play', () => v.play().catch(() => {}));
      set('pause', () => v.pause());
      set('seekbackward', e => this.seek(-(e?.seekOffset || 10)));
      set('seekforward', e => this.seek(e?.seekOffset || 10));
      set('seekto', e => { if (e?.seekTime != null) v.currentTime = e.seekTime; });
      set('nexttrack', this.nextTitle ? () => this.close(true) : null);
      const pos = () => { try { if (v.duration) ms.setPositionState({ duration: v.duration, position: Math.min(v.currentTime, v.duration), playbackRate: v.playbackRate || 1 }); } catch {} };
      v.addEventListener('play', () => { ms.playbackState = 'playing'; pos(); });
      v.addEventListener('pause', () => { ms.playbackState = 'paused'; pos(); });
      v.addEventListener('seeked', pos); v.addEventListener('loadedmetadata', pos);
    } catch {}
  }
  unmedia() {
    const ms = navigator.mediaSession; if (!ms) return;
    try { ms.metadata = null; ms.playbackState = 'none'; for (const a of ['play', 'pause', 'seekbackward', 'seekforward', 'seekto', 'nexttrack']) ms.setActionHandler(a, null); } catch {}
  }
  load(at) {
    const v = this.v;
    this.error(null);
    this.busy(true);
    v.src = this.urls[this.urlIndex];
    v.playbackRate = D.S.get('speed', 1);
    const start = () => { if (at > 0 && at < v.duration - 60) v.currentTime = at; v.play().catch(() => {}); this.attachSubs(); };
    v.addEventListener('loadedmetadata', start, { once: true });
  }
  // Ошибка источника: следующая ссылка того же качества, затем качество ниже.
  fallback() {
    const at = this.v.currentTime || this.resumeAt();
    Sv.failed(this.urls[this.urlIndex]);
    if (this.urlIndex + 1 < this.urls.length) { this.urlIndex++; return this.load(at); }
    const i = this.options.indexOf(this.option);
    if (i + 1 < this.options.length) { this.option = this.options[i + 1]; this.urls = [this.option.url, ...this.option.alternatives]; this.urlIndex = 0; this.flash(`Переключаемся на ${this.option.height}p`); return this.load(at); }
    this.error('Видео не загружается. Попробуйте другой перевод или проверьте интернет.');
  }
  error(msg) {
    this.el.querySelector('.p-error')?.remove();
    if (!msg) return;
    this.busy(false);
    this.el.insertAdjacentHTML('beforeend', `<div class="p-error"><div><b>Не удалось воспроизвести</b><br>${esc(msg)}<br><br><button class="btn" data-a="retry">Повторить</button> <button class="btn" data-a="close">Закрыть</button></div></div>`);
  }
  async attachSubs() {
    if (!this.pb.subtitles || this.subs || !this.subsOn) return;
    let renderer;
    try {
      if (!this.subText) {
        if (this.pb.loadSubs) this.subText = toAss(await this.pb.loadSubs());
        else { const r = await window.yoru.text(this.pb.subtitles); if (r.error) throw new Error(r.error); this.subText = toAss(r.data); }
      }
      if (this.closed || this.subs || !this.subsOn) return;
      // Пути — абсолютные: воркер лежит в vendor/ и относительные считал бы от себя.
      const vendor = f => new URL('vendor/' + f, location.href).href;
      this.subs = renderer = new window.JASSUB({
        video: this.v, subContent: this.subText,
        workerUrl: vendor('jassub-worker.js'), wasmUrl: vendor('jassub-worker.wasm'), modernWasmUrl: vendor('jassub-worker-modern.wasm'),
        // Первый кадр может быть единственным для статичной реплики. Загружаем шрифт до него.
        fonts: [vendor('default.woff2')], defaultFont: 'liberation sans',
        queryFonts: typeof window.queryLocalFonts === 'function' ? 'local' : false,
        // На Retina холст был бы в 1,5–2 раза выше видео; 1080 строк хватает для резких субтитров.
        maxRenderHeight: 1080,
        timeOffset: this.subDelay
      });
      const line = assTimeline(this.subText);
      if (line) this.pace = this.paceSubs(renderer, line);
      await renderer.ready;
      if (this.subs === renderer && this.v.paused) this.pace?.kick();
    } catch (e) {
      if (this.subs !== renderer && (renderer || this.subs)) return;
      this.detachSubs();
      if (!this.closed && this.subsOn) this.flash('Субтитры не загрузились');
      console.error(e);
    }
  }
  detachSubs() { this.pace?.stop(); this.pace = null; this.subs?.destroy().catch(console.error); this.subs = null; }
  // JASSUB зовёт libass на каждом кадре видео, даже когда на экране та же строка. Кадры смотрим
  // только около границ строк и пока идёт анимация, рисуем — когда граница пройдена, а между
  // границами ждём таймером до следующей.
  paceSubs(s, line) {
    const v = this.v, AHEAD = 0.12, AFTER = 0.06, EPS = 0.002;
    // gen отсекает запросы кадра, ставшие лишними после перемотки или паузы; drawn — время libass на холсте.
    let pending = true, gen = 0, timer = 0, meta = null, drawn = NaN, kicked = 0;
    let fallbackTime = -Infinity;
    const want = force => {
      if (s._destroyed || (pending && !force)) return;
      pending = true; const g = ++gen;
      v.requestVideoFrameCallback((_now, m) => { if (g === gen) frame(m); });
    };
    const draw = m => {
      const t = m.mediaTime + s.timeOffset, [prev, next] = line.cut(t);
      const moving = line.moving(t);
      // Пока граница не пройдена и ничего не движется, на холсте та же картинка (EPS — запас на округление в libass).
      const inside = x => x - EPS > prev && x + EPS < next;
      if (moving || !(inside(drawn) && inside(t))) { drawn = t; s.manualRender(m); }
      return { t, prev, next, moving };
    };
    const frame = m => {
      pending = false; if (s._destroyed) return;
      meta = m; clearTimeout(timer);
      // Запоздавший кадр не должен вернуть уже сменившуюся реплику.
      const { t, prev, next, moving } = draw(m.mediaTime < fallbackTime ? { ...m, mediaTime: fallbackTime } : m);
      if (moving || next - t < AHEAD || t - prev < AFTER) want();
      // Сразу после перемотки или смены скорости часы видео ещё догоняют — спим не дольше полсекунды.
      else if (!v.paused && next < Infinity) timer = setTimeout(() => want(), Math.min((next - t - AHEAD) / v.playbackRate * 1000, performance.now() - kicked < 500 ? 500 : Infinity));
    };
    // Первый кадр JASSUB запрашивает сам, когда готов воркер.
    s._handleRVFC = m => { if (!gen) frame(m); };
    // WebKit может задержать уведомление о кадре, хотя видео продолжает играть.
    const syncTime = () => {
      if (s._destroyed || !s.renderer || v.paused || v.seeking || v.readyState < 2 || !v.videoWidth) return;
      const time = v.currentTime;
      if (meta && time - meta.mediaTime < 0.25) return;
      fallbackTime = time;
      const size = meta || { width: v.videoWidth, height: v.videoHeight };
      draw({ ...size, mediaTime: time });
    };
    // Перемотка, пауза, скорость, задержка, возврат в окно: перерисовать сейчас и заново решить, когда нужен кадр.
    const kick = () => {
      clearTimeout(timer);
      if (s._destroyed || !s.renderer || !v.videoWidth) return;
      kicked = performance.now(); drawn = NaN; fallbackTime = -Infinity;
      const size = meta || { width: v.videoWidth, height: v.videoHeight };
      meta = null;
      if (v.paused) s.manualRender({ ...size, mediaTime: v.currentTime }, true);
      want(true);
    };
    const shown = () => { if (!document.hidden) kick(); };
    document.addEventListener('visibilitychange', shown);
    v.addEventListener('timeupdate', syncTime);
    return {
      kick,
      stop: () => {
        clearTimeout(timer);
        document.removeEventListener('visibilitychange', shown);
        v.removeEventListener('timeupdate', syncTime);
      }
    };
  }

  // Значок загрузки: при открытии, перемотке и смене качества, пока видео ждёт данных.
  // Появляется через 250 мс, чтобы быстрая перемотка по уже скачанному не мигала.
  busy(on) {
    clearTimeout(this.busyTimer);
    if (!on) return this.el.classList.remove('loading');
    if (!this.el.classList.contains('loading')) this.busyTimer = setTimeout(() => this.el.classList.add('loading'), 250);
  }
  listen() {
    const v = this.v, el = this.el;
    v.addEventListener('waiting', () => this.busy(true));
    v.addEventListener('seeking', () => { this.busy(true); this.stopCountdown(); });
    v.addEventListener('play', () => this.stopCountdown());
    v.addEventListener('playing', () => this.busy(false));
    // На паузе ждать нечего, как только кадр готов.
    v.addEventListener('canplay', () => { if (v.paused) this.busy(false); });
    v.addEventListener('seeked', () => { if (v.paused ? v.readyState >= 2 : v.readyState >= 3) this.busy(false); });
    v.addEventListener('error', () => { if (!this.closed && v.src) this.fallback(); });
    v.addEventListener('play', () => this.paintPlay());
    v.addEventListener('pause', () => { this.paintPlay(); this.save(); this.poke(); });
    v.addEventListener('timeupdate', () => this.tick());
    // WebKit на Linux после перемотки играет, но «playing» не присылает: раз время идёт, значок загрузки не нужен.
    let last = -1;
    v.addEventListener('timeupdate', () => {
      const t = v.currentTime, step = t - last; last = t;
      if (step > 0 && step < 2 && !v.paused && !v.seeking) this.busy(false);
    });
    v.addEventListener('seeked', () => this.save());
    v.addEventListener('progress', () => this.paintBuffer());
    v.addEventListener('ended', () => this.ended());
    for (const e of ['play', 'playing', 'pause', 'seeked', 'ratechange']) v.addEventListener(e, () => this.pace?.kick());
    v.addEventListener('volumechange', () => { D.S.set('volume', v.volume); D.S.set('muted', v.muted); el.querySelector('[data-a=mute]').innerHTML = v.muted || !v.volume ? svg.mute : svg.vol; });
    v.addEventListener('click', () => this.toggle());
    v.addEventListener('dblclick', () => this.fullscreen());
    el.querySelector('.p-volume').addEventListener('input', e => { v.volume = +e.target.value; v.muted = false; });
    el.addEventListener('mousemove', () => this.poke());
    el.addEventListener('click', e => {
      const b = e.target.closest('[data-a]');
      if (!e.target.closest('.menu') && !e.target.closest('[data-a=settings],[data-a=subs],[data-a=eps]')) this.closeMenu();
      if (!b) return;
      ({
        close: () => this.close(false), toggle: () => this.toggle(), back: () => this.seek(-10), fwd: () => this.seek(10),
        mute: () => { v.muted = !v.muted; }, skip: () => this.seek(SKIP, true), next: () => this.close(true),
        subs: () => this.subsMenu(b), settings: () => this.settingsMenu(b), eps: () => this.episodesMenu(b), download: () => this.downloadMenu(b),
        fs: () => this.fullscreen(), pip: () => this.pip(), retry: () => { this.urlIndex = 0; this.load(v.currentTime || this.resumeAt()); }
      })[b.dataset.a]?.();
    });
    // Перемотка по полосе.
    const seek = el.querySelector('.p-seek'), tip = seek.querySelector('.tip');
    const at = e => { const r = seek.getBoundingClientRect(); return Math.min(1, Math.max(0, (e.clientX - r.left) / r.width)); };
    seek.addEventListener('mousemove', e => { const f = at(e); tip.style.left = f * 100 + '%'; tip.textContent = fmt(f * (v.duration || 0)); });
    seek.addEventListener('mousedown', e => {
      const move = ev => { if (v.duration) { v.currentTime = at(ev) * v.duration; this.tick(); } };
      move(e);
      const up = () => { window.removeEventListener('mousemove', move); window.removeEventListener('mouseup', up); };
      window.addEventListener('mousemove', move); window.addEventListener('mouseup', up);
    });
    this.keys = e => {
      if (e.target.matches?.('input[type=text],input[type=search]')) return;
      // Буквы — по физической клавише, чтобы работали и в русской раскладке.
      const k = e.code.startsWith('Key') ? e.code.slice(3).toLowerCase() : e.key;
      if (e.metaKey || e.ctrlKey || e.altKey) return;
      const handled = {
        ' ': () => this.toggle(), k: () => this.toggle(), ArrowLeft: () => this.seek(-10), ArrowRight: () => this.seek(10),
        j: () => this.seek(-10), l: () => this.seek(10),
        ArrowUp: () => { v.volume = Math.min(1, v.volume + .1); v.muted = false; this.flash(`Громкость ${Math.round(v.volume * 100)}%`); },
        ArrowDown: () => { v.volume = Math.max(0, v.volume - .1); this.flash(`Громкость ${Math.round(v.volume * 100)}%`); },
        f: () => this.fullscreen(), p: () => this.pip(), m: () => { v.muted = !v.muted; }, s: () => this.seek(SKIP, true),
        n: () => this.nextTitle && this.close(true),
        e: () => { const b = el.querySelector('[data-a=eps]'); if (b) { this.poke(); this.episodesMenu(b); } },
        // OK на пульте: пауза, если фокус не на кнопке плеера (иначе Enter нажал бы карточку под плеером).
        Enter: () => { const f = document.activeElement; if (f && el.contains(f) && f !== el) f.click(); else this.toggle(); },
        Escape: () => { if (this.menu) this.closeMenu(); else if (this.stopCountdown()) this.poke(); else if (this.fs) this.fullscreen(false); else if (this.inPip) this.pip(false); else this.close(false); }
      }[k];
      if (handled) { e.preventDefault(); e.stopPropagation(); handled(); this.poke(); }
    };
    document.addEventListener('keydown', this.keys, true);
    this.offFs = window.yoru.onFullscreen(on => { this.fs = on; el.classList.toggle('fs', on); el.querySelector('[data-a=fs]').innerHTML = on ? svg.unfs : svg.fs; });
  }
  poke() {
    // mousemove приходит десятки раз в секунду — таймер переставляем не чаще 4 раз в секунду.
    const now = performance.now();
    if (!this.idle && now - this.poked < 250) return;
    this.poked = now;
    if (this.idle) { this.idle = false; this.el.classList.remove('idle'); this.tick(); }
    clearTimeout(this.idleTimer);
    this.idleTimer = setTimeout(() => { if (!this.v.paused && !this.menu) { this.idle = true; this.el.classList.add('idle'); } }, 2800);
  }
  toggle() { const v = this.v; if (v.paused) v.play().catch(() => {}); else v.pause(); }
  seek(d, skip) {
    const v = this.v; if (!v.duration) return;
    v.currentTime = Math.min(v.duration - 1, Math.max(0, v.currentTime + d));
    this.flash(skip ? `Заставка пропущена · ${fmt(v.currentTime)}` : (d > 0 ? '+' : '−') + Math.abs(d) + ' с');
    this.tick();
  }
  async fullscreen(on = !this.fs) {
    if (on && this.inPip) await this.pip(false);
    window.yoru.fullscreen(on);
  }
  // Картинка в картинке: окно Yoru становится маленьким плеером поверх остальных окон (src-tauri/src/main.rs, pip).
  async pip(on = !this.inPip) {
    if (!window.yoru.pip || this.pipBusy || on === !!this.inPip) return;
    this.pipBusy = true; this.closeMenu();
    const v = this.v;
    try { await window.yoru.pip(on, v.videoWidth && v.videoHeight ? v.videoWidth / v.videoHeight : null); } catch { on = !!this.inPip; }
    this.pipBusy = false;
    if (this.closed) { if (on) window.yoru.pip(false).catch(() => {}); return; }
    this.setPipUi(on);
  }
  setPipUi(on) {
    this.inPip = on;
    this.el.classList.toggle('pip', on);
    document.documentElement.classList.toggle('in-pip', on);
    const b = this.el.querySelector('[data-a=pip]');
    if (b) { b.innerHTML = on ? svg.unpip : svg.pip; b.title = on ? 'Вернуть окно (P)' : 'Картинка в картинке — поверх всех окон (P)'; }
    this.pace?.kick(); this.poke();
  }
  flash(text) {
    const f = this.el.querySelector('.p-flash'); f.textContent = text; f.classList.add('show');
    clearTimeout(this.flashTimer); this.flashTimer = setTimeout(() => f.classList.remove('show'), 1400);
  }
  paintPlay() { this.ui.toggle.innerHTML = this.v.paused ? svg.play : svg.pause; }
  paintBuffer() {
    if (this.idle) return;
    const v = this.v, b = v.buffered;
    for (let i = 0; i < b.length; i++) if (b.start(i) <= v.currentTime + 1) this.ui.buf.style.width = (v.duration ? b.end(i) / v.duration * 100 : 0) + '%';
  }
  tick() {
    const v = this.v, d = v.duration || 0, t = v.currentTime;
    const f = d ? t / d : 0;
    // Пока панель скрыта, полосу и время не перерисовываем.
    if (!this.idle) {
      this.ui.fill.style.width = f * 100 + '%';
      this.ui.knob.style.left = f * 100 + '%';
      this.ui.time.textContent = `${fmt(t)} / ${fmt(d)}`;
      this.paintBuffer();
    }
    if (!d) return;
    if (Date.now() - this.lastSave > 15000) this.save();
    // Как на телефонах: 90% или (после середины) осталось ≤ 3 минут — эндинг и превью не обязательны.
    if (!this.markedDone && (f >= .9 || (f >= .5 && d - t <= 180))) { this.markedDone = true; D.markDone(this.pb.episodeId); }
    // «Следующая серия» в последние 90 секунд.
    const pill = this.ui.pill;
    const show = this.nextTitle && !this.dismissedNext && d - t < NEXT_AT && d > NEXT_AT * 3;
    pill.classList.toggle('show', !!show || this.countdown != null);
    const label = pill.querySelector('span');
    if (show && this.countdown == null && label.textContent !== this.nextTitle) label.textContent = this.nextTitle;
  }
  save() {
    const v = this.v, d = v.duration; if (!d) return;
    this.lastSave = Date.now();
    const t = v.currentTime;
    // У самого конца позицию не храним — серия начнётся сначала.
    D.savePosition(this.pb.key, d - t < 60 ? 0 : t * 1000);
    if (!D.isDone(this.pb.episodeId)) { D.S.set('watch-' + this.pb.episodeId, Math.min(1, t / d)); D.S.set('ts-watch-' + this.pb.episodeId, D.now()); }
  }
  ended() {
    this.save(); D.markDone(this.pb.episodeId);
    if (!this.nextTitle) { this.paintPlay(); this.poke(); return; }
    let left = COUNTDOWN;
    const pill = this.el.querySelector('.pill'), label = pill.querySelector('span');
    const paint = () => { label.textContent = `${this.nextTitle} через ${left}`; };
    this.countdown = setInterval(() => { left--; if (left <= 0) this.close(true); else paint(); }, 1000);
    paint(); pill.classList.add('show');
    this.idle = false; this.el.classList.remove('idle');
  }

  // Перемотка, запуск или Esc во время отсчёта — зритель остаётся на этой серии.
  stopCountdown() {
    if (this.countdown == null) return false;
    clearInterval(this.countdown); this.countdown = null; this.dismissedNext = true;
    this.ui.pill.classList.remove('show');
    return true;
  }

  // ---------- Меню ----------
  closeMenu() { this.menu?.remove(); this.menu = null; }
  openMenu(anchor, html, onClick) {
    const was = this.menu?.dataset.for === anchor.dataset.a;
    this.closeMenu(); if (was) return;
    const m = this.menu = document.createElement('div');
    m.className = 'menu'; m.dataset.for = anchor.dataset.a; m.innerHTML = html;
    this.el.querySelector('.p-bottom').append(m);
    const r = anchor.getBoundingClientRect();
    m.style.right = Math.max(12, window.innerWidth - r.right - 40) + 'px';
    m.addEventListener('click', e => { e.stopPropagation(); const b = e.target.closest('button'); if (b) onClick(b); });
  }
  // Любая серия того же сезона: плеер закрывается и включает её тем же переводом.
  episodesMenu(anchor) {
    const list = this.episodes.list;
    this.openMenu(anchor, `<div class="mh">Серии</div>${list.map(e => `<button data-ep="${e.id}" class="${e.current ? 'on' : ''}"><span>${esc(e.title)}</span>${e.done && !e.current ? '<small class="ep-done">просмотрено</small>' : ''}</button>`).join('')}`, b => {
      const id = +b.dataset.ep; if (!id || list.find(e => e.id === id)?.current) return this.closeMenu();
      this.episodes.pick(id); this.close(true);
    });
    this.menu?.classList.add('eps');
    this.menu?.querySelector('button.on')?.scrollIntoView({ block: 'center' });
  }
  settingsMenu(anchor) {
    const v = this.v;
    const draw = () => `<div class="mh">Качество</div>${this.options.map((o, i) => `<button data-q="${i}" class="${o === this.option ? 'on' : ''}">${o.height >= 2160 ? '4K' : o.height ? o.height + 'p' : 'Авто'}</button>`).join('')}
      <div class="mh">Скорость</div>${SPEEDS.map(s => `<button data-s="${s}" class="${v.playbackRate === s ? 'on' : ''}">${s === 1 ? 'Обычная' : String(s).replace('.', ',') + '×'}</button>`).join('')}`;
    this.openMenu(anchor, draw(), b => {
      if (b.dataset.q) {
        const o = this.options[+b.dataset.q];
        if (o !== this.option) { const at = v.currentTime, playing = !v.paused; this.option = o; this.urls = [o.url, ...o.alternatives]; this.urlIndex = 0; D.S.set('quality', o.height); this.detachSubs(); this.load(at); if (!playing) v.addEventListener('playing', () => v.pause(), { once: true }); }
      } else { v.playbackRate = +b.dataset.s; D.S.set('speed', v.playbackRate); }
      this.menu.innerHTML = draw();
    });
  }
  subsMenu(anchor) {
    const draw = () => `<div class="mh">Субтитры</div><button data-on="1" class="${this.subsOn ? 'on' : ''}">Включены</button><button data-on="0" class="${this.subsOn ? '' : 'on'}">Выключены</button>
      <div class="mh">Задержка</div><div class="delay"><button data-d="-0.5">−</button><span>${this.subDelay > 0 ? '+' : ''}${this.subDelay.toFixed(1).replace('.', ',')} с</span><button data-d="0.5">+</button></div>`;
    this.openMenu(anchor, draw(), b => {
      if (b.dataset.on) { this.subsOn = b.dataset.on === '1'; if (this.subsOn) this.attachSubs(); else this.detachSubs(); }
      if (b.dataset.d) { this.subDelay = Math.round((this.subDelay + +b.dataset.d) * 10) / 10; if (this.subs) { this.subs.timeOffset = this.subDelay; this.pace?.kick(); } }
      this.menu.innerHTML = draw();
    });
  }
  downloadMenu(anchor) {
    // Серия встаёт в очередь вкладки «Загрузки», как на телефоне.
    this.saveOffline?.();
  }

  close(goNext) {
    if (this.closed) return;
    this.closed = true;
    this.save();
    clearInterval(this.countdown); clearTimeout(this.idleTimer); clearTimeout(this.busyTimer);
    document.removeEventListener('keydown', this.keys, true);
    this.offFs?.();
    this.detachSubs();
    this.v.pause(); this.v.removeAttribute('src'); this.v.load();
    this.unmedia();
    if (this.fs) window.yoru.fullscreen(false);
    if (this.inPip && goNext && !this.pipBusy) {
      // Если следующая серия не откроется, окно всё равно вернётся к обычному размеру.
      keepPip = true; clearTimeout(keepPipTimer);
      keepPipTimer = setTimeout(() => { if (keepPip) { keepPip = false; document.documentElement.classList.remove('in-pip'); window.yoru.pip(false).catch(() => {}); } }, 15000);
    } else if (this.inPip || this.pipBusy) { document.documentElement.classList.remove('in-pip'); window.yoru.pip(false).catch(() => {}); }
    this.inPip = false;
    this.el.remove();
    if (current === this) current = null;
    this.onClose?.(goNext);
  }
}
