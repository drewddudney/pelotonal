'use strict';

// What whoever looks after this home may change: its people, who has access, the watches, the race, the class plan, the coach.
// All of it is in GET /v1/home, which answers nobody else. Without that answer nothing here shows.

const COUNTS = {
  distance: ['Distance', 'Miles ridden.'],
  calories: ['Calories', 'What rides and lifts took, worked out from their power.'],
  time: ['Ride Time', 'Every minute on the bike.'],
  rides: ['Rides', 'One for every saved ride.'],
  points: ['Zone Points', 'Minutes in heart zones, the harder the more. Needs a heart rate sensor.'],
  move: ['Move Ring', 'The red Move ring, all day, from each iPhone.']
};
const BONUS = {distance: ' They add miles to the race.', points: ' They add points to the race.'};

// ---- small helpers

/** Changes the home and shows the state that comes back. Null when nobody is waiting for the answer any more. */
async function amend(body) {
  const mine = ++turn, from = view;
  let answer;
  try {
    answer = await ask('/v1/home', 'POST', body, mine);
  } catch (problem) {
    if (!problem.status) refreshHome();                                                // it may have arrived all the same
    throw problem;
  }
  if (mine < revoked || !home) return null;
  takeHome(answer.state, mine);
  return view === from && sheet.open ? answer : null;
}

/** What only one answer brings, such as a new key: shown even if its sheet was closed meanwhile, or it would be lost. */
async function amendAndTell(body, tellIt) {
  const mine = ++turn, answer = await ask('/v1/home', 'POST', body, mine);
  if (mine < revoked || !home) return;
  takeHome(answer.state, mine);
  tellIt(answer);
}

/** A person with letters and picture, also one whose workouts this login may not see. */
const whole = person => ({initials: letters(person.name), ...person, ...gym.people.find(one => one.key === person.key), name: person.name});
const letters = name => {
  const words = name.split(/\s+/).filter(Boolean);
  return [words[0], words.length > 1 && words[words.length - 1]].filter(Boolean).map(word => [...word][0].toUpperCase()).join('');
};
const personOf = key => home.people.find(person => person.key === key);

/** "Alex, Sam, and 3 more" */
function names(keys) {
  const said = keys.slice(0, keys.length > 3 ? 2 : 3).map(key => personOf(key)?.name || 'somebody who left');
  if (keys.length > 3) said.push(`${keys.length - 2} more`);
  return new Intl.ListFormat('en').format(said);
}
const orEverybody = keys => keys.length > 2 && keys.length === home.people.length ? 'everybody' : names(keys);

const hint = words => el('p.hint', {}, words);

/** A line of a list that opens something. */
function entry(picture, title, line, go, key = title) {
  return el('li', {}, el('button.entry', {'data-key': key, onclick: go}, picture, el('span.what', {}, el('b', {}, title), ' ', el('span.line', {}, line)), mark('next')));
}

/** On or off. */
function toggle(title, line, on, props = {}) {
  const input = el('input', {type: 'checkbox', role: 'switch', checked: on, ...props});
  return {input, line: el('label.switch', {}, el('span.what', {}, el('b', {}, title), ' ', el('span.line', {}, line)), input)};
}

const picker = (options, value, props = {}) =>
  el('select', props, options.map(([key, words, off]) => el('option', {value: key, selected: key === value, disabled: off}, words)));
const chooser = (label, select) => el('label.field', {}, el('span', {}, label), select);

/** Faces to choose one of (radio) or several (checkbox). */
function faces(label, type, people, chosen) {
  const box = el('fieldset.faces', {}, el('legend', {}, label), people.map(person => el('label', {},
    el('input', {type, name: 'who', value: person.key, checked: chosen.includes(person.key)}), face(whole(person)), el('span.name', {}, person.name))));
  return {box, read: () => [...box.querySelectorAll(':checked')].map(input => input.value)};
}

