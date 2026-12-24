'use strict';
const $ = (id) => document.getElementById(id);
const el = (tag, attrs = {}, ...children) => {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs)) {
    if (value === undefined || value === false || value === null) continue;
    if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
    else if (key === 'class') node.className = value;
    else node.setAttribute(key, value === true ? '' : value);
  }
  node.append(...children.flat().filter((c) => c !== null && c !== undefined && c !== false));
  return node;
};
const icon = (path) => {
  const holder = document.createElement('span');
  holder.innerHTML = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${path}"/></svg>`;
  return holder.firstChild;
};
const ICONS = { back: 'M15 5l-7 7 7 7', send: 'M12 19V5M6 11l6-6 6 6', stop: 'M8 8h8v8H8z' };
const uid = () => Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, '0')).join('');

let state = null, current = null, items = [], draft = '', draftOpen = false, stream = null, lastBeat = 0, online = false, retryAt = 0, loadId = 0;

/* Outbox: prompts wait here until the Mac confirms them. Each has an id, so a retry can't run twice. */
const outbox = {
  all: () => { try { return JSON.parse(localStorage.getItem('outbox') || '[]'); } catch { return []; } },
  save: (list) => localStorage.setItem('outbox', JSON.stringify(list)),
  add(entry) { this.save([...this.all(), entry]); this.flush(); },
  remove(id) { this.save(this.all().filter((e) => e.id !== id)); },
  retry(id) { this.save(this.all().map((e) => (e.id === id ? { ...e, failed: undefined } : e))); render(); this.flush(); },
  busy: false,
  async flush() {
    if (this.busy) return;
    this.busy = true;
    try {
      for (const entry of this.all()) {
        if (entry.failed) continue;
        const path = entry.session ? `/api/sessions/${entry.session}/prompt` : '/api/sessions';
        const result = await call(path, { text: entry.text, id: entry.id, folder: entry.folder });
        if (result.offline) break;
        if (result.error) { this.save(this.all().map((e) => (e.id === entry.id ? { ...e, failed: result.error } : e))); render(); continue; }
        this.remove(entry.id);
        if (entry.session !== result.session) {
          // A new session has its id now. Point later prompts and the open screen at it.
          this.save(this.all().map((e) => (e.session === entry.session && entry.session ? { ...e, session: result.session } : e)));
          if (current === (entry.session || 'new')) open(result.session, true);
        }
      }
    } finally { this.busy = false; render(); }
  },
};

async function call(path, body) {
  const abort = new AbortController(), timer = setTimeout(() => abort.abort(), 20000);
  try {
    const response = await fetch(path, body === undefined ? { signal: abort.signal } : {
      method: 'POST', signal: abort.signal, headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
    });
    if (response.status === 401) { gate(); return { error: 'This phone isn’t paired.' }; }
    const json = await response.json();
    return response.ok ? json : { error: json.error || 'Something went wrong. Try again.' };
  } catch { return { offline: true, error: 'Can’t reach your Mac right now.' }; } finally { clearTimeout(timer); }
}

/* Live connection */
function connect() {
  stream?.close();
  lastBeat = Date.now();
  const source = new EventSource('/api/events' + (current && current !== 'new' ? `?session=${current}` : ''));
  stream = source;
  let fresh = true;
  source.onmessage = (event) => {
    if (source !== stream) return;
    lastBeat = Date.now();
    const message = JSON.parse(event.data);
    if (fresh) { fresh = false; if (current && current !== 'new') load(current); }
    if (!online) { online = true; banner(); outbox.flush(); }
    if (message.type === 'state') { state = message.state; render(); }
    if (message.session !== current) return;
    if (message.type === 'items') { merge(message.items); if (message.items.some((i) => i.kind === 'assistant')) { draft = ''; draftOpen = false; } renderLog(); }
    if (message.type === 'draft') {
      // Text that trails in after its message was saved belongs to nothing on screen.
      if (message.reset) { draft = ''; draftOpen = true; }
      if (draftOpen) { draft += message.text; renderLog(); }
    }
  };
  source.onerror = () => {
    if (source !== stream) return;
    source.close();
    dropped();
  };
}
let attempts = 0;
function dropped() {
  if (online) attempts = 0;
  online = false;
  banner();
  stream?.close(); stream = null;
  retryAt = Date.now() + Math.min(15000, 800 * 2 ** attempts++);
}
setInterval(() => {
  if (document.hidden || !$('gate').hidden) return;
  if (stream && Date.now() - lastBeat > 35000) dropped();
  if (!stream && Date.now() >= retryAt) probe();
}, 1000);
async function probe() {
  retryAt = Infinity;
  const result = await call('/api/state');
  if (result.offline) return dropped();
  if (result.error) return;
  state = result; attempts = 0; connect(); render();
}
const wake = () => { if (!document.hidden && $('gate').hidden) { attempts = 0; stream?.close(); stream = null; probe(); } };
document.addEventListener('visibilitychange', wake);
addEventListener('online', wake);
addEventListener('pageshow', (event) => { if (event.persisted) wake(); });

