"""The week of one person over all machines, Monday to Sunday in the time zone of this home. Nothing here asks or keeps anything.

Words and numbers are ready made, so that a new machine needs no new app.
"""
import datetime as dt

SHOW = {'minutes': lambda n, m: f'{n} min',
        'pounds': lambda n, m: f"{m['volumeLb']:,.0f} lb" if m.get('volumeLb') else '',
        'miles': lambda n, m: f"{m['distanceMeters'] / 1609.344:.1f} mi" if m.get('distanceMeters') else '',
        'meters': lambda n, m: f"{m['distanceMeters']:,.0f} m" if m.get('distanceMeters') else '',
        'watts': lambda n, m: f"{m['workJoules'] / m['measuredMs'] * 1000:.0f} W" if m.get('workJoules') and m.get('measuredMs') else '',
        'strokes': lambda n, m: f"{m['averageCadence']:.0f} spm" if m.get('averageCadence') else '',
        'climb': lambda n, m: f"{m['climbMeters'] * 3.28084:,.0f} ft" if m.get('climbMeters') else ''}
SUMS = ('volumeLb', 'distanceMeters', 'workJoules', 'calories', 'climbMeters')
DAY = dt.timedelta(days=1)
NEWEST = 10


def mins(ms):
    return int(ms / 60000 + .5)             # as on the bike and the phone: add first, then round half up


def short(value):
    if value < 10000:
        return f'{value:,}'
    scale = 1000
    for suffix in ('K', 'M', 'B', 'T'):
        if value < scale * 999.95:
            return f'{value / scale:.1f}'.removesuffix('.0') + suffix
        scale *= 1000
    return f'{value:.1e}'


def when(day, today):
    ago = (today - day).days
    if ago < 7:
        return 'today' if ago < 1 else 'yesterday' if ago == 1 else f'on {day:%A}'
    return f'on {day:%b} {day.day}' + (f', {day.year}' if ago > 300 else '')


def monday(day):
    return day - day.weekday() * DAY


def first(now):
    """The Monday of the first of the last four weeks: they say which machines somebody uses most."""
    return monday(now.date()) - 21 * DAY


def moment(row, zone):
    """When a lift began."""
    return dt.datetime.fromisoformat(row['at']).astimezone(zone)


def week(sessions, ended, lifts, kinds, here, goals, now):
    """sessions: the kept ones since `first` and the ten newest, with id, kind, title, ended (ms), durationMs and metrics.
    ended: when each one ended, however long ago. lifts: what the trainer’s server keeps (gym/home.py: lifts), None when nobody knows; they are read where
    they live and never copied. here: the kinds of the machines at home, oldest first. goals: {kind: minutes a week}."""
    zone, this = now.tzinfo, monday(now.date())
    since = first(now)
    others = {'tonal'} if lifts else set()
    days = {this + n * DAY: [set(), 0] for n in range(7)}
    totals, used, recent = {}, {}, []

    def local(ms):
        return dt.datetime.fromtimestamp(ms / 1000, zone)

    def look(kind):
        return kinds.get(kind, kinds['other'])

    def count(kind, n, ms, metrics):
        total = totals.setdefault(kind, [0, 0, {}])
        total[0] += n
        total[1] += ms
        for name in SUMS:
            if metrics.get(name):
                total[2][name] = total[2].get(name, 0) + metrics[name]

    def mark(day, kind, ms):
        if day in days:
            days[day][0].add(kind)
            days[day][1] += ms

    def line(at, kind, ident, title, ms, metrics):
        stamp = at.timestamp()
        if len(recent) == NEWEST and stamp <= recent[-1][0]:
            return
        facts = [SHOW[name](mins(ms), metrics) for name in look(kind)['facts']]
        recent.append((stamp, {'kind': kind, 'id': ident, 'title': title, 'at': at.isoformat(timespec='seconds'), 'minutes': mins(ms),
                               'facts': [fact for fact in facts if fact]}))
        recent.sort(key=lambda row: row[0], reverse=True)
        del recent[NEWEST:]

    active = {local(ms).date() for ms in ended}
    for row in sessions:
        others.add(row['kind'])
        at, ms = local(row['ended']), row['durationMs']
        mark(at.date(), row['kind'], ms)
        if at.date() in days:
            count(row['kind'], 1, ms, row['metrics'])
        if at.date() >= since:
            used[row['kind']] = used.get(row['kind'], 0) + ms
        line(at, row['kind'], row['id'], row['title'], ms, row['metrics'])
    if lifts:
        for row in lifts['days']:
            active.add(dt.date.fromisoformat(row['date']))
            mark(dt.date.fromisoformat(row['date']), 'tonal', row['minutes'] * 60000)
        for row in lifts['weeks']:
            if row['start'] == this.isoformat() and row['workouts']:
                count('tonal', row['workouts'], row['minutes'] * 60000, {'volumeLb': row['volume']})
            if row['start'] >= since.isoformat():
                used['tonal'] = used.get('tonal', 0) + row['minutes'] * 60000
        for row in lifts['recent']:
            line(moment(row, zone), 'tonal', row['id'], row['name'], row['minutes'] * 60000, {'volumeLb': row['volume']})

    weeks, back, streak = {monday(day) for day in active}, this, 0
    if lifts:
        weeks.update(dt.date.fromisoformat(day) for day in lifts['earlierWeeks'])
    if back not in weeks:
        back -= 7 * DAY                     # this one can still get its first workout
    while back in weeks:
        streak, back = streak + 1, back - 7 * DAY

    def out(kind):
        n, ms, metrics = totals.get(kind, (0, 0, {}))
        return {'kind': kind, 'sessions': n, 'minutes': mins(ms), 'metrics': {name: round(sum_) for name, sum_ in metrics.items()},
                **({'goalMinutes': goals[kind]} if kind in here and goals.get(kind) else {})}

    order = list(dict.fromkeys([*here, *(kind for kind in kinds if kind in others), *sorted(others)]))
    most = sorted((kind for kind in order if kind in here or used.get(kind)), key=lambda kind: -used.get(kind, 0))[:2]
    figures = []
    for kind in sorted(most, key=order.index):
        metric, word = look(kind)['week']
        found = out(kind)
        value = found['minutes'] if metric == 'minutes' else found['metrics'].get(metric, 0)
        unknown = kind == 'tonal' and lifts is None
        figures.append({'value': value, 'text': '—' if unknown else short(value), 'word': word, 'kind': kind})
    n = sum(bool(found) for found, _ in days.values())
    figures.append({'value': n, 'text': str(n), 'word': 'active day' if n == 1 else 'active days'})
    each = [found for found in map(out, order) if found['sessions'] or 'goalMinutes' in found]
    return {'version': 1,
            'total': {'sessions': sum(row['sessions'] for row in each), 'minutes': mins(sum(ms for _, ms, _ in totals.values())),
                      'activeDays': n, 'streakWeeks': streak},
            'figures': figures, 'kinds': each, 'marks': {kind: look(kind)['mark'] for kind in order},
            'days': [{'date': day.isoformat(), 'kinds': sorted(found, key=order.index), 'minutes': mins(ms)}
                     for day, (found, ms) in days.items()],
            'recent': [row for _, row in recent]}
