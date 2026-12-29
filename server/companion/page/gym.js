'use strict';

// The gym's page: people, machines, and what else this home runs. Everything on it comes from GET /v1/gym;
// every change goes back to the server and is shown from its next answer. What only the owner of a home sees is in owner.js.

const $ = id => document.getElementById(id);
const HEX = /^#[0-9a-f]{6}$/i;
const MARKS = {
  next: 'M-4-8 4 0-4 8', back: 'M4-10-6 0 4 10', add: 'M-11 0H11M0-11V11', cross: 'M-7-7 7 7M7-7-7 7', tick: 'M-7 1-2 6 8-6',
  less: 'M-9 0H9', more: 'M-9 0H9M0-9V9',
  phones: 'M-5-13H5a4 4 0 0 1 4 4V9a4 4 0 0 1-4 4H-5a4 4 0 0 1-4-4V-9a4 4 0 0 1 4-4zM-2 8.5H2',
  friends: 'M-1-6a5 5 0 1 1-10 0 5 5 0 0 1 10 0zM-15 12C-14 2 2 2 3 12M5-10.6a5 5 0 0 1 0 9.2M8 4C12 5 14.5 8 15 12',
  software: 'M-9-11H9a4 4 0 0 1 4 4V-5a4 4 0 0 1-4 4H-9a4 4 0 0 1-4-4V-7a4 4 0 0 1 4-4zM-9 1H9a4 4 0 0 1 4 4V7a4 4 0 0 1-4 4H-9a4 4 0 0 1-4-4V5a4 4 0 0 1 4-4zM-7-6h.1M-7 6h.1',
  backup: 'M0-12V4M-5-1 0 4 5-1M-12 5V8a4 4 0 0 0 4 4H8a4 4 0 0 0 4-4V5',
  people: 'M5.5-6.5A5.5 5.5 0 1 1-5.5-6.5 5.5 5.5 0 0 1 5.5-6.5zM-11 12.5C-10 2 10 2 11 12.5',
  watch: 'M-4-8H4A4 4 0 0 1 8-4V4A4 4 0 0 1 4 8H-4A4 4 0 0 1-8 4V-4A4 4 0 0 1-4-8zM-5-8-4-13.5H4L5-8M-5 8-4 13.5H4L5 8M0-3V.5H2.5',
  race: 'M-8 13V-12H10L5.5-5.5 10 1H-8',
  plan: 'M-8-9.5H8A4 4 0 0 1 12-5.5V8.5A4 4 0 0 1 8 12.5H-8A4 4 0 0 1-12 8.5V-5.5A4 4 0 0 1-8-9.5zM-12-3H12M-5.5-13V-7.5M5.5-13V-7.5',
  coach: 'M-8-11H8A4 4 0 0 1 12-7V3A4 4 0 0 1 8 7H-1L-7 12.5V7H-8A4 4 0 0 1-12 3V-7A4 4 0 0 1-8-11zM-5-2h.1M0-2h.1M5-2h.1',
  other: 'M0-11a11 11 0 1 0 0 22 11 11 0 0 0 0-22zM0 0h.1'
};
// A drawing for each category, for kinds that bring none: 1 a lighter part, 0 a darker one, 2 a white line.
const SIMPLE = {
  strength: [[1, 'M72 90H128A4 4 0 0 1 132 94V100A4 4 0 0 1 128 104H72A4 4 0 0 1 68 100V94A4 4 0 0 1 72 90Z'],
    [0, 'M41 66H48A5 5 0 0 1 53 71V123A5 5 0 0 1 48 128H41A5 5 0 0 1 36 123V71A5 5 0 0 1 41 66ZM152 66H159A5 5 0 0 1 164 71V123A5 5 0 0 1 159 128H152A5 5 0 0 1 147 123V71A5 5 0 0 1 152 66Z'],
    [1, 'M57 56H67A5 5 0 0 1 72 61V133A5 5 0 0 1 67 138H57A5 5 0 0 1 52 133V61A5 5 0 0 1 57 56ZM133 56H143A5 5 0 0 1 148 61V133A5 5 0 0 1 143 138H133A5 5 0 0 1 128 133V61A5 5 0 0 1 133 56Z']],
  cycling: [[0, 'M37 100A27 27 0 1 1 91 100A27 27 0 1 1 37 100Z'], [1, 'M50 100A14 14 0 1 1 78 100A14 14 0 1 1 50 100Z'],
    [1, 'M131.3 63.2L61.3 137.2A4.6 4.6 0 0 1 54.7 130.8L124.7 56.8A4.6 4.6 0 0 1 131.3 63.2Z'], [1, 'M81.7 43.3L146.7 131.3A4.6 4.6 0 0 1 139.3 136.7L74.3 48.7A4.6 4.6 0 0 1 81.7 43.3Z'],
    [0, 'M111.4 50.6L149.4 46.6A5.4 5.4 0 0 1 150.6 57.4L112.6 61.4A5.4 5.4 0 0 1 111.4 50.6Z'],
    [0, 'M51.5 11.7L90.1 8.4A3.6 3.6 0 0 1 94 11.6L95.8 32.4A3.6 3.6 0 0 1 92.5 36.3L53.9 39.6A3.6 3.6 0 0 1 50 36.4L48.2 15.6A3.6 3.6 0 0 1 51.5 11.7Z'], [2, 'M82 47H108']],
  running: [[1, 'M33.6 124L151.6 116A6 6 0 0 1 152.4 128L34.4 136A6 6 0 0 1 33.6 124Z'], [1, 'M155.3 122.9L141.3 48.9A4.8 4.8 0 0 1 150.7 47.1L164.7 121.1A4.8 4.8 0 0 1 155.3 122.9Z'],
    [2, 'M112 72L146 66.5'], [0, 'M151 108H171A9 9 0 0 1 180 117V129A9 9 0 0 1 171 138H151A9 9 0 0 1 142 129V117A9 9 0 0 1 151 108Z'],
    [0, 'M115 16.5L153.5 11.7A3.6 3.6 0 0 1 157.6 14.9L160.1 35.5A3.6 3.6 0 0 1 157 39.5L118.5 44.3A3.6 3.6 0 0 1 114.4 41.1L111.9 20.5A3.6 3.6 0 0 1 115 16.5Z']],
  walking: [[1, 'M33 121H150A8.5 8.5 0 0 1 150 138H33A8.5 8.5 0 0 1 33 121Z'], [0, 'M137 106H165A8 8 0 0 1 173 114V130A8 8 0 0 1 165 138H137A8 8 0 0 1 129 130V114A8 8 0 0 1 137 106Z'], [2, 'M142 122H160']],
  rowing: [[1, 'M55.8 109.2L177.8 103.2A4.8 4.8 0 0 1 178.2 112.8L56.2 118.8A4.8 4.8 0 0 1 55.8 109.2Z'], [1, 'M177.3 111.1L184 134A3.4 3.4 0 0 1 177.4 136L170.7 112.9A3.4 3.4 0 0 1 177.3 111.1Z'],
    [0, 'M23 111A27 27 0 1 1 77 111A27 27 0 1 1 23 111Z'], [1, 'M36 111A14 14 0 1 1 64 111A14 14 0 1 1 36 111Z'], [0, 'M127.8 93.4L157.8 91.9A4.6 4.6 0 0 1 158.2 101.1L128.2 102.6A4.6 4.6 0 0 1 127.8 93.4Z'],
    [2, 'M76 90L116 84M117 74V94'], [1, 'M54.8 84L62.8 43A3.4 3.4 0 0 1 69.2 45L61.2 86Z'],
    [0, 'M49 14.5L87.5 9.7A3.6 3.6 0 0 1 91.6 12.9L94.1 33.5A3.6 3.6 0 0 1 91 37.5L52.5 42.3A3.6 3.6 0 0 1 48.4 39.1L45.9 18.5A3.6 3.6 0 0 1 49 14.5Z']],
  other: [[1, 'M82 62C70 40 80 24 100 24C120 24 130 40 118 62L108 66C116 48 112 36 100 36C88 36 84 48 92 66Z'],
    [0, 'M68 136C52 118 58 74 100 62C142 74 148 118 132 136C130 138 128 138 126 138H74C72 138 70 138 68 136Z'], [2, 'M84 100H116']]
};
const FLOOR = /^M[\d.]+ 138[HL][\d.]+( 138)?$/; // some drawings bring a floor; the page has its own, through the whole picture
const LARGEST = 184320;                       // a picture the server still takes
const page = $('page'), sheet = $('sheet');
const codes = new Map();                      // machine id -> its open code; the server shows a code only once
let gym = null, heard = null, trouble = null; // the last good answer, when it came, and what is wrong since
let ahead = 0;                                // how far the server's clock is ahead of this one, for the time a code has left
let turn = 0, shown = 0, revoked = 0, view = null, opener = '';
let home = null, homeShown = 0;               // the answer of /v1/home, for whoever may change this home
let session = '', used = 0, touched = 0;      // of the one-time link on the server's own computer: its key, when it was last sent, when somebody was here
const IDLE = 30 * 60000;                      // the server ends such a session after this
const LOCAL = /^(127\.0\.0\.1|localhost|\[::1\])$/.test(location.hostname);
const pictures = new Map();                   // address of a picture -> the blob: address this page shows it by, for a session
let link = keyOfLink();