function banner() {
  const node = $('banner'), waiting = outbox.all().filter((e) => !e.failed).length;
  node.hidden = online || !$('gate').hidden || !state;
  node.textContent = 'Can’t reach your Mac. Retrying.' + (waiting ? ` ${waiting === 1 ? 'Your prompt is' : waiting + ' prompts are'} saved and will send when it’s back.` : '');
}

/* Screens */
function show(id) { for (const name of ['home', 'chat', 'gate']) $(name).hidden = name !== id; }
const GROUPS = [['Needs you', ['needsYou', 'waitingAtMac'], 'needs'], ['Working', ['working'], ''], ['Ready for a prompt', ['idle'], ''], ['Closed on your Mac', ['idle'], '', true]];
const ago = (seconds) => {
  const gap = Date.now() / 1000 - seconds;
  if (gap < 60) return 'now';
  if (gap < 3600) return `${Math.floor(gap / 60)} min`;
  if (gap < 86400) return `${Math.floor(gap / 3600)} h`;
  return `${Math.floor(gap / 86400)} d`;
};
const panes = (ready, off) => el('div', { class: 'window' + (off ? ' off' : ''), 'aria-hidden': 'true' },
  ['awake', 'power', 'restart', 'reachable'].map((key) => el('i', { class: ready[key] ? 'lit' : '' })));
const subtitle = (s) => s.status === 'waitingAtMac' ? `${s.project}, waiting for an answer on your Mac`
  : s.status === 'needsYou' ? `${s.project}, waiting for your answer` : s.startedFromPhone ? `${s.project}, started from your phone` : s.project;

// One line about the Mac while it's connected. The apps say the same.
const condition = ({ readiness: ready, battery, lidClosed }) => {
  if (!ready.power) {
    const charge = battery == null ? '' : `${battery}%`;
    if (lidClosed) return !charge ? 'Lid closed, on battery' : `Lid closed. Battery ${charge}${battery <= 20 ? ', sleeps soon' : ''}`;
    return (charge ? `On battery, ${charge}` : 'Running on battery') + (ready.awake ? '' : '. May go to sleep');
  }
  return !ready.awake ? 'May go to sleep' : lidClosed ? 'Lid closed, still awake' : 'Awake and connected';
};

function render() {
  if (!$('gate').hidden || !state) return;
  banner();
  if (current) return renderChat();
  show('home');
  const groups = GROUPS.map(([name, kinds, css, closed]) => {
    const rows = state.sessions.filter((s) => kinds.includes(s.status) && !!s.closed === !!closed);
    return rows.length ? el('section', { class: 'group ' + css }, el('h2', {}, name), el('div', { class: 'rows' }, rows.map((s) =>
      el('button', { class: 'row', onclick: () => open(s.id) }, el('i', { class: 'mark ' + s.status }),
        el('div', { class: 'words' }, el('strong', {}, s.title), el('span', {}, subtitle(s))), el('time', {}, ago(s.updatedAt)))))) : null;
  });
  $('home').replaceChildren(
    el('header', { class: 'mac' }, panes(state.readiness, !online), el('div', {}, el('h1', {}, state.macName),
      el('p', {}, !online ? 'Reconnecting' : condition(state)))),
    ...groups.filter(Boolean),
    state.sessions.length ? '' : el('p', { class: 'note' }, 'No Claude Code sessions are open. Start one on your Mac and it will appear here.'),
    state.sessions.length ? el('button', { class: 'button lamp new', onclick: newSession }, 'New session') : '');
}

