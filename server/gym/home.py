"""The numbers of the home page and of the phones: weeks, days, trend, lifts and new bests."""
import datetime as dt

from .history import WEEK, amount

WEEKS, TREND, RECENT = 12, 26, 5
NEWEST, LATELY = 10, 4                   # for the week over all machines: lifts, and the weeks that say what somebody uses most
MIX_DAYS, LIFT_DAYS, BEST_DAYS = 90, 180, 60
LIFTS, SERIES, LEAST = 4, 20, 3
DAY = dt.timedelta(days=1)


def _area(top):
    text = top['targetArea'] if isinstance(top['targetArea'], str) and top['targetArea'].strip() else top['workoutType']
    return str(text or 'Other').strip().replace('_', ' ').capitalize()


def _sum(entries, key):
    return sum(amount(entry.top, key) for entry in entries)


def _tidy(weight):
    return round(weight) if abs(weight - round(weight)) < .05 else round(weight, 1)


def _tops(past, zone, today):
    """{movement id: (name, [(day, heaviest set of the day's workout)], the oldest first)}"""
    found = {}
    for ident, entries in past.by_movement.items():
        points = [(entry.at.astimezone(zone).date(), entry.moves[ident]['top']) for entry in reversed(entries)
                  if entry.moves[ident]['top']]
        points = [point for point in points if point[0] <= today]
        if points:
            found[ident] = entries[0].moves[ident]['name'], points
    return found


def _lifts(tops, today):
    """The lifts done most often in the last half year."""
    rows = []
    for ident, (name, points) in tops.items():
        times = sum(day > today - LIFT_DAYS * DAY for day, _ in points)
        if times >= LEAST:
            series = [_tidy(top) for _, top in points[-SERIES:]]
            rows.append(((-times, -points[-1][0].toordinal(), name), {
                'movementId': ident, 'name': name, 'current': series[-1], 'best': _tidy(max(top for _, top in points)),
                'sessions': times, 'series': series}))
    return [row for _, row in sorted(rows, key=lambda each: each[0])[:LIFTS]]


def _bests(tops, today):
    """Movements that were never as heavy before the last two months."""
    rows, since = [], today - BEST_DAYS * DAY
    for ident, (name, points) in tops.items():
        before, after = [top for day, top in points if day <= since], [(top, day) for day, top in points if day > since]
        if before and after and max(after)[0] > max(before):
            top, day = max(after)
            rows.append({'movementId': ident, 'name': name, 'before': _tidy(max(before)), 'after': _tidy(top),
                         'gain': _tidy(top - max(before)), 'date': day.isoformat()})
    rows.sort(key=lambda row: (-row['gain'], row['name']))
    return {'days': BEST_DAYS, 'count': len(rows), 'items': rows[:LIFTS]}


def _best_history(past, zone, today):
    """One baseline and up to 30 daily highs per lift, in pounds per arm.

    The trainer can compare either window, including workouts still on the device.
    Keep older baselines even for movements last seen more than a month ago.
    """
    rows, start = [], today - 29 * DAY
    for ident, entries in past.by_movement.items():
        before, daily = 0, {}
        for entry in entries:
            weight = entry.moves[ident]['working']
            if not weight:
                continue
            day = entry.at.astimezone(zone).date()
            if day < start:
                before = max(before, weight)
            elif day <= today:
                daily[day] = max(daily.get(day, 0), weight)
        if before or daily:
            rows.append({'movementId': ident, 'name': entries[0].moves[ident]['name'], 'before': _tidy(before),
                         'points': [[day.isoformat(), _tidy(weight)] for day, weight in sorted(daily.items())]})
    return rows


def _mix(days, today):
    """What was trained in the last three months. More than five kinds: the small ones together."""
    kinds = {}
    for day, entry in days:
        if day > today - MIX_DAYS * DAY:
            kinds.setdefault(_area(entry.top), []).append(entry)
    rows = sorted(kinds.items(), key=lambda row: (-len(row[1]), row[0]))
    if len(rows) > 5:
        rows = rows[:4] + [('Other', [entry for _, some in rows[4:] for entry in some])]
    return [{'label': label, 'workouts': len(some), 'volume': int(_sum(some, 'totalVolume'))} for label, some in rows]