// ---- small helpers

/** el('button.pill.main', {onclick: save}, 'Save') */
function el(name, props = {}, ...inside) {
  const [tag, ...classes] = name.split('.');
  const node = document.createElement(tag);
  if (classes.length) node.className = classes.join(' ');
  if (tag === 'button') node.type = 'button';
  for (const [key, value] of Object.entries(props)) {
    if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
    else if (value !== undefined && value !== false) node.setAttribute(key, value === true ? '' : value);
  }
  node.append(...inside.flat(2).filter(part => part));
  return node;
}

function svg(tag, props, ...inside) {
  const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
  for (const [key, value] of Object.entries(props)) node.setAttribute(key, value);
  node.append(...inside);
  return node;
}

const mark = name => svg('svg', {class: 'mark', viewBox: '-16 -16 32 32', 'aria-hidden': 'true'}, svg('path', {d: MARKS[name] || MARKS.other}));
const unseen = text => el('span.unseen', {}, text);
const find = id => gym.machines.find(machine => machine.id === id);
const kindOf = key => gym.kinds.find(kind => kind.key === key) || {key, name: 'Machine', category: 'other'};
const say = (day, how) => day.toLocaleDateString('en-US', how);
const dayOf = text => new Date(+text.slice(0, 4), text.slice(5, 7) - 1, +text.slice(8, 10));
const iso = day => [day.getFullYear(), String(day.getMonth() + 1).padStart(2, '0'), String(day.getDate()).padStart(2, '0')].join('-');
const parts = color => [1, 3, 5].map(at => parseInt(color.slice(at, at + 2), 16));

/** Black on light colors, white on dark ones: the same line on every device. */
function ink(color) {
  const [r, g, b] = parts(color);
  return .299 * r + .587 * g + .114 * b > 165 ? '#000' : '#fff';
}

/** Gives an element its person's color. */
function colored(node, color) {
  const own = HEX.test(color) ? color : '#50A5FF';
  node.style.setProperty('--me', own);
  node.style.setProperty('--ink', ink(own));
  return node;
}

/** Puts new content in and the focus back on the same control. */
function redraw(box, ...nodes) {
  const key = box.contains(document.activeElement) && document.activeElement.closest('[data-key]')?.dataset.key;
  box.replaceChildren(...nodes);
  if (key) box.querySelector(`[data-key="${CSS.escape(key)}"]`)?.focus();
}

/** Changes words only when they are others, so that nothing is read out twice. */
const tell = (node, words) => { if (node.textContent !== words) node.textContent = words; };

function notice(words) {
  clearTimeout(notice.timer);
  tell($('notice'), words);
  notice.timer = setTimeout(() => tell($('notice'), ''), 4200);
}

// ---- the server

class Problem extends Error {
  constructor(words, status) {
    super(words);
    this.status = status;
  }
}

const signed = () => session ? {Authorization: 'Bearer ' + session} : {};

/** One question to this home's server. Its refusals carry words for people. */
async function ask(path, method, body, mine = ++turn) {
  const from = view;
  let reply, answer;
  try {
    used = Date.now();
    reply = await fetch(path, {
      method, cache: 'no-store', redirect: 'error', signal: AbortSignal.timeout(15000),
      headers: {...(body && {'Content-Type': 'application/json'}), ...signed()}, ...(body && {body: JSON.stringify(body)})
    });
    answer = await reply.json().catch(() => null);
    if (reply.ok && !answer) throw new Error();
    ahead = (Date.parse(reply.headers.get('Date')) || Date.now()) - Date.now();
  } catch {
    throw new Problem(session ? 'The server does not answer. If it was stopped, run the dashboard command again for a new link.' :
      'Can’t reach your home server. Try again in a moment.', 0);
  }
  if (!reply.ok) {
    const problem = new Problem(typeof answer?.error === 'string' ? answer.error : 'That did not work. Try again in a moment.', reply.status);
    if (reply.status === 401 || reply.status === 403) refused(problem, {mine, from, method, path, right: answer?.right});
    throw problem;
  }
  return answer;
}

/** The next refresh might fail. Drop just the permission the companion refused, or the whole view if access ended. */
function refused(problem, {mine, from, method, path, right}) {
  if (mine < shown) return;
  shown = mine;
  if (problem.status === 403 && method === 'PUT' && right === 'look' && gym) {
    const person = gym.people.find(one => path.startsWith(`/v1/profiles/${encodeURIComponent(one.key)}/`));
    if (person) person.canEditLook = false;
    if (view === from) closeSheet();
  } else if (problem.status === 403 && right === 'owner') {
    takeHome(null, mine);
  } else {
    revoked = mine;
    codes.clear();
    closeSheet();
    if (problem.status === 403 && method === 'POST' && right === 'write' && gym) {
      gym.canChange = false;
    } else {
      forget(problem);
    }
  }
  render();
}