/** A form. Its button waits until something in it is different, unless it makes something new. */
function filled(label, read, send, parts, isNew) {
  const save = el('button.pill.main', {type: 'submit'}, label), buttons = el('div.buttons', {hidden: !isNew}, save);
  const form = el('form', {onsubmit: event => {
    event.preventDefault();
    if (!save.disabled && !buttons.hidden) run(save, () => send(read()));
  }}, parts, buttons);
  const before = JSON.stringify(read());
  if (!isNew) for (const name of ['input', 'change']) form.addEventListener(name, () => buttons.hidden = JSON.stringify(read()) === before);
  // What is wrong may be folded away.
  form.addEventListener('invalid', event => event.target.closest('details')?.setAttribute('open', ''), true);
  return form;
}

// ---- the rows on the page

function ownersRows() {
  const {people, access, coach, club, mode} = home;
  const rows = [
    {key: 'people', name: 'People', line: people.length > 3 ? `${people.length} people` : names(people.map(person => person.key)) || 'Nobody yet', open: showPeople},
    {key: 'phones', name: 'Phones', line: access.length ? `${access.length} connected` : mode === 'none' ? 'No access yet' : 'None yet', open: showPhones},
    watchPlaces().length && {key: 'watch', name: 'Apple Watch', line: watchLine(), open: showWatches},
    (people.length > 1 || home.raceMonths.length) && {key: 'race', name: 'Race', line: raceLine(), open: showRace},
    {key: 'plan', name: 'Class Plan', line: club ? club.name : 'None', open: showClub},
    {key: 'coach', name: 'AI Coach', line: coach ? coach.name : 'None', open: showCoach}
  ].filter(Boolean);
  const zone = home.timeZone.split('/').pop().replaceAll('_', ' ');
  return [...rows, ...gym.gym.filter(({key}) => key !== 'phones').map(row => row.key === 'software' ? {...row, line: `${row.line} · ${zone} time`} : row)];
}

// ---- people

const phonesOf = key => home.access.filter(grant => grant.preferred === key).map(grant => grant.login || grant.name);

/** A list that follows the home while it is open. */
function follow(list, rows) {
  let drawn;
  return () => {
    const now = JSON.stringify([home, gym?.people.map(photoOf)]);
    if (drawn === now) return;
    drawn = now;
    redraw(list, ...rows());
  };
}

function showPeople() {
  opener = 'people';
  const list = el('ul.rows');
  const draw = follow(list, () => home.people.map(person => entry(face(whole(person)), person.name,
    new Intl.ListFormat('en').format(phonesOf(person.key)) || 'No phone', () => editPerson(person.key), person.key)));
  draw();
  open(() => [el('h2', {}, 'People'), list, el('div.buttons', {}, el('button.pill.main', {onclick: showNewPerson}, 'Add Person'))], {update: draw, owner: true});
}

/** Their own sheet, or just the name when this login may not see more of them. */
function editPerson(key) {
  gym.people.some(person => person.key === key) ? showPerson(key, showPeople) : showRename(personOf(key), showPeople);
}

function nameForm(title, label, value, more, send, back) {
  const input = field('Name', 'name', value, {maxlength: 64, required: true, autofocus: true});
  const read = () => input.querySelector('input').value.trim();
  open(() => [el('h2', {}, title), filled(label, read, send, [input, more && hint(more)], !value)], {back, owner: true});
}

function showNewPerson() {
  nameForm('Add a Person', 'Add Person', '', '', async name => {
    const from = view, answer = await amend({action: 'add', name});
    await refresh();
    if (answer && view === from && sheet.open) editPerson(answer.person);
  }, showPeople);
}

function showRename(person, back) {
  nameForm(`Rename ${person.name}`, 'Save', person.name, 'Workouts, picture and phones stay as they are.', async name => {
    const from = view;
    await amend({action: 'edit', person: person.key, name});
    await refresh();
    if (view === from && sheet.open) back();
  }, back);
}

// ---- phones and logins

const LEVELS = [['', 'Can’t see'], ['see', 'Can see'], ['change', 'Can change']];

function rightsLine({reads, writes, owner}) {
  const changes = writes.filter(personOf), sees = reads.filter(key => personOf(key) && !writes.includes(key));
  return [changes.length && `Can change ${orEverybody(changes)}`, sees.length && `Can see ${orEverybody(sees)}`, owner && 'Whole home'].filter(Boolean).join(' · ') || 'Can see nobody';
}