function open(id, replace) {
  current = id; items = []; draft = '';
  history[replace ? 'replaceState' : 'pushState']({ id }, '');
  $('chat').replaceChildren();
  renderChat();
  if (id !== 'new') connect();
}
addEventListener('popstate', (event) => {
  current = event.state?.id || null; items = []; draft = '';
  $('chat').replaceChildren();
  connect(); render();
});
async function load(id) {
  const mine = ++loadId, result = await call(`/api/sessions/${id}/messages`);
  if (mine !== loadId || id !== current || result.offline) return;
  if (result.error) { toast(result.error); return; }
  const live = items;
  // The Mac sends only the latest messages. Older ones we had stay above, and ones that arrived meanwhile stay below.
  const known = new Set(result.items.map((i) => i.id)), meet = live.findIndex((i) => known.has(i.id)), end = result.items.at(-1)?.time || '';
  items = (meet < 0 ? [] : live.slice(0, meet)).concat(result.items);
  merge(meet < 0 ? live.filter((i) => (i.time || '~') >= end) : live.slice(meet));
  renderLog(true);
}
function merge(more) {
  const known = new Set(items.map((i) => i.id));
  items = items.concat(more.filter((i) => !known.has(i.id))).slice(-400);
}

const session = () => state?.sessions.find((s) => s.id === current);
function renderChat() {
  show('chat');
  const s = session(), root = $('chat');
  if (!root.firstChild) {
    const box = el('textarea', { rows: '1', placeholder: 'Ask Claude', 'aria-label': 'Prompt', oninput: () => { grow(box); buttons(); },
      onkeydown: (e) => { if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); send(); } } });
    root.append(
      el('header', { class: 'bar' }, el('button', { class: 'icon', 'aria-label': 'All sessions', onclick: () => history.back() }, icon(ICONS.back)),
        el('div', {}, el('h1', { id: 'title' }), el('p', { id: 'where' }))),
      el('div', { class: 'log', id: 'log' }), el('div', { id: 'asks' }),
      el('div', { class: 'composer' }, el('p', { class: 'hint', id: 'hint' }),
        el('button', { class: 'button main', id: 'move', onclick: () => act('move', { now: session()?.move !== 'busy' }) }), el('button', { class: 'button', id: 'movenow', onclick: () => act('move', { now: true }) }, 'Stop Claude and continue now'),
        el('button', { class: 'button', id: 'below', onclick: () => act('background') }, 'Run in background'), el('div', { class: 'field' }, box,
        el('button', { class: 'round halt', id: 'halt', 'aria-label': 'Stop Claude', onclick: halt }, icon(ICONS.stop)),
        el('button', { class: 'round', id: 'send', 'aria-label': 'Send prompt', onclick: send }, icon(ICONS.send)))));
  }
  $('title').textContent = s?.title || (current === 'new' ? 'New session' : 'Session closed');
  $('where').textContent = s ? s.path : '';
  const hint = !s ? (current === 'new' ? 'Starting on your Mac' : 'This session was closed on your Mac.')
    : s.promptMode !== 'direct' ? (s.note || 'This session can’t be prompted from your phone right now.') + (s.status === 'waitingAtMac' ? ' Claude is waiting for an answer on your Mac. Moving now drops that request.' : '')
    : s.move === 'pending' ? 'This session moves to your phone when Claude finishes this turn. Prompts wait until then. Stop moves it now.'
    : s.closed ? 'This session is closed on your Mac. Your prompt opens it again, in the same conversation.' : '';
  document.querySelector('.field').hidden = !!s && s.promptMode !== 'direct';
  $('move').hidden = !s?.move || s.move === 'pending' || s.status === 'waitingAtMac';
  $('move').textContent = s?.move === 'busy' ? 'Continue here when Claude finishes' : 'Continue on this phone';
  $('movenow').hidden = s?.move !== 'busy';
  $('below').hidden = !s?.canBackground;
  $('hint').textContent = hint; $('hint').hidden = !hint;
  buttons(); renderAsks(); renderLog();
}
function buttons() {
  const s = session(), box = document.querySelector('.field textarea');
  const pushes = !box.value.trim() && s?.queue?.length, busy = s?.status === 'working' || s?.status === 'needsYou';
  $('send').disabled = !s || s.promptMode !== 'direct' || !(box.value.trim() || pushes);
  $('send').setAttribute('aria-label', pushes ? 'Send waiting prompt now' : busy ? 'Queue prompt' : 'Send prompt');
  box.placeholder = busy ? 'Queue a prompt' : 'Ask Claude';
  $('halt').hidden = !(s?.promptMode === 'direct' && (s.status === 'working' || s.status === 'needsYou'));
}
const grow = (box) => { box.style.height = 'auto'; box.style.height = box.scrollHeight + 'px'; };
function send() {
  const box = document.querySelector('.field textarea'), text = box.value.trim();
  if ($('send').disabled) return;
  if (!text) return act(`queue/${session().queue[0].id}/now`);     // sending again pushes the first waiting prompt through
  box.value = ''; grow(box);
  outbox.add({ id: uid(), session: current, text });
  render(); renderLog(true);
}
async function act(what, body = {}) { const r = await call(`/api/sessions/${current}/${what}`, body); if (r.error) toast(r.error); }
async function halt() { const r = await call(`/api/sessions/${current}/stop`, {}); if (r.error) toast(r.error); }