/** Takes everything of this home off the page. */
function forget(problem) {
  closeSheet();
  gym = home = heard = render.last = null;
  session = '';
  codes.clear();
  letGo();
  trouble = problem;
  tell($('notice'), '');
  $('home').textContent = document.title = 'Pelotonal';
}

function closeSheet() {
  view?.stop?.();
  view = null;
  if (sheet.open) sheet.close();
  sheet.replaceChildren();
}

/** Shows an answer, unless a later one is on the page already. */
function take(answer, mine) {
  if (mine < shown || !Array.isArray(answer.people) || !Array.isArray(answer.machines)) return;
  shown = mine;
  if (gym?.canChange && !answer.canChange) {
    revoked = mine;
    codes.clear();
    closeSheet();
  }
  gym = {...answer, kinds: answer.kinds || [], palette: answer.palette || [], gym: answer.gym || []};
  delete gym.code;
  letGo(gym.people.map(photoOf));
  for (const id of codes.keys()) if (!codeCounts(id)) codes.delete(id);
  heard = new Date();
  trouble = null;
  render();
}

async function refresh() {
  const mine = ++turn;
  try {
    take(await ask('/v1/gym', 'GET', undefined, mine), mine);
  } catch (problem) {
    if (mine <= shown || (!gym && (trouble?.status === 401 || trouble?.status === 403))) return;
    trouble = problem;
    render();
  }
}

/** The same for what the owner sees. Nobody else asks for it. */
async function refreshHome() {
  const mine = ++turn;
  let state;
  try {
    state = session || (await ask('/v1/me', 'GET')).owner ? await ask('/v1/home', 'GET', undefined, mine) : null;
  } catch {
    return;                                                                            // the gym's own question says what is wrong
  }
  takeHome(state, mine);
}

const refreshAll = () => Promise.all([refresh(), refreshHome()]);

function takeHome(state, mine) {
  if (mine < homeShown) return;
  homeShown = mine;
  home = state && {racers: null, raceMonths: state.race?.months || [], ...state};       // a server not yet started again after an update lacks these
  if (!home && view?.owner) {
    closeSheet();
    notice('You may not change this home any more');
  }
  render();
}

/** The key of a one-time link. It leaves the address bar before anything else happens and is written down nowhere. */
function keyOfLink() {
  const key = LOCAL ? location.hash.slice(1) : '';
  if (key) history.replaceState(null, '', location.pathname + location.search);
  return key;
}

/** Opens the session of the link, if the page came with one. */
async function enter() {
  session = link;
  link = '';
  if (!session) return refreshAll();
  touched = Date.now();
  try {
    ({session} = await ask('/v1/session', 'POST', {action: 'open'}));
  } catch (problem) {
    forget(problem);
    return render();
  }
  refreshAll();
}

/** Ends the session, here and on the server. */
function leave(words) {
  if (!session) return;
  fetch('/v1/session', {method: 'POST', keepalive: true, headers: {'Content-Type': 'application/json', ...signed()}, body: '{"action":"lock"}'}).catch(() => {});
  shown = homeShown = revoked = ++turn;                                                // whatever is still on its way comes too late
  forget(Object.assign(new Problem(words, 401), {ended: true}));
  render();
}

/** Sends a change of the gym and shows the state that comes back. */
async function change(body) {
  const mine = ++turn, from = view;
  let answer;
  try {
    answer = await ask('/v1/gym', 'POST', body, mine);
  } catch (problem) {
    if (problem.status === 401 || problem.status === 403) await refresh();
    throw problem;
  }
  if (mine < revoked) return null;
  if (mine < shown) await refresh();
  if (mine < revoked || !gym) return null;
  const stillHere = view === from && sheet.open;
  take(answer, mine);
  const open = answer.pairing;
  if (gym.canChange && answer.code && open && open.machine === gym.pairing?.machine &&
      (open.id || gym.pairing.id ? open.id === gym.pairing.id : open.expiresAt === gym.pairing.expiresAt)) {
    codes.set(open.machine, {code: answer.code, id: open.id, until: Date.parse(open.expiresAt)});
  }
  return stillHere ? answer : null;
}

/** Whether the code this page has shown for a machine is still the one that opens the door. */
function codeCounts(id) {
  const known = codes.get(id), open = gym?.pairing;
  if (!known || open?.machine !== id || known.until <= Date.now() + ahead) return false;
  return open.id || known.id ? open.id === known.id : Date.parse(open.expiresAt) === known.until;
}

// ---- pictures of machines and people

/** The lines and shapes of a kind, on a box of 200 x 150 whose floor is at 138. */
function drawing(kind) {
  const art = Array.isArray(kind.art) && kind.art.length ? kind.art :
    (SIMPLE[kind.category] || SIMPLE.other).map(([tone, d]) => tone === 2 ? {d, w: 4} : {d, w: 1.1, q: 1, fill: tone ? '#3b3b43' : '#26262b'});
  return art.map(part => typeof part === 'string' ? {d: part} : part).filter(part => part?.d && !FLOOR.test(part.d)).map(({d, w = 3, q, fill}) =>
    svg('path', {d, 'stroke-width': w, fill: HEX.test(fill) ? fill : fill === true ? 'currentColor' : 'none', ...(q && {class: 'grey'})}));
}

/** A machine on the floor before its light. */
function picture(kind) {
  const box = el('span.art', {}, svg('svg', {viewBox: '0 0 200 150', 'aria-hidden': 'true'}, ...drawing(kind)));
  box.style.setProperty('--glow', HEX.test(kind.glow) ? kind.glow : '#8E8E96');
  return box;
}

/** An <img> cannot send the key of a session, so its pictures are fetched, once each. */
function shownBy(photo) {
  if (!pictures.has(photo)) {
    pictures.set(photo, fetch(photo, {headers: signed()}).then(reply => reply.ok ? reply.blob() : Promise.reject()).then(URL.createObjectURL));
  }
  return pictures.get(photo);
}

/** Lets go of all fetched pictures but these. */
function letGo(kept = []) {
  for (const [photo, address] of pictures) if (!kept.includes(photo)) {
    pictures.delete(photo);
    address.then(URL.revokeObjectURL, () => {});
  }
}

const photoOf = person => person.photo?.etag ? `/v1/profiles/${encodeURIComponent(person.key)}/photo?v=${encodeURIComponent(person.photo.etag)}` : '';

/** A person's picture in a circle, their letters until it is there. */
function face(person, photo = photoOf(person)) {
  const disc = colored(el('span.face', {'aria-hidden': 'true'}, person.initials || '?'), person.color);
  if (!photo) return disc;
  const image = el('img', {src: !session && photo, alt: '', decoding: 'sync', onerror: () => image.remove()});
  if (session) shownBy(photo).then(address => image.src = address, () => { pictures.delete(photo); image.remove(); });
  disc.append(image);
  return disc;
}

