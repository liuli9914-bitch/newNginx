(() => {
  const byId = id => document.getElementById(id);
  const labels = JSON.parse(byId('strings').textContent);
  const locale = document.documentElement.lang;
  const storedKey = 'city-atlas:favorites:' + labels.cityKey;
  const panels = Array.from(document.querySelectorAll('.panel'));
  const items = Array.from(document.querySelectorAll('.item'));
  const tabs = Array.from(byId('filters').querySelectorAll('button'));
  const query = byId('query');
  let category = 'all';
  let savedOnly = false;
  let favorites = new Set();

  try {
    const stored = JSON.parse(localStorage.getItem(storedKey) || '[]');
    if (Array.isArray(stored)) {
      const known = new Set(items.map(item => item.querySelector('a').href));
      favorites = new Set(stored.filter(url => known.has(url)));
    }
  } catch { /* Favorites still work for this visit when storage is unavailable. */ }

  function normalize(value) {
    return value.toLocaleLowerCase(locale).normalize('NFKD').replace(/\p{M}/gu, '')
      .replace(/[-‐‑–]/g, ' ').replace(/\s+/g, ' ').trim();
  }
  const records = items.map(item => {
    const link = item.querySelector('a');
    const panel = item.closest('.panel');
    const name = link.querySelector('strong').textContent;
    const keywords = normalize([link.textContent, link.hostname, panel.querySelector('h3').textContent].join(' '));
    return {item, url: link.href, mark: item.querySelector('button'), group: panel.dataset.group, name, keywords};
  });

  function refresh() {
    const words = normalize(query.value).split(' ').filter(Boolean);
    let total = 0;
    for (const {item, mark, url, group, name, keywords} of records) {
      const marked = favorites.has(url);
      const visible = (category === 'all' || group === category) && (!savedOnly || marked)
        && words.every(word => keywords.includes(word));
      item.hidden = !visible;
      mark.setAttribute('aria-pressed', String(marked));
      mark.setAttribute('aria-label', `${marked ? labels.remove : labels.save} · ${name}`);
      mark.title = mark.getAttribute('aria-label');
      if (visible) total++;
    }
    for (const panel of panels) panel.hidden = !panel.querySelector('.item:not([hidden])');
    for (const tab of tabs) tab.setAttribute('aria-pressed', String(tab.value === category));
    byId('saved').setAttribute('aria-pressed', String(savedOnly));
    byId('list-title').textContent = savedOnly ? labels.saved : labels.directory;
    byId('saved-count').textContent = favorites.size;
    byId('count').textContent = total;
    byId('status').textContent = `${byId('list-title').textContent} · ${total}`;
    byId('empty').hidden = total > 0;
    byId('quick').hidden = savedOnly || words.length > 0;
  }
  function reset() {
    query.value = '';
    category = 'all';
    savedOnly = false;
    refresh();
  }
  for (const {item, mark, url} of records) {
    mark.hidden = false;
    mark.addEventListener('click', () => {
      if (favorites.has(url)) favorites.delete(url);
      else favorites.add(url);
      try { localStorage.setItem(storedKey, JSON.stringify(Array.from(favorites))); } catch {}
      refresh();
      if (item.hidden) {
        const next = document.querySelector('.item:not([hidden]) .mark') || byId('reset');
        next.focus();
      }
    });
  }
  for (const tab of tabs) {
    tab.addEventListener('click', () => { category = tab.value; refresh(); });
  }
  byId('saved').addEventListener('click', () => {
    const show = !savedOnly;
    reset();
    savedOnly = show;
    refresh();
    byId('directory').scrollIntoView({block: 'start'});
  });
  byId('browse').addEventListener('click', reset);
  byId('reset').addEventListener('click', () => { reset(); tabs[0].focus(); });
  query.addEventListener('input', refresh);
  byId('search').addEventListener('submit', event => { event.preventDefault(); byId('directory').scrollIntoView(); });
  document.addEventListener('keydown', event => {
    if (event.key === '/' && !event.metaKey && !event.ctrlKey && !event.altKey && event.target !== query) {
      event.preventDefault(); query.focus();
    }
    if (event.key === 'Escape' && event.target === query) {
      event.preventDefault(); query.value = ''; refresh();
    }
  });
  for (const id of ['search', 'saved', 'filters']) byId(id).hidden = false;
  refresh();

  const clocks = [byId('clock'), byId('mobile-clock')];
  const format = new Intl.DateTimeFormat(locale, {timeZone: labels.zone, hour: '2-digit', minute: '2-digit'});
  function showTime() {
    const now = new Date();
    for (const clock of clocks) {
      clock.textContent = format.format(now);
      clock.dateTime = now.toISOString();
    }
    setTimeout(showTime, 60000 - (now.getTime() % 60000));
  }
  showTime();
  byId('head-time').hidden = false;
  byId('mobile-clock').hidden = false;
})();