function showPhones() {
  opener = 'phones';
  if (home.mode === 'none') return showNoAccess();
  if (!home.people.length) return showPeople();
  const list = el('ul.rows');
  const draw = follow(list, () => home.access.map(grant => {
    const person = personOf(grant.preferred);
    return entry(person ? face(whole(person)) : el('span.face.none', {}, mark('phones')), grant.login || grant.name, rightsLine(grant), () => showPhone(grant.id), grant.id);
  }));
  draw();
  open(() => [el('h2', {}, 'Phones'), list, !home.access.length && el('p.text', {}, 'A phone gets a key of its own, for whoever carries it.'),
    el('div.buttons', {}, el('button.pill.main', {onclick: () => showNewPhone(false)}, 'Add a Phone'),
      home.mode === 'tailscale' && el('button.pill', {onclick: () => showNewPhone(true)}, 'Allow a Tailscale Login')), addressPart()],
  {update: draw, owner: true});
}

const addressPart = () => home.url ? copied('Address', home.url) : [
  hint('Phones can’t reach this home yet. Give it an address on the server, then start the server again:'),
  copied('Command', 'python3 server/manage_gym.py --data ~/pelotonal-data network --tailscale')];

/** A home that was made for the trainer alone. */
function showNoAccess() {
  open(() => [el('h2', {}, 'This home has no address yet'),
    el('p.text', {}, 'Phones and other machines need one. Stop the server, run this once with your own data folder, and start it again.'),
    copied('Command', 'python3 server/setup_server.py --data ~/pelotonal-data --upgrade --tailscale'),
    hint('docs/HOUSEHOLD.md has the ways without Tailscale.')], {owner: true});
}

/** Whose workouts a phone shows, whose it may change, and whether it may change the home. A new key for looking only
 *  can't change anybody: strict keeps to that. */
function rightsPart(owner, levels, wholeHome, strict) {
  const selects = new Map(), may = toggle('Whole Home', 'May change people, machines, the race and who has access', wholeHome);
  const settle = () => {
    const looksOnly = strict && selects.get(owner).value === 'see';
    for (const [key, select] of selects) {
      if (key === owner) continue;
      if (looksOnly && select.value === 'change') select.value = 'see';
      select.querySelector('[value=change]').disabled = looksOnly;
    }
    may.input.disabled = [...selects.values()].every(select => select.value !== 'change');
    if (may.input.disabled) may.input.checked = false;
  };
  const rows = home.people.map(person => {
    const select = picker(person.key === owner ? LEVELS.slice(1) : LEVELS, levels.get(person.key) || '', {onchange: settle});
    selects.set(person.key, select);
    return el('label.level', {}, face(whole(person)), el('span.name', {}, person.name), select);
  });
  settle();
  const having = (...wanted) => [...selects].filter(([, select]) => wanted.includes(select.value)).map(([key]) => key);
  return {box: el('div', {}, el('h3', {}, 'Workouts'), rows, may.line), levels: () => new Map([...selects].map(([key, select]) => [key, select.value])),
    read: () => ({read: having('see', 'change'), write: having('change'), wholeHome: may.input.checked})};
}