// ---- the page

const shape = markName => el(markName === 'ride' ? 'i.ring' : 'i.dot');

function weekStrip({days, marks = {}}) {
  const today = iso(new Date());
  return el('ol.week', {'aria-label': 'This week'}, days.map(({date, kinds, minutes}) => {
    const day = dayOf(date), done = [kinds.map(key => kindOf(key).name).join(' and ') || 'nothing', minutes && `${minutes} min`].filter(part => part);
    const words = `${say(day, {weekday: 'long', month: 'long', day: 'numeric'})}: ${done.join(', ')}`;
    return el(date === today ? 'li.today' : 'li', date === today ? {'aria-current': 'date'} : {}, unseen(words),
      el('span', {'aria-hidden': 'true'}, say(day, {weekday: 'short'})), el('b', {'aria-hidden': 'true'}, String(day.getDate())),
      el('span.marks', {'aria-hidden': 'true'}, kinds.map(key => shape(marks[key]))));
  }));
}

function personBlock(person) {
  const {days = [], figures = [], marks = {}} = person.week || {};
  const idle = !gym.machines.length && !days.some(day => day.kinds.length);         // nothing to do yet, so nothing to count
  return colored(el('article.person', {'data-key': 'person:' + person.key},
    el('h2', {}, el('button.who', {'aria-haspopup': 'dialog', 'data-key': 'open:' + person.key, onclick: () => showPerson(person.key)},
      face(person), el('span.name', {}, person.name), mark('next'))),
    !idle && days.length > 0 && weekStrip({days, marks}),
    !idle && figures.length > 0 && el('dl.figures', {}, figures.slice(0, 3).map(({text, word, kind, value}) =>
      el('div', {}, el('dt', {}, kind && shape(marks[kind]), word),
        el(text.length > 5 ? 'dd.long' : 'dd', {title: Number.isFinite(value) && text !== '—' ? value.toLocaleString() : undefined}, text))))), person.color);
}

const isUp = machine => machine.state === 'on' || machine.state === 'ready';
const stateLine = machine => el(isUp(machine) ? 'span.line.up' : 'span.line', {}, machine.line);

function machineTile(machine) {
  return el('li', {'data-key': 'machine:' + machine.id},
    el('button.machine', {'aria-haspopup': 'dialog', 'data-key': 'open:' + machine.id, onclick: () => showMachine(machine.id)}, picture(kindOf(machine.kind)),
      el('span.title', {}, el('b', {}, machine.name), machine.room && [' ', el('span', {}, machine.room)]), ' ', stateLine(machine)));
}

/** "Walking pad, treadmill, and more": what could come next. */
function next(kinds) {
  const names = kinds.map(({name, maker}, i) => i && !maker ? name[0].toLowerCase() + name.slice(1) : name);
  return names.length > 2 ? `${names[0]}, ${names[1]}, and more` : names.join(' or ');
}

function addTile(kinds) {
  return el('li.add', {'data-key': 'add'}, el('button.machine', {'aria-haspopup': 'dialog', 'data-key': 'open:add', onclick: showKinds},
    el('span.art', {}, mark('add')), el('span', {}, el('span.title', {}, el('b', {}, 'Add Machine')), ' ', el('span.line', {}, next(kinds)))));
}

/** A home without a machine: one large picture and one thing to press. */
function firstMachine(kinds) {
  const shown = (kinds.length ? kinds : gym.kinds).slice(0, 3);
  return el('section.first', {}, shown.length && el('div.stage', {}, shown.map(picture)),
    el('div', {}, el('h2', {}, kinds.length ? 'Add your first machine' : 'No machines yet'),
      el('p', {}, 'What you do on a machine shows up here, on your phone, and on every other machine.')),
    kinds.length && el('button.pill.main', {'aria-haspopup': 'dialog', 'data-key': 'open:add', onclick: showKinds}, 'Add Machine'));
}

function machinesPart() {
  const kinds = gym.canChange ? gym.kinds.filter(kind => kind.canAdd) : [];
  if (!gym.machines.length) return firstMachine(kinds);
  return el('section', {}, el('h2', {}, 'Machines'), el('ul.tiles', {}, gym.machines.map(machineTile), kinds.length && addTile(kinds)));
}

/** What else is here, in words. The owner opens most of it. */
function gymPart(rows) {
  return rows.length && el('section', {}, el('h2', {}, 'Gym'), el('ul.facts', {}, rows.map(({key, name, line, open}) => {
    const inside = [mark(key), el('span', {}, el('b', {}, name), ' ', el('span.line', {}, line))];
    return el('li', {}, open ? el('button', {'aria-haspopup': 'dialog', 'data-key': 'open:' + key, onclick: open}, inside, mark('next')) : inside);
  })));
}

function render() {
  tell($('date'), say(new Date(), {weekday: 'long', month: 'long', day: 'numeric'}));
  const since = heard?.toLocaleTimeString('en-US', {hour: 'numeric', minute: '2-digit'});
  tell($('trouble'), trouble && gym ? session ? `${trouble.message} This is from ${since}.` :
    `Can’t reach your home server · Your machines still work · This is from ${since}` : '');
  $('lock').hidden = !session || !gym;
  if (!gym && !trouble) return;                                                        // its answer is on its way
  if (!gym) {
    const there = page.querySelector('.lost');
    redraw(page, lost());
    if (!there) page.querySelector('.lost h2').focus({preventScroll: true});           // what had the focus is gone
    return;
  }
  $('home').textContent = document.title = gym.home || 'Pelotonal';
  const {people, machines, canChange, kinds} = gym, now = JSON.stringify([iso(new Date()), people, machines, canChange, kinds, gym.gym, home]);
  if (render.last !== now) {
    render.last = now;
    redraw(page, ...[
      people.length && el('section.people', {'aria-label': 'People', 'data-count': people.length}, people.map(personBlock)), machinesPart(),
      gymPart(home ? ownersRows() : gym.gym)].filter(part => part));
  }
  view?.update?.();
}

/** The page before the server has answered once. */
function lost() {
  const refused = trouble.status === 401 || trouble.status === 403;
  if (LOCAL && trouble.status === 401) return closed();
  return el('section.lost', {}, el('h2', {tabindex: -1, 'data-key': 'lost'}, refused ? 'You can’t see this gym' : 'Can’t reach your home server'),
    el('p', {}, refused ? 'Ask somebody at home to add your sign-in.' : 'Your machines still work. What you do on them shows up here when it answers again.'),
    el('button.pill', {'data-key': 'again', onclick: event => { tell(event.target, 'Trying…'); refreshAll(); }}, 'Try Again'));
}