/* Conversation. Nodes are reused, so long conversations stay smooth. */
const nodes = new Map();
function renderLog(jump) {
  const log = $('log');
  if (!log || $('chat').hidden) return;
  const atEnd = jump || log.scrollHeight - log.scrollTop - log.clientHeight < 90;
  const results = new Map(items.filter((i) => i.kind === 'result').map((i) => [i.toolId, i]));
  const wanted = [];
  for (const item of items) {
    if (item.kind === 'result') continue;
    const result = results.get(item.toolId), key = item.id + (result ? '+' : '');
    if (!nodes.has(key)) nodes.set(key, bubble(item, result));
    wanted.push(nodes.get(key));
  }
  const s = session();
  // The saved message can arrive just before the last of the live text. Don't show both.
  const saved = items.findLast((i) => i.kind === 'assistant')?.text || '';
  if (draft.trim() && !saved.startsWith(draft.trim())) wanted.push(el('div', { class: 'claude' }, markdown(draft)));
  for (const entry of outbox.all()) if (entry.session === current || (!entry.session && current === 'new'))
    wanted.push(el('div', { class: 'me unsent' }, entry.text, el('small', {}, entry.failed ? `Not sent. ${entry.failed}` : online ? 'Sending' : 'Will send when your Mac is back'),
      entry.failed ? el('div', { class: 'redo' }, el('button', { onclick: () => outbox.retry(entry.id) }, 'Try again'), el('button', { onclick: () => { outbox.remove(entry.id); render(); } }, 'Remove')) : null));
  for (const q of s?.queue || []) wanted.push(el('div', { class: 'me unsent' }, q.text, el('small', {}, q.held || 'Waiting for Claude to finish'),
    el('div', { class: 'redo' }, el('button', { onclick: () => act(`queue/${q.id}/now`) }, 'Send now'), el('button', { onclick: () => act(`queue/${q.id}/remove`) }, 'Remove'))));
  if (s?.error) wanted.push(el('p', { class: 'error' }, s.error));
  if (s?.status === 'working' && !draft.trim()) wanted.push(el('div', { class: 'thinking' }, el('i', { class: 'mark working' }), 'Claude is working'));
  if (!wanted.length && s) wanted.push(el('p', { class: 'note' }, 'Messages will appear here.'));
  const keep = new Set(wanted);
  for (const child of [...log.children]) if (!keep.has(child)) child.remove();
  wanted.forEach((node, index) => { if (log.children[index] !== node) log.insertBefore(node, log.children[index] || null); });
  if (nodes.size > 1200) nodes.clear();
  if (atEnd) log.scrollTop = log.scrollHeight;
}
function bubble(item, result) {
  if (item.kind === 'user') return el('div', { class: 'me' }, item.text);
  if (item.kind === 'assistant') return el('div', { class: 'claude' }, markdown(item.text));
  if (item.kind === 'note') return el('p', { class: 'note' }, item.text);
  return el('details', { class: 'step' + (result?.failed ? ' failed' : '') },
    el('summary', {}, el('b', {}, item.tool + (result?.failed ? ' failed' : '')), el('span', {}, item.text)),
    el('pre', {}, item.text + (result?.text ? '\n\n' + result.text : '')));
}

