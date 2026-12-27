const fit = new ResizeObserver(es => es.forEach(e => { e.target.firstElementChild.style.transform = `scale(${e.contentRect.width / 820})`; }));
document.querySelectorAll('.win-frame').forEach(n => fit.observe(n));

// The notch appears after the first screen and marks the section you are reading.
const notch = document.querySelector('.notch'), links = [...notch.querySelectorAll('a')];
const sections = links.map(a => document.querySelector(a.hash));
function mark() {
  const line = innerHeight * .4;
  const now = sections.reduce((at, s, i) => s.getBoundingClientRect().top < line ? i : at, -1);
  const on = now >= 0 && document.querySelector('.try').getBoundingClientRect().top > line;
  notch.classList.toggle('on', on);
  notch.inert = !on;
  links.forEach((a, i) => a.setAttribute('aria-current', i === now));
}
addEventListener('scroll', mark, { passive: true }); mark();

const isl = document.querySelector('#isl');
document.querySelector('.tabs').addEventListener('change', ({ target }) => {
  isl.classList.remove('in'); isl.src = target.dataset.src; isl.alt = target.dataset.alt; isl.height = target.dataset.h;
  void isl.offsetWidth; isl.classList.add('in');
});

// The mark-up draws itself once, the first time it is seen.
const editor = document.querySelector('.editor');
if ('IntersectionObserver' in window && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
  editor.classList.add('armed');
  new IntersectionObserver(([e], o) => { if (e.isIntersecting) { editor.classList.add('go'); o.disconnect(); } }, { threshold: .35 }).observe(editor);
}