/** On the server's own computer: without a session, or after it. */
function closed() {
  return el('section.lost', {}, el('h2', {tabindex: -1, 'data-key': 'lost'}, trouble.ended ? trouble.message : 'This page needs a new link'),
    el('p', {}, 'Run this on the server, with your own data folder. It prints a link that works once.'),
    copied('Command', 'python3 server/manage_gym.py --data ~/pelotonal-data dashboard'));
}

/** Something to type or paste elsewhere. */
function copied(label, words) {
  const text = el('code', {}, words.split(' ').map((word, i) => [i > 0 && ' ', el('span', {}, word)])), state = el('span', {'aria-live': 'polite'}, 'Copy');
  return el('div.copy', {}, el('span', {}, label), text, el('button.pill', {onclick: async () => {
    try {
      await navigator.clipboard.writeText(words);
      tell(state, 'Copied');
      setTimeout(() => tell(state, 'Copy'), 1800);
    } catch {
      getSelection().selectAllChildren(text);
      tell(state, 'Selected');
    }
  }}, state, unseen(' ' + label)));
}

// ---- the sheet: one at a time, over the page

/** Shows a sheet, or the next step in the open one. build() makes its content; the first h2 in it is its title.
 *  bare: a question, which is left by its answers alone. stay: nothing but its button closes it. owner: only for the owner. */
function open(build, {size = '', bare, back, stop, update, stay, owner} = {}) {
  view?.stop?.();
  view = {back, stop, update, stay, owner};
  sheet.className = size;
  const content = el('div.content', {}, build());
  content.querySelector('h2').id = 'title';
  content.querySelector('h2').tabIndex = -1;
  sheet.replaceChildren(...bare ? [] : [el('div.bar', {}, back && el('button.round', {'aria-label': 'Back', onclick: back}, mark('back')),
    el('button.round.close', {'aria-label': 'Close', onclick: () => sheet.close()}, mark('cross')))], content);
  if (!sheet.open) sheet.showModal();
  sheet.scrollTop = 0;
  (content.querySelector('[autofocus]') || content.querySelector('h2')).focus({preventScroll: true});
  return view;
}

sheet.addEventListener('close', () => {
  if (sheet.open) return;                                                            // the next one is open already
  view?.stop?.();
  view = null;
  sheet.replaceChildren();
  (page.querySelector(`[data-key="${CSS.escape('open:' + opener)}"]`) || page.querySelector('.machine, .first .pill'))?.focus({preventScroll: true});
});
sheet.addEventListener('cancel', event => {
  if (!view?.back && !view?.stay) return;
  event.preventDefault();
  view.back?.();
});
sheet.addEventListener('pointerdown', event => sheet.outside = event.target === sheet);
sheet.addEventListener('click', event => { if (event.target === sheet && sheet.outside && !view?.stay) sheet.close(); });

/** Says what went wrong above a part of the sheet. */
function complain(part, words) {
  if (!part) return notice(words);
  sheet.querySelector('.problem')?.remove();
  const line = el('p.problem', {role: 'alert'}, words);
  part.before(line);
  line.scrollIntoView({block: 'nearest'});
}

/** Runs what a button stands for. Until it is done, nothing else in the sheet can be pressed or typed. */
async function run(button, work) {
  const mine = view, others = [...sheet.querySelectorAll('button:not(.round), input, select')].filter(one => !one.disabled);
  sheet.querySelector('.problem')?.remove();
  others.forEach(one => one.disabled = true);
  try {
    await work();
  } catch (problem) {
    if (view !== mine) return notice(problem.message);
    complain(button.closest('.buttons'), problem.message);
  }
  if (view !== mine) return;
  others.forEach(one => one.disabled = false);
  button.focus();
}

/** Asks before something is gone. */
function question(title, text, label, work, back) {
  open(() => [el('h2', {}, title), el('p.text', {}, text),
    el('div.buttons', {}, el('button.pill.danger', {onclick: event => run(event.target, work)}, label), el('button.pill.bare', {onclick: back}, 'Cancel'))],
  {size: 'small', bare: true, back});
}

const steps = kind => kind.steps?.length > 0 && el('ol.steps', {}, kind.steps.map(step => el('li', {}, step)));

// ---- a person

function workouts(person) {
  const {days = [], recent = [], marks = {}, total} = person.week || {};
  const own = recent.filter(({at}) => days.length && at.slice(0, 10) >= days[0].date && at.slice(0, 10) <= days[days.length - 1].date);
  const rows = own.length ? own : recent.slice(0, 3);
  if (!rows.length) return el('p.text', {}, 'No workouts yet. Every one shows up here.');
  const sum = own.length > 0 && total && `${total.sessions} ${total.sessions === 1 ? 'workout' : 'workouts'} · ${total.minutes} min`;
  return [el('h3', {}, own.length ? 'This Week' : 'Last Workouts', sum && el('span', {}, sum)),
    own.length > 0 && total?.sessions > own.length && el('p.line.shown', {}, `Showing the latest ${own.length} of ${total.sessions} workouts.`),
    el('ul.workouts', {}, rows.map(({kind, title, at, facts}) => el('li', {},
      el('span.day', {}, el('span', {}, say(dayOf(at), {weekday: 'short'})), ' ', el('b', {}, String(dayOf(at).getDate()))),
      el('span.what', {}, el('b', {}, title || kindOf(kind).name), ' ', el('span.line', {}, facts.join(' · '))), shape(marks[kind]), unseen(kindOf(kind).name))))];
}

/** The colors to choose from; the one nearest to the person's own is marked. */
function swatches(person, choose) {
  const own = HEX.test(person.color) ? parts(person.color) : [-99, -99, -99];
  const away = gym.palette.map(({color}) => Math.hypot(...parts(color).map((value, i) => value - own[i])));
  const nearest = away.indexOf(Math.min(...away));
  return el('div.swatches', {role: 'group', 'aria-label': 'Color'}, gym.palette.map(({name, color}, i) => colored(el('button', {
    'aria-label': name, 'aria-pressed': String(i === nearest && away[i] <= 20), 'data-key': 'color:' + name, onclick: () => choose(color)
  }), color)));
}