/* Approvals */
function renderAsks() {
  const holder = $('asks'), wanted = state.approvals.filter((a) => a.sessionId === current).slice(0, 1);
  const shown = holder.firstChild?.dataset.id;
  if (shown === wanted[0]?.id) return;
  holder.replaceChildren(...wanted.map(ask));
}
function ask(a) {
  const reply = async (allow, answers) => {
    card.querySelectorAll('button').forEach((b) => { b.disabled = true; });
    const result = await call(`/api/approvals/${encodeURIComponent(a.id)}`, { allow, answers });
    if (result.error) { toast(result.error); card.querySelectorAll('button').forEach((b) => { b.disabled = false; }); }
  };
  let card;
  if (a.questions) {
    const groups = a.questions.map((q, n) => {
      const own = el('input', { type: 'text', placeholder: 'Something else', 'aria-label': 'Your own answer' });
      const set = el('fieldset', {}, el('legend', {}, q.question), q.options.map((o) =>
        el('label', {}, el('input', { type: q.multiSelect ? 'checkbox' : 'radio', name: 'q' + n, value: o.label }), el('span', {}, o.label, o.description ? el('small', {}, o.description) : null))),
        el('label', {}, own));
      return { q, set, value: () => own.value.trim() || [...set.querySelectorAll(':checked')].map((i) => i.value).join(', ') };
    });
    card = el('section', { class: 'ask' }, el('h2', {}, 'Claude has a question'), groups.map((g) => g.set),
      el('div', { class: 'actions' }, el('button', { class: 'button', onclick: () => reply(false) }, 'Skip'),
        el('button', { class: 'button lamp', onclick: () => {
          const answers = Object.fromEntries(groups.map((g) => [g.q.question, g.value()]));
          if (Object.values(answers).some((v) => !v)) return toast('Answer every question first.');
          reply(true, answers);
        } }, 'Send answer')));
  } else {
    const plan = a.tool === 'ExitPlanMode';
    card = el('section', { class: 'ask' }, el('h2', {}, plan ? 'Claude has a plan ready' : a.tool === 'Bash' ? 'Run this command on your Mac?' : `Allow ${a.tool}?`), el('pre', {}, a.detail),
      el('div', { class: 'actions' }, el('button', { class: 'button', onclick: () => reply(false) }, 'Deny'),
        el('button', { class: 'button lamp', onclick: () => reply(true) }, 'Allow once')));
  }
  card.dataset.id = a.id;
  return card;
}

function newSession() {
  const folders = [...new Set(state.sessions.map((s) => s.path))], sheet = $('sheet');
  const pick = el('select', {}, folders.map((f) => el('option', { value: f }, f))), text = el('textarea', { required: true, placeholder: 'What should Claude do?' });
  sheet.replaceChildren(el('form', { method: 'dialog', onsubmit: (e) => {
    if (e.submitter?.value !== 'go') return;
    const entry = { id: uid(), session: null, folder: pick.value, text: text.value.trim() };
    if (!entry.text) { e.preventDefault(); return; }
    open('new'); outbox.add(entry); renderLog(true);
  } }, el('h2', {}, 'New session'), el('label', {}, 'Project', pick), el('label', {}, 'Prompt', text),
  el('div', { class: 'actions' }, el('button', { class: 'button', value: 'no', formnovalidate: true }, 'Cancel'), el('button', { class: 'button main', value: 'go' }, 'Start session'))));
  sheet.showModal(); text.focus();
}

let toastTimer;
function toast(text) { $('toast').textContent = text; $('toast').classList.add('show'); clearTimeout(toastTimer); toastTimer = setTimeout(() => $('toast').classList.remove('show'), 4500); }

