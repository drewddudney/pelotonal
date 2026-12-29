"""Dates and times: tolerant ISO-8601 parsing (Python 3.9 safe), time zones, local days and weeks."""
import datetime as dt
import re

try:
    from zoneinfo import ZoneInfo
except ImportError:  # pragma: no cover
    ZoneInfo = None

_INSTANT = re.compile(
    r'^(\d{4})-(\d{2})-(\d{2})'
    r'(?:[Tt ](\d{2}):(\d{2})(?::(\d{2})(?:[.,](\d{1,9}))?)?)?'
    r'\s*([Zz]|[+-]\d{2}(?::?\d{2})?)?$')
_DAY = re.compile(r'^(\d{4})-(\d{2})-(\d{2})$')


def parse_instant(text):
    """ISO-8601 date or date-time -> aware datetime (no offset means UTC). None when unreadable."""
    if not isinstance(text, str):
        return None
    m = _INSTANT.match(text.strip())
    if not m:
        return None
    year, month, day, hour, minute, second, fraction, offset = m.groups()
    try:
        micro = int((fraction or '0')[:6].ljust(6, '0'))
        tz = dt.timezone.utc
        if offset and offset not in ('Z', 'z'):
            sign = -1 if offset[0] == '-' else 1
            digits = offset[1:].replace(':', '')
            hours, minutes = int(digits[:2]), int(digits[2:4] or 0)
            tz = dt.timezone(sign * dt.timedelta(hours=hours, minutes=minutes))
        return dt.datetime(int(year), int(month), int(day), int(hour or 0), int(minute or 0), int(second or 0),
                           micro, tzinfo=tz)
    except ValueError:
        return None


def parse_day(text):
    """'YYYY-MM-DD' -> date; raises ValueError with a readable message."""
    m = _DAY.match(text.strip()) if isinstance(text, str) else None
    if not m:
        raise ValueError('dates are written YYYY-MM-DD')
    try:
        return dt.date(int(m.group(1)), int(m.group(2)), int(m.group(3)))
    except ValueError:
        raise ValueError('%s is not a real calendar date' % text.strip())


def zone_named(name):
    """tzinfo for an IANA name, or None when unknown."""
    if not name or ZoneInfo is None:
        return None
    try:
        return ZoneInfo(name)
    except Exception:
        return None


def system_zone():
    return dt.datetime.now().astimezone().tzinfo


def local_day(instant, zone):
    """Calendar day of an aware datetime in `zone`."""
    return instant.astimezone(zone).date()


def day_of(text, zone):
    """Local calendar day of a date or date-time text. A plain 'YYYY-MM-DD' is already a calendar day and is kept
    as it is; a date-time is converted to `zone`. None when unreadable."""
    if not isinstance(text, str):
        return None
    try:
        return parse_day(text)
    except ValueError:
        pass
    instant = parse_instant(text)
    return local_day(instant, zone) if instant is not None else None


def today_in(zone):
    return dt.datetime.now(zone).date()


def iso_day(day):
    return day.isoformat() if day is not None else None


def clock(instant, zone):
    """'HH:MM' local time of an aware datetime."""
    return instant.astimezone(zone).strftime('%H:%M')


def week_start(day):
    """Monday of the week that holds `day`."""
    return day - dt.timedelta(days=day.weekday())