/** from: the sheet this one was opened in, if any. */
function showPerson(key, from) {
  if (!gym?.people.some(person => person.key === key)) return sheet.close();
  if (!from) opener = key;
  const box = el('div.about');
  let drawn = '';
  const draw = (person = gym.people.find(one => one.key === key)) => {
    if (!person) return sheet.close();
    if (drawn === (drawn = JSON.stringify([person, !!home]))) return;
    const back = () => showPerson(key, from), photo = photoOf(person);
    colored(box, person.color);
    const choose = async color => {
      draw({...person, color});
      const problem = await ask(`/v1/profiles/${encodeURIComponent(key)}/look`, 'PUT', {color}).then(() => null, problem => problem);
      await refresh();
      if (view !== mine) return;
      draw();
      if (problem) complain(box.querySelector('.swatches'), problem.message);
    };
    redraw(box, ...[
      face(person), el('h2', {id: 'title', tabindex: -1}, person.name),
      (person.canEditLook || home) && el('div.buttons.row', {},
        person.canEditLook && el('button.pill', {'data-key': 'picture', onclick: () => choosePicture(person, back)}, photo ? 'Change Picture' : 'Add Picture'),
        home && el('button.pill', {'data-key': 'name', onclick: () => showRename(person, back)}, 'Rename'),
        person.canEditLook && photo && el('button.pill.danger', {'data-key': 'away', onclick: () => question('Remove the picture?',
          `${person.name}’s letters show up in its place, on every machine and phone.`, 'Remove Picture', async () => {
            const asked = view;
            await ask(`/v1/profiles/${encodeURIComponent(key)}/photo`, 'PUT', {jpeg: null});
            await refresh();
            if (view === asked && sheet.open) back();
          }, back)}, home ? 'Remove Picture' : 'Remove')),
      person.canEditLook && swatches(person, choose), workouts(person)].flat().filter(part => part));
  };
  const mine = open(() => { draw(); return box; }, {back: from, owner: !!from, update: () => draw()});
}

// ---- a new picture: choose, move and zoom, send

function choosePicture(person, back) {
  const from = view;
  const input = el('input', {type: 'file', accept: 'image/*', hidden: true, onchange: async () => {
    if (!input.files[0]) return;
    try {
      const image = await readPicture(input.files[0]);
      if (view === from && sheet.open) cropPicture(person, image, back);
    } catch {
      if (view !== from || !sheet.open) return;
      open(() => [el('h2', {}, 'This picture can’t be opened'), el('p.text', {}, 'Choose a JPEG or PNG.'),
        el('div.buttons', {}, el('button.pill', {onclick: back}, 'Back'))], {size: 'small', bare: true, back});
    }
  }});
  sheet.append(input);                                                               // Safari forgets one that is not in the page
  input.click();
}

/** The picture upright and at most 2048 px large, so that moving it stays smooth. */
async function readPicture(file) {
  const image = new Image(), url = URL.createObjectURL(file);
  try {
    image.src = url;
    await image.decode();
    const {naturalWidth: wide, naturalHeight: high} = image, by = Math.min(1, 2048 / Math.max(wide, high));
    return paint(Math.max(1, Math.round(wide * by)), Math.max(1, Math.round(high * by)),
      brush => brush.drawImage(image, 0, 0, brush.canvas.width, brush.canvas.height));
  } finally {
    URL.revokeObjectURL(url);
  }
}

function paint(width, height, work) {
  const canvas = Object.assign(document.createElement('canvas'), {width, height}), brush = canvas.getContext('2d');
  brush.imageSmoothingQuality = 'high';
  work(brush);
  return canvas;
}

function cropPicture(person, image, back) {
  const least = Math.min(image.width, image.height), fingers = new Map();
  let zoom = 1, x = image.width / 2, y = least / 2 + (image.height - least) * .35;     // a face is mostly in the upper part
  const canvas = el('canvas.crop', {tabindex: 0, role: 'img', 'aria-label': 'Your picture. Arrow keys move it, plus and minus zoom.'});
  const slider = el('input', {type: 'range', min: 1, max: 4, step: .01, value: 1, 'aria-label': 'Zoom', oninput: () => zoomTo(+slider.value)});

  function draw() {
    const side = canvas.width = canvas.height = Math.round(canvas.clientWidth * devicePixelRatio), seen = least / zoom, half = seen / 2;
    x = Math.min(Math.max(x, half), image.width - half);
    y = Math.min(Math.max(y, half), image.height - half);
    slider.value = zoom;
    slider.style.setProperty('--at', (zoom - 1) / 3);
    const brush = canvas.getContext('2d');
    brush.drawImage(image, x - half, y - half, seen, seen, 0, 0, side, side);
    brush.fillStyle = 'rgb(0 0 0 / .6)';
    brush.rect(0, 0, side, side);
    brush.arc(side / 2, side / 2, side / 2 - devicePixelRatio, 0, 2 * Math.PI, true);
    brush.fill();
  }
  function move(dx, dy) {
    const by = least / zoom / canvas.clientWidth;
    x -= dx * by;
    y -= dy * by;
    draw();
  }
  /** Zooms around a point of the frame, 0 to 1. */
  function zoomTo(value, atX = .5, atY = .5) {
    const before = least / zoom;
    zoom = Math.min(Math.max(value, 1), 4);
    x += (atX - .5) * (before - least / zoom);
    y += (atY - .5) * (before - least / zoom);
    draw();
  }

  canvas.addEventListener('pointerdown', event => {
    canvas.setPointerCapture(event.pointerId);
    fingers.set(event.pointerId, event);
  });
  canvas.addEventListener('pointermove', event => {
    const was = fingers.get(event.pointerId);
    if (!was) return;
    const [other] = [...fingers.values()].filter(one => one.pointerId !== event.pointerId);
    fingers.set(event.pointerId, event);
    move((event.clientX - was.clientX) / fingers.size, (event.clientY - was.clientY) / fingers.size);
    if (!other) return;
    const far = one => Math.hypot(one.clientX - other.clientX, one.clientY - other.clientY) || 1, frame = canvas.getBoundingClientRect();
    zoomTo(zoom * far(event) / far(was),
      ((event.clientX + other.clientX) / 2 - frame.x) / frame.width, ((event.clientY + other.clientY) / 2 - frame.y) / frame.height);
  });
  for (const name of ['pointerup', 'pointercancel']) canvas.addEventListener(name, event => fingers.delete(event.pointerId));
  canvas.addEventListener('wheel', event => {
    event.preventDefault();
    zoomTo(zoom * Math.exp(-event.deltaY / 300), event.offsetX / canvas.clientWidth, event.offsetY / canvas.clientHeight);
  }, {passive: false});
  canvas.addEventListener('keydown', event => {
    const step = {ArrowLeft: [12, 0], ArrowRight: [-12, 0], ArrowUp: [0, 12], ArrowDown: [0, -12]}[event.key], by = {'+': 1.1, '=': 1.1, '-': 1 / 1.1}[event.key];
    if (!step && !by) return;
    event.preventDefault();
    step ? move(...step) : zoomTo(zoom * by);
  });

  const send = async () => {
    const from = view;
    const seen = least / zoom, half = seen / 2;
    const ready = paint(512, 512, brush => {
      brush.fillStyle = HEX.test(person.color) ? person.color : '#000';                // what shows through a cut-out
      brush.fillRect(0, 0, 512, 512);
      brush.drawImage(image, x - half, y - half, seen, seen, 0, 0, 512, 512);
    });
    const jpeg = await squeeze(ready);
    if (view !== from || !sheet.open) return;
    await ask(`/v1/profiles/${encodeURIComponent(person.key)}/photo`, 'PUT', {jpeg});
    await refresh();
    if (view === from && sheet.open) back();
  };
  const resized = new ResizeObserver(draw);
  open(() => colored(el('div.cropping', {}, el('h2', {}, 'Move and Zoom'), canvas,
    el('div.zoom', {}, el('button.round', {'aria-label': 'Smaller', onclick: () => zoomTo(zoom / 1.2)}, mark('less')), slider,
      el('button.round', {'aria-label': 'Larger', onclick: () => zoomTo(zoom * 1.2)}, mark('more'))),
    el('div.buttons', {}, el('button.pill.own', {onclick: event => run(event.target, send)}, 'Use Picture'))), person.color),
  {back, stop: () => resized.disconnect()});
  resized.observe(canvas);
}

