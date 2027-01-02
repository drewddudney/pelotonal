#!/usr/bin/env python3
"""Household administration. Run on the computer holding the private data folder."""
import needs  # noqa: F401 - first: it stops an old Python with words instead of a traceback

import argparse
import json
import os
from pathlib import Path
import sqlite3
import sys

from companion import dashboard, installation, owner
from companion.household import local_household
from gym import friends as gym_friends, qr
from gym.bring import Bring
from gym.serve import Gym
from gym.updates import NOWHERE, Busy, Updates
from my_gym import door
from my_gym.machines import KINDS, can_add
from my_gym.race import COUNTS

PLACES = {None: '-', 0: 'first', 1: 'second'}          # who a machine wakes the watch of


def overview(home):
    state = home.status()
    print('\nPelotonal   ' + (state['url'] or ('No access for phones' if state['mode'] == 'none' else 'Local only')))
    print('Trainer configured' if state['trainer'] else 'No trainer configured')
    if state['race']:
        print('Monthly race by', state['race']['counts'] + (', with weekly challenges' if state['race']['challenges'] else ''))
    if state['coach']:
        print('AI coach', state['coach']['name'], 'at', state['coach']['url'])
    print('\nPeople')
    names = {p['key']: p['name'] for p in state['people']}
    for p in state['people']:
        bike, trainer = PLACES[p['bikeSlot']], PLACES[p['tonalSlot']]
        print(f"  {p['name']:<24}  Bike {bike} · Trainer {trainer}  {p['key']}")
    print('\nMachines')
    for row in state['machines']:
        waits = state['pairing'] and state['pairing']['machine'] == row['id']
        word = 'waiting for its code' if waits else 'connected' if row['connected'] or not row['code'] else 'not connected'
        print(f"  {row['id']}  {row['name']}   {word}" + (
            '   only ' + ', '.join(names.get(key, 'Removed') for key in row['people']) if row['people'] else ''))
    if not state['machines']:
        print('  None yet.')
    print('\nAccess')
    for grant in state['access']:
        permissions = ', '.join(f"{names.get(key, 'Removed')} ({'edit' if key in grant['writes'] else 'view'})"
                                for key in grant['reads'])
        print(f"  {grant['id']}  {grant['kind']}  {grant['login'] or grant['name']}   {permissions}")
    if not state['access']:
        print('  No devices or accounts have access yet.')


def show_phone_code(home, token):
    """For whoever sits at the terminal. A program that reads the key gets the key alone."""
    if not home.network['url']:
        print('\nPhones cannot reach this home yet. Give it an address with  manage_gym.py --data %s network --tailscale' % home.data)
        return
    print('\nAddress', home.network['url'])
    try:
        print('\nOr scan this in the app, under Connect Your Gym. It holds the key: show it to nobody else.\n')
        print(qr.printed(installation.phone_link(home.network['url'], token)))
    except ValueError:
        print('The address is too long for a code. Type it, and paste the key.')


def look_for_updates(updates, what, repository):
    if repository is not None and what != 'on':
        raise ValueError('--repository belongs to "updates on"')
    if what != 'check':
        updates.turn(what == 'on', repository)
        if what == 'off':
            print('Updates are off. This computer does not contact GitHub.')
            return
        if not updates.settings()['repository']:
            updates.turn(False)
            raise ValueError(NOWHERE)
        print('Updates are on. Once a day the server asks github.com/%s for a new version of the trainer app and downloads it.\n'
              'GitHub sees the internet address of this home, as with every download, and nothing about your household.\n'
              'Nothing is installed until somebody taps Install on the trainer. Look now: updates check'
              % updates.settings()['repository'])
        return
    if not updates.settings()['on']:
        raise ValueError('Updates are off. Turn them on with: updates on')
    try:
        updates.look()
    except Busy:
        raise ValueError('The server is looking at this moment. Try again in a minute.') from None
    found = updates.status()
    if found['why']:
        raise ValueError(found['why'])
    print({'none': 'There is no ready-made version yet.',
           'ready': 'Version %s of the trainer app is ready here. Install it on the trainer: Controls, Update.',
           'server-too-old': 'Version %s of the trainer app needs a newer server. Update this server first.'}[found['state']]
          % (() if found['state'] == 'none' else found['version']))


