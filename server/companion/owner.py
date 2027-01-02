"""What whoever looks after this home may change: its people, who has access, the watches, the race, the coach. The page shows it
(/gym/), the commands (manage_gym.py) do the same."""
import sqlite3

from my_gym import race
from my_gym.machines import KINDS
from my_gym.tables import note

from .companion_api import ApiError
from .household import text
from .installation import https_address, phone_code


def answer(home, method, body):
    """(status, answer) of `/v1/home`. A new key is in this one answer and nowhere else."""
    if method == 'GET':
        return 200, state(home)
    try:
        if not isinstance(body, dict) or not isinstance(body.get('action'), str):
            raise ValueError('Send one action')
        found = apply(home, body)
    except ApiError:
        raise
    except (KeyError, TypeError, sqlite3.InterfaceError, sqlite3.ProgrammingError):
        raise ApiError(400, 'Check the fields and try again') from None
    except ValueError as error:
        raise ApiError(400, str(error)) from None
    return 200, dict(found, state=state(home))


def state(home):
    """The home as its page needs it: also whoever could race but was left out (`racers` are the chosen ones, null for all), and
    the rules of every month, those of a race that is over or yet to begin too."""
    found = home.status()
    with home.connect() as db:
        chosen, months, able = note(db, 'racers'), race.rules(db), set(race.riders(db, list(home.people())))
        if chosen is not None:
            bikes = [row['people'] for row in found['machines'] if row['connected'] and KINDS.get(row['kind'], {}).get('mark') == 'ride']
            able |= {row['key'] for row in found['people'] if any(people is None or row['key'] in people for people in bikes)}
    return {**found, 'riders': [row['key'] for row in found['people'] if row['key'] in able], 'racers': chosen, 'raceMonths': months}


def _people(value, field):
    result = value.get(field, [])
    if not isinstance(result, list) or len(result) > 32 or not all(isinstance(key, str) for key in result):
        raise ValueError('Choose people from this household')
    return result


def _flag(value, field):
    if type(value.get(field, False)) is not bool:
        raise ValueError('Choose how much access to allow')
    return value.get(field, False)


def _keep_past_months(home, start):
    """What was won stays won: a rule for a month that is over is taken only while no such month has one."""
    now = home.gym.month()
    with home.connect() as db:
        first = next(iter(race.rules(db)), None)
    if isinstance(start, str) and start < now and first and first['from'] < now:
        raise ValueError('Months that are over keep their rule')


def club(name, url):
    return (text(name, 40), https_address(url)) if name else (None, None)


def apply(home, request):
    action = request['action']
    if action == 'add':
        return {'person': home.add(request['name'], request.get('color'))}
    if action == 'edit':
        home.edit(request['person'], request['name'], request.get('color'))
    elif action in ('phone', 'login'):
        login = request.get('login') if action == 'login' else None
        if action == 'login' and not login:
            raise ValueError('Enter the Tailscale login')
        token = home.grant(request['owner'], read=_people(request, 'read'), write=_people(request, 'write'),
                           read_only=_flag(request, 'readOnly'), label=request.get('label'), login=login, whole_home=_flag(request, 'wholeHome'))
        return {'token': token, 'scan': phone_code(home.network['url'], token)} if token else {}
    elif action == 'permissions':
        home.permissions(request['id'], read=_people(request, 'read'), write=_people(request, 'write'),
                         whole_home=_flag(request, 'wholeHome') if 'wholeHome' in request else None)
    elif action == 'revoke':
        home.revoke(request['id'])
    elif action == 'who':
        home.gym.limit(request['machine'], None if request['people'] is None else _people(request, 'people'))
    elif action == 'slots':
        bike, tonal = request['bike'], request['tonal']
        if not isinstance(bike, list) or not isinstance(tonal, list):
            raise ValueError('Check the Watch assignments')
        home.set_slots(bike=bike, tonal=tonal)
    elif action == 'race':
        _keep_past_months(home, request.get('start'))
        home.gym.race(request['counts'], request.get('challenges', False), request.get('dollars', 0), request.get('percent'),
                      request.get('riders'), request.get('start'))
    elif action == 'club':
        home.gym.club(*club(request.get('name'), request.get('url')))
    elif action == 'coach':
        if request['url'] is None:
            home.coach.disconnect()
        else:
            key = home.coach.connect(request['url'], request.get('name'), request.get('newKey') is True)
            return {'coachKey': key} if key else {}
    elif action == 'check coach':
        return {'coach': home.coach.look()}
    else:
        raise ValueError('Unknown action')
    return {}