function showNewPhone(byLogin) {
  const without = home.people.find(person => !phonesOf(person.key).length) || home.people[0];
  const who = faces('Whose is it?', 'radio', home.people, [without.key]), box = el('div');
  const name = byLogin ? field('Tailscale login', 'login', '', {maxlength: 254, required: true, inputmode: 'email', autocapitalize: 'none', spellcheck: 'false', placeholder: 'The address they sign in with'})
    : field('Name of the phone', 'label', '', {maxlength: 64});
  const typed = name.querySelector('input'), owner = () => who.read()[0];
  let rights;
  const draw = () => {
    const levels = rights?.levels() || new Map();
    if (rights) levels.set(draw.owner, '');
    draw.owner = owner();
    rights = rightsPart(owner(), levels.set(owner(), 'change'), false, true);
    box.replaceChildren(rights.box);
    if (!byLogin) typed.placeholder = `${personOf(owner()).name} phone`.slice(0, 64);
  };
  draw();
  who.box.addEventListener('change', draw);
  const read = () => ({...rights.read(), owner: owner(), ...(byLogin ? {login: typed.value.trim()} : {label: typed.value.trim() || typed.placeholder})});
  open(() => [el('h2', {}, byLogin ? 'Allow a Login' : 'Add a Phone'), filled(byLogin ? 'Allow Login' : home.url ? 'Show the Code' : 'Make a Key', read, async given => {
    const body = {action: byLogin ? 'login' : 'phone', ...given, readOnly: !given.write.includes(given.owner)};
    if (!byLogin) return amendAndTell(body, ({token, scan}) => scan ? showScan(given.label, token, scan) : showKey(`Key for ${given.label}`, token, 'Enter it on the phone now.',
      ['On the iPhone, open the app’s page for your gym’s server.', 'Enter the address.', 'Turn on Access Token and enter the key.']));
    if (await amend(body)) showPhones();
  }, [home.people.length > 1 && who.box, name, box], true)], {back: showPhones, owner: true});
}

/** Dark squares with the light edge a camera needs. */
function scanPicture(rows) {
  const size = rows.length + 8;
  const d = rows.flatMap((row, y) => [...row.matchAll(/1+/g)].map(({0: run, index}) => `M${index + 4} ${y + 4}h${run.length}v1h-${run.length}z`)).join('');
  return svg('svg', {class: 'scan', viewBox: `0 0 ${size} ${size}`, role: 'img', 'aria-label': 'Code to scan with the iPhone', 'shape-rendering': 'crispEdges'}, svg('path', {d}));
}

/** The address and the key of a new phone in one picture, once. By hand they are there as well. */
function showScan(name, key, rows) {
  const steps = [/\.ts\.net(:|\/|$)/.test(home.url) && 'Sign in to Tailscale on the iPhone.', 'Open Pelotonal and tap Connect Your Gym.', 'Point the camera at this code.'];
  open(() => [el('h2', {}, `Connect ${name}`), scanPicture(rows), el('ol.steps', {}, steps.filter(Boolean).map(step => el('li', {}, step))),
    hint('This code works like a password and is shown only this once.'),
    el('details.byhand', {}, el('summary', {}, 'Type it instead'), addressPart(), copied('Key', key)),
    el('div.buttons', {}, el('button.pill.main', {onclick: () => sheet.close()}, 'Done'))], {bare: true, stay: true, owner: true});
}

/** A key, once. Nothing but Done takes it away. */
function showKey(title, key, words, steps) {
  open(() => [el('h2', {}, title), el('p.text', {}, `${words} It is shown only this once and works like a password.`),
    steps && [el('ol.steps', {}, steps.map(step => el('li', {}, step))), addressPart()], copied('Key', key),
    el('div.buttons', {}, el('button.pill.main', {onclick: () => sheet.close()}, 'Done'))], {bare: true, stay: true, owner: true});
}

function showPhone(id) {
  const grant = home.access.find(one => one.id === id);
  if (!grant) return showPhones();
  const name = grant.login || grant.name, back = () => showPhone(id);
  const levels = new Map(grant.reads.map(key => [key, grant.writes.includes(key) ? 'change' : 'see']));
  const rights = rightsPart(grant.preferred, levels, grant.owner);
  const since = say(new Date(grant.created * 1000), {month: 'long', day: 'numeric', year: 'numeric'});
  open(() => [el('h2', {}, name), el('p.state', {}, el('span.line', {}, `${grant.login ? 'Allowed' : 'Key made'} ${since}`)),
    filled('Save', rights.read, async given => { if (await amend({action: 'permissions', id, ...given})) showPhones(); }, [rights.box]),
    el('div.buttons', {}, el('button.pill.danger', {onclick: () => question(`Remove ${name}?`,
      'It gets nothing from this home any more. What is on the phone already stays there.', 'Remove', async () => {
        if (await amend({action: 'revoke', id})) showPhones();
      }, back)}, 'Remove'))],
  {back: showPhones, owner: true, update: () => { if (!home?.access.some(one => one.id === id)) showPhones(); }});
}

