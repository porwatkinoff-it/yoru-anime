// Плитки со статусом, как на Шикимори: карточка подкрашена цветом статуса, в углу постера — значок.
// Аниме берёт статус из списка Шикимори (shiki.js), манга — из закладок MangaLib (manga.js).
const ICONS = {
  check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  play: '<path d="M8 5.5v13l11-6.5z" fill="currentColor"/>',
  repeat: '<path d="M5 11a7 7 0 0 1 12.3-4.3L19 8.5M19 4v4.5h-4.5M19 13a7 7 0 0 1-12.3 4.3L5 15.5M5 20v-4.5h4.5"/>',
  clock: '<circle cx="12" cy="12" r="7.5"/><path d="M12 8v4l2.8 1.8"/>',
  pause: '<path d="M8.5 6v12M15.5 6v12"/>',
  cross: '<path d="M7 7l10 10M17 7L7 17"/>',
  heart: '<path d="M12 19s-7-4.4-7-9.2A3.8 3.8 0 0 1 12 7.6a3.8 3.8 0 0 1 7 2.2C19 14.6 12 19 12 19z" fill="currentColor"/>',
  bookmark: '<path d="M7.5 4.5h9v15L12 16l-4.5 3.5z" fill="currentColor"/>'
};
const safeColor = c => /^#[0-9a-f]{3,8}$/i.test(c || '') ? c : '#7c8aa0';
const attr = s => String(s).replace(/[&"<>]/g, c => ({ '&': '&amp;', '"': '&quot;', '<': '&lt;', '>': '&gt;' }[c]));

// m = { color, icon, title } или null.
export const markHTML = m => m ? `<span class="st-mark" style="--st:${safeColor(m.color)}" title="${attr(m.title || '')}"><svg viewBox="0 0 24 24" aria-hidden="true">${ICONS[m.icon] || ICONS.bookmark}</svg></span>` : '';
export const markAttrs = m => m ? ` st" style="--st:${safeColor(m.color)}` : '';

// Перекрасить уже нарисованную карточку (статус пришёл или поменялся после отрисовки).
export function applyMark(card, m) {
  if (!card) return;
  const had = card.classList.contains('st'), old = card.querySelector('.poster > .st-mark');
  if (!m && !had && !old) return;
  card.classList.toggle('st', !!m);
  if (m) card.style.setProperty('--st', safeColor(m.color)); else card.style.removeProperty('--st');
  old?.remove();
  if (m) card.querySelector('.poster')?.insertAdjacentHTML('beforeend', markHTML(m));
}