def bring(data, path):
    found = Bring(Gym(data)).file(path)
    print('New here: ' + (', '.join('%d %s' % (many, kind) for kind, many in found.items() if kind) or 'nothing') + '.',
          'Here already: %d.' % found[None], 'Restart the server.')


def choose_relays(data, urls, usual):
    if urls or usual:
        gym_friends.choose_relays(data, urls or ())
    found = gym_friends.relays_of(data)
    print('Friends are off until a person turns them on for themselves, on the trainer or the phone.\n'
          'Posts go over these relays, small public servers. Whoever knows how can read them there:')
    print('\n'.join('  ' + url for url in found) or '  none: friends.json cannot be read')


def choose_coach(home, args):
    if args.address == 'off':
        home.coach.disconnect()
        print('No AI coach. The phones stop showing it.')
        return
    if args.address or args.name or args.new_key:
        current = home.coach.current()
        if not (args.address or current):
            raise ValueError('Give the address of the coach first')
        key = home.coach.connect(args.address or current['url'], args.name, args.new_key)
        if key:
            print('Save this key where the coach looks for it (docs/COACH.md) and restart the coach. It is shown once:')
            print(key)
            return
    if not home.coach.current():
        print('No AI coach is connected.')
        return
    print(home.coach.look()['text'])


def add_machine(home, kind, name, people):
    """Its first code, None for a machine without one. people: None for everybody."""
    made = home.gym.machines.add(kind, name)
    if people:
        home.gym.limit(made.machine, people)
    return made.code


def machine(home, args):
    chosen = args.person and list(map(home.resolve, args.person))
    if args.what in ('add', 'code'):
        home.needs_phone_access()
    if args.what == 'add':
        return tell_code(home, add_machine(home, args.which, args.name, chosen))
    here = [row for row in home.status()['machines'] if args.which == row['id'] or args.which.casefold() == row['name'].casefold()]
    if len(here) != 1:
        raise ValueError('Name one machine of the overview by its id or its name')
    ident = here[0]['id']
    if args.what == 'code':
        tell_code(home, home.gym.machines.code(ident).code)
    elif args.what == 'people':
        home.gym.limit(ident, chosen)
        print('Saved.')
    elif args.what == 'name':
        home.gym.machines.edit(ident, args.name)
        print('Saved.')
    else:
        home.gym.machines.remove(ident)
        print('Removed. Its workouts stay.')


def tell_code(home, code):
    if not code:
        print('Added.')
        return
    print(code)
    here = home.door_address()
    if here.get('address'):
        print('Type it on the machine within ten minutes. Address:', here['address'])
    if here.get('check'):
        print('The machine shows this check number first:', here['check'])


def open_door(home, args):
    if args.address == 'off':
        installation.set_door(home.data, None)
        print('Restart the server. Machines then need the address of the phones.')
        return
    chosen = door.settings(args.address, args.port, args.cert, args.key)
    if not args.cert:
        door.certificate(home.folder / 'door')
    installation.set_door(home.data, chosen)
    said = door.says(chosen, home.folder / 'door')
    print('Restart the server. Machines then connect to', said['address'])
    print('Check number:', said.get('check'))