// ---- who uses a machine

/** In words, or nothing for a machine that has no such list. */
function usersOf(id) {
  const machine = home.machines.find(one => one.id === id);
  return machine?.code && home.people.length > 1 ? machine.people ? names(machine.people) : 'Everybody' : '';
}

function showUsers(id, back) {
  if (!home) return back();
  const machine = home.machines.find(one => one.id === id), everybody = home.people.map(person => person.key);
  const who = faces('People', 'checkbox', home.people, machine.people || everybody);
  open(() => [el('h2', {}, `Who uses ${machine.name}?`), filled('Save', who.read, async people => {
    if (await amend({action: 'who', machine: id, people: people.length === everybody.length ? null : people})) back();
  }, [who.box, hint('With everybody chosen, people you add later may use it too.')])], {back, owner: true});
}

// ---- whose Apple Watch a machine wakes

/** The machines with places for watches: [slot, name, [first, second]]. */
function watchPlaces() {
  const rides = home.machines.filter(machine => kindOf(machine.kind).mark === 'ride'), trainer = home.machines.find(machine => machine.kind === 'tonal');
  const places = slot => [0, 1].map(place => home.people.find(person => person[slot] === place)?.key || null);
  return [(rides.length > 0 || places('bikeSlot').some(Boolean)) && ['bike', rides.length === 1 ? rides[0].name : 'Bikes', places('bikeSlot')],
    (home.trainer || places('tonalSlot').some(Boolean)) && ['tonal', trainer?.name || 'Trainer', places('tonalSlot')]].filter(Boolean);
}

function watchLine() {
  const used = watchPlaces().map(([, name, keys]) => [name, keys.filter(Boolean)]).filter(([, keys]) => keys.length);
  if (!used.length) return 'Starts for nobody';
  if (used.length === watchPlaces().length && used.every(([, keys]) => [...keys].sort().join() === [...used[0][1]].sort().join())) return `Starts for ${names(used[0][1])}`;
  return used.map(([name, keys]) => `${name}: ${names(keys)}`).join(' · ');
}

function showWatches() {
  opener = 'watch';
  const chosen = {}, everybody = [['', 'Nobody'], ...home.people.map(({key, name}) => [key, name])];
  const parts = watchPlaces().map(([slot, name, keys]) => {
    const pair = chosen[slot] = keys.map(key => picker(everybody, key || ''));
    let before = pair.map(select => select.value);
    pair.forEach((select, i) => select.addEventListener('change', () => {              // nobody has two places: they change over
      if (select.value && pair[1 - i].value === select.value) pair[1 - i].value = before[i];
      before = pair.map(one => one.value);
    }));
    return el('fieldset', {}, el('legend', {}, name), el('div.pair', {}, pair.map((select, i) => chooser(`Watch ${i + 1}`, select))));
  });
  const kept = slot => [0, 1].map(place => home.people.find(person => person[slot + 'Slot'] === place)?.key || null);
  const read = () => Object.fromEntries(['bike', 'tonal'].map(slot => [slot, chosen[slot]?.map(select => select.value || null) || kept(slot)]));
  open(() => [el('h2', {}, 'Apple Watch'), el('p.text', {}, 'Starts by itself when a workout begins on the machine. Each has room for two people.'),
    filled('Save', read, async places => { if (await amend({action: 'slots', ...places})) sheet.close(); }, parts)], {owner: true});
}

// ---- the race

/** The month at home, "2027-01", and others counted from one. */
const monthAtHome = () => {
  const found = Object.fromEntries(new Intl.DateTimeFormat('en-US', {timeZone: home.timeZone, year: 'numeric', month: '2-digit'})
    .formatToParts(Date.now() + ahead).map(({type, value}) => [type, value]));
  return `${found.year}-${found.month}`;
};
const months = (month, by) => iso(new Date(+month.slice(0, 4), +month.slice(5) - 1 + by, 1)).slice(0, 7);
const monthName = month => say(dayOf(month + '-01'), {month: 'long', ...(month.slice(0, 4) !== monthAtHome().slice(0, 4) && {year: 'numeric'})});
const raced = rule => rule && rule.counts !== 'none' ? rule : null;
const wayOf = rule => raced(rule) ? COUNTS[rule.counts]?.[0] || 'On' : 'Off';

