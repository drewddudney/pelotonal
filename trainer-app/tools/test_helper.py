"""device/helper.sh from beginning to end against a made-up Android: every command it calls is a small script here. Nothing reaches adb.
python3 -B trainer-app/tools/test_helper.py"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

HELPER = Path(__file__).resolve().parent / 'device/helper.sh'
OWN, MAKER, OTHER, SECOND = 'app.homegym', 'com.tonal.apps.machineclient2.beta', 'org.example.gym', 'org.example.two'
SHELLS = [found for found in map(shutil.which, ('mksh', 'dash', 'bash', 'sh')) if found]
# What the helper calls. An app is a file in apps/ with "on" or "off" in it, a running one a file in run/.
ANDROID = {
    'getprop': 'echo 1',
    'pm': '''[ ! -e $T/mute ] || exit 1
[ $1 = disable-user ] && echo off > $T/apps/$2
[ $1 = enable ] && echo on > $T/apps/$2
[ $1 = path ] && [ -e $T/apps/$2 ] && echo package:$T/apps/$2
[ "$1 $2 $3" = "list packages -e" ] || exit 0
for f in $T/apps/*; do n=${f##*/}; [ $(cat $f) = on ] && case "$n" in *"$4"*) echo package:$n;; esac; done; true''',
    'ps': 'for f in $T/run/*; do [ -e "$f" ] && echo "u0 7 1 S ${f##*/}"; done; true',
    'monkey': 'echo "open $2" >> $T/did; : > $T/run/$2',
    'am': '''case "$1" in
force-stop) echo "stop $2" >> $T/did; rm -f $T/run/$2;;
startservice) echo "ask=$6 app=ok guard=armed code=40 permit=full verdict=OFF" > $T/files/weight-proof;; esac''',
    'dumpsys': '[ "$1" = package ] && echo "    versionCode=40 targetSdk=35"; true',
    'svc': 'echo "svc $*" >> $T/did',
    'input': 'echo "input $*" >> $T/did',
    'stat': '''case "$*" in *%a*) echo 9999999;; *%S*) echo 4096;; *) echo $(wc -c < "$3");; esac''',
    'sleep': 'true', 'sync': 'true', 'log': 'true',
    'usleep': '''n=$(cat $T/rounds); [ $n -gt 0 ] || rm -f $T/helper/helper.sh; echo $((n - 1)) > $T/rounds''',      # so many rounds, then it ends
}


class Android:
    def __init__(self, folder):
        self.at = Path(folder)
        for name in ('apps', 'run', 'files', 'helper', 'bin', 'databases', 'proc/sys/kernel/random'):
            (self.at / name).mkdir(parents=True)
        for name, text in ANDROID.items():
            tool = self.at / 'bin' / name
            tool.write_text('#!/bin/sh\n%s\n' % text)
            tool.chmod(0o755)
        (self.at / 'proc/uptime').write_text('100.5 9\n')
        (self.at / 'proc/sys/kernel/random/uuid').write_text('one\n')
        self.app(**{'android': 'on', OWN: 'on', MAKER: 'off'})
        self.permit(OTHER, SECOND)

    def app(self, **apps):
        for name, state in apps.items():
            (self.at / 'apps' / name).write_text(state)

    def permit(self, *others):
        (self.at / 'files/permit').write_text('permit=1\nstage=full\nserver=8744\nothers=%s\n' % ','.join(others))

    def start(self, shell='sh', rounds=2):
        """The trainer starts, the helper looks so many times for a request. What it did, and what it wrote down."""
        text = HELPER.read_text()
        for old, new in (('PATH=/sbin:/system/sbin:/system/bin:/system/xbin', 'PATH=%s/bin:/usr/bin:/bin' % self.at),
                         ('/data/data/$OWN', str(self.at)), ('/data/local/tmp', str(self.at)), ('/proc/', '%s/proc/' % self.at)):
            assert old in text, old
            text = text.replace(old, new)
        (self.at / 'helper/helper.sh').write_text(text)
        (self.at / 'rounds').write_text(str(rounds))
        for name in ('did', 'helper/helper.log'):
            (self.at / name).unlink(missing_ok=True)
        done = subprocess.run([shell, self.at / 'helper/helper.sh'], env=dict(os.environ, T=str(self.at)), capture_output=True, text=True, timeout=60)
        did, log = ((self.at / name).read_text() if (self.at / name).exists() else '' for name in ('did', 'helper/helper.log'))
        return did, log + done.stderr

    def on(self, app):
        return (self.at / 'apps' / app).read_text().strip() == 'on'


class AtTheStart(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.a = Android(folder.name)

    def closed(self, why, **how):
        did, log = self.a.start(**how)
        self.assertNotIn('open', did)
        self.assertIn('Home Gym stays closed: ' + why, log)

    def test_in_every_shell_here(self):
        for shell in SHELLS:
            with self.subTest(shell):
                (self.a.at / 'run' / OWN).unlink(missing_ok=True)
                self.a.app(**{SECOND: 'off'})
                self.assertIn('open ' + OWN, self.a.start(shell)[0])
                (self.a.at / 'run' / OWN).unlink()
                self.a.app(**{SECOND: 'on'})
                self.closed(SECOND + ' is switched on', shell=shell)

    def test_nobody_else_is_there(self):
        for others in ((OTHER, SECOND), (OTHER,), (), (MAKER,)):
            with self.subTest(others):
                (self.a.at / 'run' / OWN).unlink(missing_ok=True)
                self.a.permit(*others)
                self.assertIn('open ' + OWN, self.a.start()[0])

    def test_only_the_whole_name_counts(self):
        self.a.app(**{OTHER + 'nast': 'on', 'x.' + OTHER: 'on'})
        self.assertIn('open ' + OWN, self.a.start()[0])

    def test_one_is_switched_on(self):
        for app in (OTHER, SECOND):
            self.a.app(**{OTHER: 'off', SECOND: 'off', app: 'on'})
            self.closed(app + ' is switched on')

    def test_android_does_not_say(self):
        (self.a.at / 'mute').touch()
        self.closed('Android does not say')

    def test_a_permit_that_cannot_be_read(self):
        permit = self.a.at / 'files/permit'
        for text in ('', 'permit=1\nstage=full\n', 'others=' + OTHER, 'others=%s;reboot\n' % OTHER, 'others=*\n'):
            with self.subTest(text):
                permit.write_text(text)
                self.closed('the permit cannot be read')
        permit.unlink()
        permit.mkdir()
        self.closed('the permit cannot be read')

    def test_a_trainer_that_is_not_set_up(self):
        (self.a.at / 'files/permit').unlink()                   # the app opens to say so, and leaves the motor alone
        self.assertIn('open ' + OWN, self.a.start()[0])

    def test_the_makers_app_as_before(self):
        self.a.app(**{MAKER: 'on'})
        self.assertNotIn('open', self.a.start()[0])

    def test_an_update_cut_off_waits(self):
        step = self.a.at / 'helper/update/step'
        for state, waits in (('on', True), ('off', False)):
            step.parent.mkdir()
            step.write_text('40 install alive\n')
            self.a.app(**{OTHER: state})
            self.a.start()
            self.assertEqual(waits, step.exists())
            shutil.rmtree(step.parent, ignore_errors=True)


class OnATap(unittest.TestCase):
    """The requests come from the app after the start of the helper, so the first look of its loop brings them."""
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.a = Android(folder.name)
        (self.a.at / 'run' / OWN).touch()

    def tap(self, name):
        self.a.at.joinpath('bin/usleep').write_text('#!/bin/sh\n[ -e $T/tapped ] || { : > $T/tapped; echo 100 > $T/files/%s; }\n%s\n' % (name, ANDROID['usleep']))
        (self.a.at / 'tapped').unlink(missing_ok=True)
        return self.a.start(rounds=4)

    def test_original_app(self):
        self.a.app(**{OTHER: 'on'})
        did, log = self.tap('use-old-app')
        self.assertIn('original app refused: ' + OTHER, log)
        self.assertEqual((True, False, ''), (self.a.on(OWN), self.a.on(MAKER), did))
        self.a.app(**{OTHER: 'off'})
        self.tap('use-old-app')
        self.assertEqual((False, True), (self.a.on(OWN), self.a.on(MAKER)))

    def test_original_app_when_the_permit_names_it(self):
        self.a.permit(MAKER)
        self.a.app(**{MAKER: 'on'})                              # both are on: this puts it right
        self.tap('use-old-app')
        self.assertEqual((False, True), (self.a.on(OWN), self.a.on(MAKER)))

    def test_a_new_version(self):
        (self.a.at / 'files/update.apk').write_text('PK new')
        self.a.app(**{OTHER: 'on'})
        did, log = self.tap('install-request')
        self.assertIn('update refused: ' + OTHER, log)
        self.assertEqual('', did)
        self.assertTrue((self.a.at / 'files/install-request').exists())      # the app may still take it back
        self.a.app(**{OTHER: 'off'})
        self.assertIn('update: working', self.tap('install-request')[1])

    def test_restart_as_before(self):
        self.a.app(**{OTHER: 'on'})
        self.assertIn('svc power reboot', self.tap('restart-request')[0])


if __name__ == '__main__':
    unittest.main()