/* Markdown to DOM nodes. Text is never treated as HTML, so a conversation can't inject markup. */
function inline(text) {
  const out = [], pattern = /(`+)([\s\S]+?)\1|\*\*([\s\S]+?)\*\*|\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)|(https?:\/\/[^\s<>)\]]+)/g;
  let last = 0, m;
  while ((m = pattern.exec(text))) {
    if (m.index > last) out.push(text.slice(last, m.index));
    if (m[1]) out.push(el('code', {}, m[2]));
    else if (m[3]) out.push(el('strong', {}, inline(m[3])));
    else { const url = m[5] || m[6]; out.push(el('a', { href: url, target: '_blank', rel: 'noopener noreferrer' }, m[4] || url)); }
    last = pattern.lastIndex;
  }
  if (last < text.length) out.push(text.slice(last));
  return out;
}
function markdown(source) {
  const lines = source.split('\n'), out = [];
  const cells = (line) => line.trim().replace(/^\||\|$/g, '').split('|').map((c) => c.trim());
  for (let i = 0; i < lines.length;) {
    const line = lines[i], fence = line.match(/^\s*(```+|~~~+)/);
    if (fence) {
      const body = []; i++;
      while (i < lines.length && !lines[i].trim().startsWith(fence[1])) body.push(lines[i++]);
      i++; out.push(el('pre', {}, el('code', {}, body.join('\n')))); continue;
    }
    if (!line.trim()) { i++; continue; }
    const heading = line.match(/^#{1,6}\s+(.*)/);
    if (heading) { out.push(el('h3', {}, inline(heading[1]))); i++; continue; }
    if (line.includes('|') && /^\s*\|?[\s:-]*-[\s|:-]*$/.test(lines[i + 1] || '')) {
      const head = cells(line), rows = []; i += 2;
      while (i < lines.length && lines[i].includes('|')) rows.push(cells(lines[i++]));
      out.push(el('div', { class: 'scroll' }, el('table', {}, el('tr', {}, head.map((c) => el('th', {}, inline(c)))), rows.map((r) => el('tr', {}, r.map((c) => el('td', {}, inline(c)))))))); continue;
    }
    const bullet = /^\s*([-*+]|\d+[.)])\s+/;
    if (bullet.test(line)) {
      const ordered = /^\s*\d/.test(line), list = el(ordered ? 'ol' : 'ul', ordered ? { start: parseInt(line, 10) } : {});
      while (i < lines.length && lines[i].trim() && (bullet.test(lines[i]) || /^\s+/.test(lines[i]))) {
        if (bullet.test(lines[i])) list.append(el('li', {}, inline(lines[i].replace(bullet, ''))));
        else list.lastChild.append(' ', ...inline(lines[i].trim()));
        i++;
      }
      out.push(list); continue;
    }
    const body = [];
    while (i < lines.length && lines[i].trim() && !/^\s*(```|~~~|#{1,6}\s)/.test(lines[i]) && !(body.length && bullet.test(lines[i]))) body.push(lines[i++]);
    out.push(el('p', {}, inline(body.join('\n'))));
  }
  return out;
}

/* Pairing */
function gate() {
  stream?.close(); stream = null; online = false; show('gate'); $('banner').hidden = true;
  const code = new URLSearchParams(location.hash.slice(1)).get('pair');
  if (!code) {
    $('gate').replaceChildren(panes({}, true), el('h1', {}, 'Pair this phone'), el('p', {}, 'On your Mac, open Promptaway from the menu bar and choose Pair a phone. Then scan the code with your camera.'));
    return;
  }
  const guess = /iPhone/.test(navigator.userAgent) ? 'iPhone' : /iPad/.test(navigator.userAgent) ? 'iPad' : /Android/.test(navigator.userAgent) ? 'Android phone' : 'Browser';
  const name = el('input', { value: guess, maxlength: '40', 'aria-label': 'Phone name' });
  const go = el('button', { class: 'button main', onclick: async () => {
    go.disabled = true;
    const result = await call('/api/pair', { code, name: name.value.trim() || guess });
    if (result.error) { go.disabled = false; if (!result.offline) history.replaceState(null, '', '/'); toast(result.error); return; }
    history.replaceState(null, '', '/'); $('gate').hidden = true; probe();
  } }, 'Pair phone');
  // On a phone with the app, it can take over, and it's the better place to be.
  const app = /Android|iPhone|iPad/.test(navigator.userAgent) && el('a', { class: 'button main', href: `promptaway://pair?link=${encodeURIComponent(location.href)}` }, 'Open in the app');
  if (app) go.className = 'button';
  $('gate').replaceChildren(panes({ awake: true, power: true, restart: true, reachable: true }), el('h1', {}, 'Pair this phone'),
    el('p', {}, 'This phone will be able to read your Claude Code sessions and run prompts on your Mac. You can remove it on the Mac at any time.'), ...[app, name, go].filter(Boolean));
}

(async () => {
  history.replaceState(null, '', location.pathname + location.hash);
  if (location.hash.includes('pair=')) {
    const known = await fetch('/api/state').then((r) => r.ok).catch(() => false);
    if (!known) return gate();
    history.replaceState(null, '', '/');
  }
  state = null;
  const first = await call('/api/state');
  if (first.offline) { state = { macName: 'Your Mac', readiness: {}, sessions: [], approvals: [] }; dropped(); render(); return; }
  if (first.error) return;
  state = first; connect(); render(); outbox.flush();
})();