/** The rule of this month and the one after it, if that is set already. */
function raceRules() {
  const now = monthAtHome();
  return {now, current: home.raceMonths.filter(rule => rule.from <= now).pop(), next: home.raceMonths.find(rule => rule.from > now)};
}

function raceLine() {
  const {current, next} = raceRules();
  return next ? `${wayOf(current)} · ${wayOf(next)} from ${say(dayOf(next.from + '-01'), {month: 'long'})}` : wayOf(current);
}

function showRace() {
  opener = 'race';
  const {now, current, next} = raceRules(), rule = raced(current) || raced(next), {people, riders} = home;
  // A month that is over keeps its rule. Only a home that has never raced may begin in the past.
  const first = home.raceMonths.some(({from}) => from < now) ? 0 : -11;
  const starts = [...new Set([...Array.from({length: 2 - first}, (_, i) => months(now, first + i)), next?.from || now])].sort();
  const start = picker(starts.map(month => [month, monthName(month) + (month === now ? ', this month' : '')]), raced(current) || !raced(next) ? now : next.from);

  const on = toggle('Monthly Race', 'Starts over on the 1st', !!rule);
  const counts = picker(Object.entries(COUNTS).map(([key, [name]]) => [key, name]), rule?.counts || 'distance'), how = hint('');
  const who = faces('Who races', 'checkbox', people.filter(({key}) => riders.includes(key)), home.racers || riders);
  const chosen = () => riders.length > 2 ? who.read() : riders;
  const weekly = toggle('Weekly Challenges', '', !!rule?.challenges), few = hint('It shows on the devices once two people may ride here.');
  const dollars = el('input', {value: rule?.dollars || '', inputmode: 'numeric', pattern: '[0-9]{1,6}', maxlength: 6, placeholder: 'None', autocomplete: 'off', title: 'Whole dollars'});
  const parts = new Map(people.filter(({key}) => riders.includes(key)).map(person => [person.key, el('input', {
    value: rule?.percent[person.key] || 100, inputmode: 'numeric', pattern: '100|[1-9][0-9]?', required: true, maxlength: 3, autocomplete: 'off', title: 'A whole number from 1 to 100'})]));
  const rows = [...parts].map(([key, input]) => el('label.level', {}, face(whole(personOf(key))), el('span.name', {}, personOf(key).name), el('span.unit', {}, input, '%')));
  const more = el('details', {open: !!rule && (rule.dollars > 0 || Object.keys(rule.percent).length > 0)}, el('summary', {}, 'Prize and Percentages', mark('next')),
    el('label.field', {}, el('span', {}, 'Prize in dollars'), dollars), hint('For the winner of each month, between you. A tie splits it.'),
    rows.length > 1 && [el('h3', {}, 'How much counts'), hint('Of everything somebody does. 90 makes it a little harder for them.'), rows]);
  const rules = el('div', {}, chooser('What counts', counts), how, riders.length > 2 && who.box, weekly.line), from = chooser('From', start), past = hint('');

  const settle = () => {
    const {length} = chosen();
    rules.hidden = more.hidden = !on.input.checked;
    from.hidden = rules.hidden && !rule;
    tell(how, COUNTS[counts.value][1]);
    tell(weekly.line.querySelector('.line'), 'Three a week for two, together and against each other.' + (BONUS[counts.value] || ''));
    weekly.line.hidden = length > 2;
    few.hidden = !on.input.checked || riders.length > 1;
    rows.forEach((row, i) => row.hidden = !chosen().includes([...parts.keys()][i]));
    const set = raced(current) && next && `${raced(next) ? wayOf(next) + ' is' : 'An end is'} set from ${monthName(next.from)}. Saving replaces that.`;
    tell(past, [first === 0 && 'Months that are over keep their result.', set].filter(Boolean).join(' '));
    past.hidden = from.hidden || !past.textContent;
  };
  const read = () => !on.input.checked ? {counts: null, start: start.value} : {
    counts: counts.value, start: start.value, challenges: weekly.input.checked && !weekly.line.hidden, dollars: +dollars.value || 0,
    percent: {...rule?.percent, ...Object.fromEntries([...parts].map(([key, input]) => [key, +input.value]))},
    riders: chosen().length === riders.length ? null : chosen()
  };
  settle();
  const form = filled('Save', read, async given => { if (await amend({action: 'race', ...given})) sheet.close(); },
    [on.line, rules, from, past, few, more]);
  form.addEventListener('change', settle, true);                                       // before the form looks whether something changed
  open(() => [el('h2', {}, 'Race'), form], {owner: true});
}

