package app.homegym.bike;

import java.util.List;

/**
 * Where a list of rides stands, so that it stands there again once it was made anew with a ride more or less. It holds on to the
 * ride at the top of the screen, not to its number. Pure Java.
 */
final class ListPlace {
    private final List<String> rides;
    private final int first;
    /** How far that ride stands from the list's upper edge, in px: 0 or less, because part of it may be scrolled away. */
    final int offset;

    ListPlace(List<String> rides, int first, int offset) {
        this.rides = rides;
        this.first = first;
        this.offset = offset;
    }

    /**
     * Which row comes first in the new list: the same ride, the next one if it's gone, or else the one before it. A list at its very
     * top stays there, where a new ride appears, and so does one of somebody else's rides.
     */
    int in(List<String> now) {
        if (now.equals(rides)) return first;
        if (first == 0 && offset >= 0) return 0;
        for (int i = first; i < rides.size(); i++) if (at(i, now) >= 0) return at(i, now);
        for (int i = Math.min(first, rides.size()) - 1; i >= 0; i--) if (at(i, now) >= 0) return at(i, now);
        return 0;
    }

    /** A ride without an id can't be told from another one. */
    private int at(int i, List<String> now) {
        return rides.get(i).isEmpty() ? -1 : now.indexOf(rides.get(i));
    }
}