def dashboard(past, zone, now):
    today = now.astimezone(zone).date()
    monday, by_week = today - today.weekday() * DAY, past.weeks(zone)
    days = [(entry.at.astimezone(zone).date(), entry) for entry in past.entries]
    trend = []
    for back in reversed(range(TREND)):
        some = by_week.get(monday - back * WEEK, [])
        tension = _sum(some, 'timeUnderTension')
        trend.append({'start': (monday - back * WEEK).isoformat(), 'volume': int(_sum(some, 'totalVolume')),
                      'workouts': len(some), 'power': round(_sum(some, 'totalWork') / tension) if tension else 0})
    weeks = [dict(start=week['start'], volume=week['volume'], workouts=week['workouts'], minutes=round(
        _sum(by_week.get(dt.date.fromisoformat(week['start']), []), 'duration') / 60)) for week in trend[-WEEKS:]]
    by_day = {}
    for day, entry in days:
        by_day.setdefault(day, []).append(entry)
    first = monday - (TREND - 1) * WEEK
    grid = [{'date': day.isoformat(), 'volume': int(_sum(by_day.get(day, ()), 'totalVolume')),
             'workouts': len(by_day.get(day, ())), 'minutes': round(_sum(by_day.get(day, ()), 'duration') / 60), 'future': day > today}
            for day in (first + n * DAY for n in range(TREND * 7))]
    tops = _tops(past, zone, today)
    return {
        'weeks': weeks, 'days': grid, 'mix': _mix(days, today), 'trend': trend, 'lifts': _lifts(tops, today),
        'bests': _bests(tops, today), 'bestHistory': _best_history(past, zone, today),
        'recent': [{'id': entry.id, 'at': entry.at.astimezone(zone).isoformat(timespec='seconds'),
                    'name': entry.top['name'] or 'Workout', 'date': day.isoformat(),
                    'minutes': round(amount(entry.top, 'duration') / 60), 'volume': int(amount(entry.top, 'totalVolume')),
                    'reps': int(amount(entry.top, 'totalReps')), 'area': _area(entry.top)} for day, entry in days[:RECENT]],
        'summary': {
            'thisWeekVolume': weeks[-1]['volume'], 'lastWeekVolume': weeks[-2]['volume'],
            'bestWeekVolume': max(week['volume'] for week in weeks),
            'avgWorkoutsPerWeek': round(sum(week['workouts'] for week in weeks) / WEEKS, 1),
            'activeDays30': sum(today - 30 * DAY < day <= today for day in by_day), 'totalWorkouts': len(past.entries),
            'totalVolume': int(_sum(past.entries, 'totalVolume')),
            'avgWeekVolume12': round(sum(week['volume'] for week in weeks) / WEEKS)}}


def lifts(past, zone, now):
    """What the week over all machines needs to know of the lifts (my_gym/week.py)."""
    today = now.astimezone(zone).date()
    monday, by_week, by_day = today - today.weekday() * DAY, past.weeks(zone), {}
    for entry in past.entries:
        by_day.setdefault(entry.at.astimezone(zone).date(), []).append(entry)
    def minutes(some):
        return round(_sum(some, 'duration') / 60)
    return {
        'days': [{'date': day.isoformat(), 'minutes': minutes(by_day[day])} for day in sorted(by_day) if monday - 52 * DAY < day <= today],
        'weeks': [{'start': start.isoformat(), 'workouts': len(some), 'minutes': minutes(some), 'volume': int(_sum(some, 'totalVolume'))}
                  for start in (monday - back * WEEK for back in reversed(range(LATELY))) for some in [by_week.get(start, [])]],
        'recent': [{'id': entry.id, 'at': entry.at.astimezone(zone).isoformat(timespec='seconds'),
                    'date': entry.at.astimezone(zone).date().isoformat(), 'name': entry.top['name'] or 'Workout',
                    'minutes': round(amount(entry.top, 'duration') / 60), 'volume': int(amount(entry.top, 'totalVolume'))}
                   for entry in past.entries if entry.at <= now][:NEWEST],
        'earlierWeeks': sorted(start.isoformat() for start in by_week if start <= monday)}
