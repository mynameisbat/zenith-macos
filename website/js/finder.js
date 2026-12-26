// Finder browses the same sample files and apps as the desktop and Dock.
import { icon, isTouch, openWindow } from './core.js';

const locations = {
  Desktop: ['folder', 'viewer', 'sketchbook'],
  Zenith: ['readme', 'scratchpad', 'vault'],
  Applications: ['settings', 'sketchbook', 'vault'],
  Documents: ['readme', 'scratchpad', 'viewer'],
};

const files = {
  folder: ['Zenith', 'Folder', 'folder'],
  viewer: ['Sample.png', 'PNG image', 'preview'],
  sketchbook: ['Sketchbook.app', 'Application', 'sketchbook'],
  readme: ['Read Me', 'Document', 'document'],
  scratchpad: ['Scratchpad', 'Note', 'notes'],
  vault: ['Vault', 'Application', 'vault'],
  settings: ['Zenith', 'Application', 'zenith'],
};

export function desktopArt(name) {
  return name === 'zenith' ? 'assets/app-icon.png' : 'assets/desktop/' + name + '.svg?v=28';
}

export function buildFinder(body, win, isRemoved) {
  const title = win.querySelector('.win-title');
  const tools = win.querySelector('.win-tools');
  const historyControls = document.createElement('div');
  historyControls.className = 'finder-navigation';
  historyControls.innerHTML = `
    <button type="button" aria-label="Back">${icon('back')}</button>
    <button type="button" aria-label="Forward">${icon('chevron')}</button>`;
  title.before(historyControls);
  const [back, forward] = historyControls.querySelectorAll('button');
  const history = ['Desktop'];
  let cursor = 0;
  tools.innerHTML = `
    <div class="finder-layout" role="group" aria-label="Folder view">
      <button type="button" aria-label="Icon view" aria-pressed="true">${icon('grid')}</button>
      <button type="button" aria-label="List view" aria-pressed="false">
        <svg viewBox="0 0 16 16" width="16" height="16" aria-hidden="true">
          <path stroke="currentColor" stroke-width="1.3" d="M2 4h2m2 0h8M2 8h2m2 0h8M2 12h2m2 0h8"/>
        </svg>
      </button>
    </div>
    <label class="finder-search">${icon('search')}<input type="search" aria-label="Search this folder" placeholder="Search"></label>`;
  const search = tools.querySelector('input');
  const [iconView, listView] = tools.querySelectorAll('button');
  body.innerHTML = '<nav class="finder-side" aria-label="Finder locations"><h3>Favorites</h3></nav><div class="finder-main"><div class="finder-files"></div><footer class="finder-status"></footer></div>';
  const sidebar = body.querySelector('nav');
  const grid = body.querySelector('.finder-files');
  const status = body.querySelector('footer');
  let location = 'Desktop';
  for (const [name, symbol] of [['Desktop', 'screen'], ['Documents', 'doc'], ['Applications', 'grid'], ['Zenith', 'folder']]) {
    const button = document.createElement('button');
    button.type = 'button';
    button.dataset.location = name;
    button.innerHTML = icon(symbol) + '<span>' + name + '</span>';
    button.onclick = () => navigate(name);
    sidebar.append(button);
  }

  function render() {
    const keys = locations[location].filter(key => !(key === 'sketchbook' && isRemoved()) && files[key][0].toLowerCase().includes(search.value.trim().toLowerCase()));
    grid.replaceChildren();
    for (const key of keys) {
      const [name, kind, art] = files[key];
      const button = document.createElement('button');
      button.type = 'button';
      button.className = 'finder-file';
      button.innerHTML = '<img alt="" draggable="false" src="' + desktopArt(art) + '"><span>' + name + '</span><small>' + kind + '</small>';
      const open = () => key === 'folder' ? navigate('Zenith') : openWindow(key);
      button.onclick = event => {
        grid.querySelector('.selected')?.classList.remove('selected');
        button.classList.add('selected');
        if (isTouch() || event.detail === 0) open();
      };
      button.ondblclick = open;
      grid.append(button);
    }
    if (!keys.length) grid.textContent = 'No matching files';
    status.textContent = location + '　›　' + keys.length + (keys.length === 1 ? ' item' : ' items');
  }

  function navigate(name) {
    if (Object.hasOwn(locations, name) && history[cursor] !== name) {
      history.splice(cursor + 1, history.length, name);
      cursor++;
    }
    location = history[cursor];
    back.disabled = cursor === 0;
    forward.disabled = cursor === history.length - 1;
    title.textContent = location;
    search.value = '';
    sidebar.querySelectorAll('button').forEach(button => button.setAttribute('aria-current', button.dataset.location === location ? 'location' : 'false'));
    render();
  }
  search.oninput = render;
  back.onclick = () => { cursor--; navigate(); };
  forward.onclick = () => { cursor++; navigate(); };
  function setListView(list) {
    grid.classList.toggle('list', list);
    listView.setAttribute('aria-pressed', String(list));
    iconView.setAttribute('aria-pressed', String(!list));
  }
  iconView.onclick = () => setListView(false);
  listView.onclick = () => setListView(true);
  navigate(location);
  return navigate;
}