// ---- the class plan of a gym nearby

function showClub() {
  opener = 'plan';
  const {club} = home, name = field('Name', 'name', club?.name || '', {required: true}), url = field('Address', 'url', club?.url || '', webAddress('https://gym.example.org/classes'));
  const read = () => ({name: name.querySelector('input').value.trim(), url: url.querySelector('input').value.trim()});
  open(() => [el('h2', {}, 'Class Plan'), el('p.text', {}, 'The classes of a gym nearby, on everybody’s phone.'),
    filled('Save', read, async given => { if (await amend({action: 'club', ...given})) sheet.close(); }, [name, url]),
    club && el('div.buttons', {}, el('button.pill.danger', {onclick: event => run(event.target, async () => {
      if (await amend({action: 'club', name: null})) sheet.close();
    })}, 'Remove'))], {owner: true});
}

const webAddress = placeholder => ({placeholder, required: true, maxlength: 200, inputmode: 'url', autocapitalize: 'none', spellcheck: 'false'});

// ---- the coach

function showCoach() {
  opener = 'coach';
  const {coach} = home, name = field('Name', 'name', coach?.name || 'Coach', {required: true, maxlength: 24});
  const url = field('Address', 'url', coach?.url || 'http://127.0.0.1:8748/coach', webAddress('http://127.0.0.1:8748/coach'));
  const read = () => ({name: name.querySelector('input').value.trim(), url: url.querySelector('input').value.trim()});
  const connect = body => amendAndTell({action: 'coach', ...body}, ({coachKey}) => coachKey ? showKey(`Key for ${home.coach.name}`, coachKey,
    'Save it on the coach’s computer as ~/.config/workout-mcp/token and start the coach again.') : sheet.close());
  const form = filled(coach ? 'Save' : 'Connect', read, connect, [name, url, coach && hint('Another address gets a new key.')], !coach);
  if (!coach) {
    return open(() => [el('h2', {}, 'AI Coach'), el('p.text', {}, 'It reads everybody’s workouts and plans their Daily Lift, with the AI model you choose. docs/COACH.md says how to run one.'), form], {owner: true});
  }
  const state = el('span.line', {}, 'Checking…');
  const check = async () => {
    state.className = 'line';
    tell(state, 'Checking…');
    const found = await ask('/v1/home', 'POST', {action: 'check coach'}).then(answer => answer.coach, problem => ({text: problem.message}));
    tell(state, found.text);
    state.className = found.ok ? 'line up' : 'line warn';
  };
  open(() => [el('h2', {}, coach.name), el('p.state', {role: 'status'}, state), form, el('div.buttons.row', {},
    el('button.pill', {onclick: check}, 'Check Again'),
    el('button.pill', {onclick: () => question(`Make a new key for ${coach.name}?`, 'The old one stops working at once.', 'New Key', () => connect({url: coach.url, newKey: true}), showCoach)}, 'New Key')),
  el('div.buttons', {}, el('button.pill.danger', {onclick: () => question(`Disconnect ${coach.name}?`, 'The phones stop showing it. What it has written stays on its computer.', 'Disconnect', async () => {
    if (await amend({action: 'coach', url: null})) sheet.close();
  }, showCoach)}, 'Disconnect'))], {owner: true});
  check();
}