/** The picture as a JPEG in base64, small enough to travel: under 100 KB where possible, never above what the server takes. */
async function squeeze(canvas) {
  let blob;
  for (const quality of [.9, .84, .76, .66, .54, .4, .25]) {
    blob = await new Promise(done => canvas.toBlob(done, 'image/jpeg', quality));
    if (blob && blob.size <= 100000) break;
  }
  if (!blob || blob.size > LARGEST) throw new Problem('This picture can’t be used. Choose another one.');
  return new Promise((done, fail) => {
    const reader = new FileReader();
    reader.onload = () => done(reader.result.slice(reader.result.indexOf(',') + 1));
    reader.onerror = () => fail(new Problem('This picture can’t be used. Choose another one.'));
    reader.readAsDataURL(blob);
  });
}

// ---- machines

function showKinds() {
  opener = 'add';
  if (home?.mode === 'none') return showNoAccess();
  open(() => [el('h2', {}, 'Add a Machine'), el('ul.tiles.kinds', {}, gym.kinds.filter(kind => kind.canAdd).map(kind =>
    el('li', {}, el('button.machine', {onclick: () => showNew(kind)}, picture(kind), el('span.title', {}, el('b', {}, kind.name))))))], {size: 'wide'});
}

const field = (label, name, value, more = {}) => el('label.field', {}, el('span', {}, label),
  el('input', {name, value, maxlength: 40, autocomplete: 'off', enterkeyhint: 'done', ...more}));

/** The name and room of a machine. send gets both. */
function placeForm(machine, label, send) {
  const save = el('button.pill.main', {type: 'submit'}, label);
  const form = el('form', {onsubmit: event => {
    event.preventDefault();
    if (!save.disabled) run(save, () => send(Object.fromEntries(['name', 'room'].map(name => [name, form.elements[name].value.trim()]))));
  }}, field('Name', 'name', machine.name, {required: true}), field('Room', 'room', machine.room || '', {placeholder: 'Optional'}), el('div.buttons', {}, save));
  return {form, save};
}

/** A reset machine can still say On now or Ready. Offer its own code to keep its workouts and goals. */
function showNew(kind) {
  const candidates = () => gym.machines.filter(machine => machine.kind === kind.key);
  const existing = kind.connect?.includes('code') ? candidates() : [];
  if (!existing.length) return addForm(kind, showKinds);
  const one = existing.length === 1;
  const title = one ? `${existing[0].name} is already here` : 'Which machine?';
  const detail = machine => [one && machine.room, machine.line].filter(Boolean).join(' · ');
  const choices = existing.map(machine => {
    const line = el('span.line', {}, detail(machine));
    const action = el('span', {}, codeTitle(machine));
    const same = existing.filter(item => item.name === machine.name && item.room === machine.room);
    const name = same.length > 1 ? `${machine.name} (${same.indexOf(machine) + 1})` : machine.name;
    const button = el(one ? 'button.pill.main' : 'button.reconnect', {
      onclick: event => codeCounts(machine.id) ? showCode(machine.id) : run(event.currentTarget, () => newCode(machine.id))
    }, !one && el('span.what', {}, el('b', {}, name), machine.room && [' ', el('span', {}, machine.room)], ' ', line),
    !one && ' ', action);
    return {button, line, action};
  });
  open(() => [picture(kind), el('h2', {}, title),
    one && el('p.state', {}, choices[0].line),
    one && el('p.text', {}, 'Reconnect with a code to keep your workouts together.'),
    el('div.buttons', {}, one ? choices[0].button : el('div', {}, choices.map(choice => choice.button)),
      el('button.pill', {onclick: () => addForm(kind, () => showNew(kind))}, 'Add Another One'))],
  {back: showKinds, update: () => {
    // Another screen may have renamed or removed a machine, or changed what the buttons should say.
    const now = candidates();
    if (now.length !== existing.length || now.some((machine, i) => machine.id !== existing[i].id ||
        machine.name !== existing[i].name || machine.room !== existing[i].room)) return showKinds();
    choices.forEach(({action, line}, i) => {
      tell(action, codeTitle(now[i]));
      tell(line, detail(now[i]));
    });
  }});
}

function addForm(kind, back) {
  open(() => [picture(kind), el('h2', {}, kind.name), placeForm({name: kind.name}, 'Add Machine', async ({name, room}) => {
    const before = new Set(gym.machines.map(machine => machine.id));
    const answer = await change({action: 'add', kind: kind.key, name: name || kind.name, room});
    if (!answer) return;
    // Other screens can add machines while this form is open. Never guess between two candidates.
    const id = answer.addedMachine || (answer.code && answer.pairing?.machine);
    const candidates = gym.machines.filter(machine => machine.kind === kind.key && !before.has(machine.id));
    const added = id ? find(id) : candidates.length === 1 ? candidates[0] : null;
    if (!added) { sheet.close(); return notice('Check Machines for your new machine.'); }
    opener = added.id;
    if (answer.code && codeCounts(added.id)) showCode(added.id);
    else if (added.state === 'new') showMachine(added.id);
    else if (kind.steps?.length) showSteps(added.id);
    else {
      sheet.close();
      notice(`${added.name} added`);
    }
  }).form], {back});
}

/** A machine without a connection of its own: how its workouts get here. */
function showSteps(id) {
  const machine = find(id), kind = kindOf(machine.kind);
  open(() => [picture(kind), el('h2', {}, `${machine.name} added`), steps(kind),
    el('div.buttons', {}, el('button.pill.main', {onclick: () => sheet.close()}, 'Done'))]);
}

