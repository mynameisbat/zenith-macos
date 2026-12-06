// The island's System page: what the machine is doing. Running apps, CPU, memory, storage and network speed, shared with the
// Command Hub (hub.js). It only samples while it is open.
import { $, bus, esc, icon, runAction, showMenu } from './core.js';
import { processes, displays, inputName } from './models.js';
import { island } from './island.js';
import { appsHTML, metersHTML, jitterSpeed, handleQuitClicks } from './hub.js';

function mountSystem(el) {
  el.innerHTML = `<div class="sys">
    <div class="hub-search">${icon('search')}<input type="text" placeholder="Search running apps" aria-label="Search running apps" autocomplete="off" spellcheck="false"></div>
    <div class="hub-meters hub-module"></div>
    <div class="sys-dyn"></div>
  </div>`;
  const input = $('input', el);
  let query = '';
  const render = () => {
    const q = query.trim().toLowerCase();
    const { apps, portRows, html } = appsHTML(q);
    $('.sys-dyn', el).innerHTML = html + (!apps.length && !portRows.length ? `<div class="hub-none">Nothing matches “${esc(query)}”.</div>` : '');
    $('.hub-meters', el).hidden = !!q;
    $('.hub-meters', el).innerHTML = q ? '' : metersHTML();
  };
  input.addEventListener('input', () => { query = input.value; render(); });
  el.addEventListener('click', handleQuitClicks);
  const off = ['processes', 'ports', 'system'].map((t) => bus.on(t, render));
  const ticker = setInterval(() => { processes.jitter(); jitterSpeed(); render(); }, 2500);
  render();
  return () => { clearInterval(ticker); off.forEach((f) => f()); el.removeEventListener('click', handleQuitClicks); };
}

/** IslandDisplaysPage: one card per display with its brightness (and, for a monitor that takes it over DDC, volume),
 *  the "Software dimming" tag for a display dimmed in software, the input capsule of a DDC monitor (a menu of its inputs;
 *  switching asks first), and Display Settings… at the bottom. */
function mountDisplays(el) {
  const pct = (v) => `${Math.round(v * 100)}%`;
  const slider = (d, kind, value, low, high) => `<div class="dsp-row">
      <span class="dsp-end">${icon(low)}</span>
      <input type="range" min="0" max="100" value="${Math.round(value * 100)}" data-dsp="${kind}" data-id="${d.id}" aria-label="${kind === 'volume' ? 'Volume' : 'Brightness'} of ${esc(d.name)}">
      <span class="dsp-end">${icon(high)}</span>
      <span class="dsp-val">${pct(value)}</span>
    </div>`;
  const render = () => {
    el.innerHTML = `<div class="dsp-page">${displays.list.map((d) => `<div class="dsp-card hub-module">
        <div class="dsp-head">${icon(d.builtIn ? 'laptop' : 'display')}<b>${esc(d.name)}</b>${d.backend === 'gamma' ? '<span class="dsp-tag" title="The picture is dimmed in software. The screen’s own backlight stays as it is.">Software dimming</span>' : ''}${d.backend === 'ddc' && d.input != null ? `<button type="button" class="dsp-tag dsp-input" data-dsp-input="${d.id}" title="Input: switch the cable this display shows" aria-label="Input of ${esc(d.name)}" aria-haspopup="menu">${icon('plug')}<span>${esc(inputName(d.input))}</span>${icon('chevron')}</button>` : ''}</div>
        ${slider(d, 'brightness', d.brightness, 'sunsmall', 'sun')}
        ${d.volume != null ? slider(d, 'volume', d.volume, 'speakersmall', 'speaker') : ''}
      </div>`).join('')}
      <button type="button" class="dsp-settings" data-act="dsp-settings">${icon('display')}<span>Display Settings…</span></button>
    </div>`;
  };
  const onInput = (e) => {
    const input = e.target.closest('[data-dsp]');
    if (!input) return;
    const id = Number(input.dataset.id);
    const v = Number(input.value) / 100;
    input.parentElement.querySelector('.dsp-val').textContent = pct(v);
    if (input.dataset.dsp === 'volume') displays.setVolume(id, v); else displays.setBrightness(id, v);
  };
  const onClick = (e) => {
    const inputButton = e.target.closest('[data-dsp-input]');
    if (inputButton) {
      const d = displays.get(Number(inputButton.dataset.dspInput));
      const list = d.inputs.includes(d.input) ? d.inputs : [d.input, ...d.inputs];
      showMenu(inputButton, list.map((code) => ({ label: inputName(code), checked: code === d.input, action: () => displays.chooseInput(d.id, code) })), { align: 'right' });
      return;
    }
    if (!e.target.closest('[data-act="dsp-settings"]')) return;
    island.close?.({ suppress: true });
    setTimeout(() => runAction('settings', 'displays'), 140);
  };
  el.addEventListener('input', onInput);
  el.addEventListener('click', onClick);
  // Redraw only for changes made elsewhere (Settings): redrawing under a drag would drop the slider.
  const off = bus.on('displays', () => { if (!el.contains(document.activeElement) || document.activeElement.type !== 'range') render(); });
  render();
  return () => { off(); el.removeEventListener('input', onInput); el.removeEventListener('click', onClick); };
}

export function initPages() {
  island.registerPage('system', { mount: mountSystem });
  island.registerPage('displays', { mount: mountDisplays });
}