def percentages(home, given):
    out = {}
    for each in given:
        name, _, number = each.rpartition('=')
        if not number.isdecimal():
            raise ValueError('Write a percentage as NAME=90')
        out[home.resolve(name)] = int(number)
    return out


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data', required=True, type=Path)
    commands = parser.add_subparsers(dest='action')
    page = commands.add_parser('dashboard', help='open the page of this home in a browser, with the right to change everything')
    page.add_argument('--port', type=installation.port, default=0, help='fixed loopback port for SSH forwarding')
    commands.add_parser('trainer', help='attach the first trainer while the server is stopped').add_argument('serial')
    network = commands.add_parser('network', help='replace the mobile network settings and keep access grants')
    installation.options(network)
    state = commands.add_parser('status', help='show people and active access')
    state.add_argument('--json', action='store_true')
    add = commands.add_parser('add', help='create a new empty trainer profile')
    add.add_argument('name')
    add.add_argument('--color', help='profile colour as #RRGGBB')
    edit = commands.add_parser('edit', help='edit a profile without changing its identity or access')
    edit.add_argument('person')
    edit.add_argument('name')
    edit.add_argument('--color')
    for kind, hint in [('phone', 'issue one phone token'), ('login', 'allow a Tailscale login')]:
        grant = commands.add_parser(kind, help=hint)
        grant.add_argument('owner', help='profile name or key')
        if kind == 'login':
            grant.add_argument('login', help='exact Tailscale login')
        grant.add_argument('--name', help='device label for the access list')
        grant.add_argument('--read', action='append', default=[], help='allow viewing another person (repeatable)')
        grant.add_argument('--write', action='append', default=[], help='allow editing another person (repeatable)')
        grant.add_argument('--read-only', action='store_true', help='disable edits even for the owner')
        grant.add_argument('--whole-home', action='store_true', help='may also change the settings of this home')
    commands.add_parser('revoke', help='disable a credential immediately').add_argument('id')
    access = commands.add_parser('permissions', help='replace the full list, including the owner')
    access.add_argument('id')
    access.add_argument('--read', action='append', default=[], help='view a profile, or allow a bike rider')
    access.add_argument('--write', action='append', default=[], help='view and edit a profile')
    commands.add_parser('cancel-pairing', help='cancel the open code of a machine')
    slots = commands.add_parser('slots', help='assign Watch slots by profile name or key, - for unassigned')
    for place in ('bike', 'trainer'):
        slots.add_argument('--' + place, nargs=2, metavar=('FIRST', 'SECOND'))
    machines = commands.add_parser('machine', help='add a machine, show a new code for one, say who uses it, or remove one')
    machines.add_argument('what', choices=('add', 'code', 'name', 'people', 'remove'))
    machines.add_argument('which', help='for add: %s; else its id or name' % ', '.join(k for k in KINDS if can_add(KINDS[k])))
    machines.add_argument('--name', help='what it is called here')
    machines.add_argument('--person', action='append', help='only this person may use it (repeatable; default everybody)')
    opened = commands.add_parser('door', help='let machines in the home network connect without Tailscale or a domain')
    opened.add_argument('address', help='the address of this computer at home, such as 192.168.1.20, or off')
    opened.add_argument('--port', type=installation.port, default=8752)
    opened.add_argument('--cert', type=Path, help='a certificate of your own instead of the one this server makes')
    opened.add_argument('--key', type=Path)
    plan = commands.add_parser('club', help='the class plan of a gym nearby, shown on the phones')
    plan.add_argument('name', help='its name, or off')
    plan.add_argument('url', nargs='?')
    bike = commands.add_parser('bike', help='add a bike and show its code, valid for ten minutes')
    bike.add_argument('name', help='device label')
    allowed = bike.add_mutually_exclusive_group(required=True)
    allowed.add_argument('--person', action='append', help='one allowed rider (repeatable)')
    allowed.add_argument('--all', action='store_true', help='include everyone currently in this household')
    updates = commands.add_parser('updates', help='look on GitHub once a day for a new version of the trainer app, or stop that')
    updates.add_argument('what', choices=('on', 'off', 'check'))
    updates.add_argument('--repository', help='owner/name of a fork that makes its own releases; empty = the one of release.json')
    if gym_friends.ON:
        relays = commands.add_parser('friends', help='show or choose the relays over which people share workouts with friends')
        choice = relays.add_mutually_exclusive_group()
        choice.add_argument('--relay', action='append', default=[], help='wss://… of a relay to use instead of the usual ones (repeatable)')
        choice.add_argument('--usual', action='store_true', help='use the usual relays again')
    coach = commands.add_parser('coach', help='connect the AI coach your household runs, check it, or disconnect it')
    coach.add_argument('address', nargs='?', help='such as http://127.0.0.1:8748/coach; "off" disconnects it; nothing checks it')
    coach.add_argument('--name', help='what the app calls it (default Coach)')
    coach.add_argument('--new-key', action='store_true', help='replace the key the coach has')
    race = commands.add_parser('race', help='a monthly race between the riders of the bike, off until you turn it on')
    race.add_argument('counts', choices=('off', *COUNTS), help='what the race goes by, or off')
    race.add_argument('--challenges', action='store_true', help='also draw three weekly challenges for two riders')
    race.add_argument('--challenges-from', metavar='YYYY-MM-DD', help='the Monday the first challenges began, if not with the month')
    race.add_argument('--dollars', type=int, default=0, help='what the winner of a month gets, between you')
    race.add_argument('--percent', action='append', default=[], metavar='NAME=N', help='how much of a rider’s score counts (default 100)')
    race.add_argument('--rider', action='append', help='who races (repeatable; default everybody who rides)')
    race.add_argument('--from', dest='start', metavar='YYYY-MM', help='the first month of this rule (default this month)')
    brought = commands.add_parser('bring', help='take in earlier workouts, own workouts, movements and profiles from a file')
    brought.add_argument('file', type=Path, help='one JSON object per line, also as .gz (docs/HOUSEHOLD.md)')
    args = parser.parse_args()
    try:
        home = local_household(args.data)
        if args.action == 'dashboard':
            dashboard.serve(home, args.port)
        elif args.action == 'network':
            if not (args.url or args.tailscale or args.existing_serve or args.bind or args.key or args.cert or args.https_port):
                parser.error('Choose --url or --tailscale to configure access')
            print('Restart the server to use', installation.reconfigure(home.data, args))
        elif args.action == 'trainer':
            installation.connect_trainer(home.data, args.serial)
            print('Start the server to accept recordings from this trainer.')
        elif args.action == 'add':
            print(home.add(args.name, args.color))
        elif args.action == 'edit':
            home.edit(args.person, args.name, args.color)
            print('Profile updated.')
        elif args.action in ('phone', 'login'):
            token = home.grant(args.owner, read=args.read, write=args.write, label=args.name,
                               read_only=args.read_only, login=getattr(args, 'login', None), whole_home=args.whole_home)
            print(token or 'Login allowed.')
            if token and sys.stdout.isatty():
                show_phone_code(home, token)
        elif args.action == 'revoke':
            home.revoke(args.id)
            print('Access revoked.')
        elif args.action == 'permissions':
            home.permissions(args.id, read=args.read, write=args.write)
            print('Access updated.')
        elif args.action == 'cancel-pairing':
            home.gym.machines.cancel()
            print('Pairing cancelled.')
        elif args.action == 'slots':
            home.set_slots(bike=args.bike, tonal=args.trainer)
            overview(home)
        elif args.action == 'bike':
            home.needs_phone_access()
            print(add_machine(home, 'peloton-bike', args.name, None if args.all else list(map(home.resolve, args.person))))
        elif args.action == 'machine':
            machine(home, args)
        elif args.action == 'door':
            open_door(home, args)
        elif args.action == 'club':
            home.gym.club(*owner.club(None if args.name == 'off' else args.name, args.url or ''))
            print('Saved.')
        elif args.action == 'race':
            if not args.challenges and args.challenges_from or args.counts == 'off' and args.challenges:
                raise ValueError('Weekly challenges belong to a race')
            home.gym.race(None if args.counts == 'off' else args.counts, args.challenges, args.dollars, percentages(home, args.percent),
                          args.rider and list(map(home.resolve, args.rider)), args.start, args.challenges_from)
            print('The race is off.' if args.counts == 'off' else 'The race goes by %s.' % args.counts)
        elif args.action == 'coach':
            choose_coach(home, args)
        elif args.action == 'bring':
            bring(home.data, args.file)
        elif args.action == 'updates':
            look_for_updates(Updates(home.data), args.what, args.repository)
        elif args.action == 'friends':
            choose_relays(home.data, args.relay, args.usual)
        elif args.action == 'status' and args.json:
            print(json.dumps(home.status()))
        else:
            overview(home)
    except (KeyError, ValueError, OSError, sqlite3.Error) as exc:
        parser.error(str(exc))


if __name__ == '__main__':
    main()