/** A machine with a program of its own: its code, what to do with it, and a look every two seconds whether it has signed in. */
function showCode(id) {
  opener = id;
  const {code, until, id: pairingId} = codes.get(id), machine = find(id), kind = kindOf(machine.kind), wasOn = machine.state === 'on';
  const left = el('span'), bar = el('i'), state = el('span'), waiting = `Waiting for ${machine.name}`;
  const {address, check} = gym.pairing;
  const over = (words, more = `Get a new one when you stand in front of ${machine.name}.`) => {
    codes.delete(id);
    open(() => [el('h2', {}, words), el('p.text', {}, more),
      el('div.buttons', {}, el('button.pill.main', {onclick: event => run(event.target, () => newCode(id))}, 'New Code'))], {size: 'small'});
  };
  const tick = () => {
    const rest = Math.max(0, Math.ceil((until - ahead - Date.now()) / 1000));
    if (!rest) return over('This code has expired');
    left.textContent = `${Math.floor(rest / 60)}:${String(rest % 60).padStart(2, '0')} left`;
    bar.style.setProperty('--at', Math.min(1, rest / 600));
  };
  const clock = setInterval(tick, 500);
  let asking = false, cancelling = false;
  const look = setInterval(async () => {
    if (asking || cancelling || document.hidden) return;
    asking = true;
    await refresh();
    asking = false;
  }, 2000);
  open(() => [el('h2', {}, `Connect ${machine.name}`),
    el('p.code', {'aria-label': `Code ${[...code].join(' ')}`}, el('span', {}, code.slice(0, 4)), el('span', {}, code.slice(4))),
    el('div.time', {}, el('div.track', {'aria-hidden': 'true'}, bar), left), steps(kind) || el('p.text', {}, `Type this code on ${machine.name}.`),
    address && el('dl.door', {}, el('div', {}, el('dt', {}, 'Address'), el('dd', {}, address)), check && el('div', {}, el('dt', {}, 'Check number'), el('dd', {}, check))),
    check && el('p.text', {}, `${machine.name} shows the same number before it connects. If it shows another one, don’t go on.`),
    el('p.waiting', {role: 'status'}, state, el('span.dots', {'aria-hidden': 'true'}, el('i'), el('i'), el('i'))),
    el('div.buttons', {}, el('button.pill.bare', {onclick: event => run(event.target, async () => {
      cancelling = true;
      try {
        if (!await change({action: 'cancel', pairingId})) return;
        codes.delete(id);
        sheet.close();
      } finally {
        cancelling = false;
      }
    })}, 'Cancel Code'))], {stop: () => { clearInterval(clock); clearInterval(look); }, update: () => {
    const now = find(id), words = trouble ? 'Can’t reach your home server' : waiting;
    if (!now) return sheet.close();
    tell(state, words);
    if (cancelling || trouble || codeCounts(id)) return;
    if (gym.pairing?.machine === id || now.state !== 'on') return over('This code no longer works');
    if (!wasOn) return signedIn(now);
    over('This code has been used', `If ${now.name} still asks for a code, get a new one.`);     // by the machine, or by wrong tries: nobody can tell
  }});
  state.textContent = waiting;
  tick();
}

function signedIn(machine) {
  codes.delete(machine.id);
  const mine = open(() => [el('span.done', {}, mark('tick')), el('h2', {}, `${machine.name} is connected`),
    el('p.text', {role: 'status'}, 'What you do on it shows up here.')], {size: 'small'});
  setTimeout(() => { if (view === mine) sheet.close(); }, 2600);
}

async function newCode(id) {
  if (!await change({action: 'code', machine: id})) return;
  if (codeCounts(id)) showCode(id);
  else notice('This code is no longer available. Get a new one.');
}

function codeTitle(machine) {
  return codeCounts(machine.id) ? 'Show Code' : machine.state === 'new' || machine.state === 'hand' ? 'Get a Code' : 'New Code';
}

function showMachine(id) {
  opener = id;
  const machine = find(id), kind = kindOf(machine.kind), back = () => showMachine(id), users = home && usersOf(id);
  const takesCode = kind.connect?.includes('code'), byHand = !takesCode || machine.state === 'hand';     // what is counted by hand may get a program one day
  if (!codeCounts(id)) codes.delete(id);
  const line = el('p.state', {}, stateLine(machine)), waiting = machine.state === 'new';
  const codeLabel = () => codeTitle(machine);
  const code = takesCode && el(waiting ? 'button.pill.main' : 'button.pill', {
    onclick: event => codeCounts(id) ? showCode(id) : run(event.target, () => newCode(id))
  }, codeLabel());
  const remove = machine.canRemove && el('button.pill.danger', {onclick: () => question(`Remove ${machine.name}?`,
    byHand ? 'Its workouts stay.' : 'Its workouts stay. To use it here again, it needs a new code.', 'Remove Machine', async () => {
      if (!await change({action: 'remove', machine: id})) return;
      sheet.close();
      notice(`${machine.name} removed`);
    }, back)}, 'Remove');
  open(() => {
    const top = [picture(kind), el('h2', {}, machine.name), line];
    if (!gym.canChange) return [...top, machine.room && el('p.text', {}, machine.room)];
    const {form, save} = placeForm(machine, 'Save', async place => {
      if (!await change({action: 'edit', machine: id, ...place})) return;
      sheet.close();
    });
    const same = () => {
      const {name, room} = form.elements;
      save.parentNode.hidden = name.value.trim() === machine.name.trim() && room.value.trim() === (machine.room || '').trim();
      save.disabled = !name.value.trim();
    };
    form.addEventListener('input', same);
    same();
    return [...top, waiting && el('div.buttons', {}, code), form, users && el('ul.rows', {}, entry(null, 'Who Uses It', users, () => showUsers(id, back))), byHand && steps(kind),
      (code && !waiting || remove) && el('div.buttons.row', {}, !waiting && code, remove), machine.app && el('p.version', {}, `Version ${machine.app}`)];
  }, {update: () => {
    const now = find(id);
    if (!now) return sheet.close();
    line.replaceChildren(stateLine(now));
    if (code) tell(code, codeLabel());
  }});
}

// ---- when to ask

window.addEventListener('online', () => { if (!expired()) refreshAll(); });
window.addEventListener('hashchange', () => { if (link = keyOfLink()) enter(); });     // a new link in the same tab
window.addEventListener('pagehide', () => leave('This session has ended'));            // nothing here outlives the page
document.addEventListener('visibilitychange', () => { if (!document.hidden && !expired()) refreshAll(); });
for (const name of ['pointerdown', 'keydown']) window.addEventListener(name, () => touched = Date.now(), {capture: true, passive: true});
setInterval(() => {
  if (expired() || document.hidden || view || (session && Date.now() - touched > 300000)) return;       // looking alone keeps no session open
  if (trouble || Date.now() - heard > 300000) refreshAll();
}, 10000);

/** Whether the session was left alone too long. The server has closed it by now. */
function expired() {
  if (session && Date.now() - used > IDLE) leave('This session has ended');
  return !session && LOCAL && trouble?.status === 401;
}

// On a phone the sheet stands on the keyboard, not behind it.
for (const name of ['resize', 'scroll']) window.visualViewport?.addEventListener(name, () => {
  const {height, offsetTop, scale} = window.visualViewport;
  sheet.style.setProperty('--keys', scale > 1.01 ? '0px' : `${Math.max(0, window.innerHeight - height - offsetTop)}px`);
});

$('lock').addEventListener('click', () => leave('Locked'));
tell($('date'), say(new Date(), {weekday: 'long', month: 'long', day: 'numeric'}));
setTimeout(() => $('wait')?.removeAttribute('hidden'), 400);
window.addEventListener('DOMContentLoaded', enter);                                    // owner.js is there by then
