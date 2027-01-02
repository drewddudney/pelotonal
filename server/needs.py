"""Says what to install when Python is too old, before anything that an old one can't read. Import it first."""
import sys

OLDEST = (3, 11)


def wanted(version, platform):
    """None, or what to tell whoever started this with an old Python."""
    if tuple(version[:2]) >= OLDEST:
        return None
    words = 'Pelotonal needs Python %d.%d or newer. This is Python %d.%d.\n' % (OLDEST + tuple(version[:2]))
    if platform == 'darwin':
        return words + ('The one that comes with a Mac is too old. Get a newer one from https://www.python.org/downloads/ or with\n'
                        '"brew install python", open a new Terminal window and run the same command again.')
    return words + ('Install a newer one (Debian 12, Ubuntu 24.04 and newer have it as "python3"), or name one you have:\n'
                    '"python3.11" instead of "python3".')


if problem := wanted(sys.version_info, sys.platform):
    raise SystemExit(problem)
