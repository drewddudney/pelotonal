package app.homegym.bike;

import java.util.*;

/**
 * What the home's server tells about rides, oldest news first: those of another bike, and all of them for a bike that is new or was
 * reset. A ride this bike recorded itself is only ever added when it's missing here, never changed. What was deleted anywhere goes.
 */
final class HomeFeed {
    static final int PAGE = 100;

    static final class Page {
        final List<Map<?, ?>> items = new ArrayList<>();
        final long next;
        final boolean more;

        Page(Map<?, ?> reply, long after) {
            Long to = Json.whole(reply.get("next"));
            if (!(reply.get("items") instanceof List) || to == null || to < after) throw new IllegalArgumentException("Not a page of rides");
            for (Object row : (List<?>)reply.get("items")) if (row instanceof Map) items.add((Map<?, ?>)row);
            next = to;
            more = Boolean.TRUE.equals(reply.get("more")) && to > after;
        }
    }

    /** What to change in the saved rides. */
    static final class Change {
        /** New rides and newer versions of rides that came from the server, by their id. */
        final Map<String, Map<String, Object>> put = new LinkedHashMap<>();
        final Set<String> remove = new LinkedHashSet<>();
        /** Rides of other bikes by their person's key, so that one that is deleted here is deleted there too. */
        final Map<String, String> foreign = new LinkedHashMap<>();
        /** Rides the server knows are deleted, by their person's key. */
        final Map<String, String> gone = new LinkedHashMap<>();
        /** Rides this bike has recorded, and whether the server has their charts. */
        final Map<String, Boolean> own = new LinkedHashMap<>();
        boolean any() { return !put.isEmpty() || !remove.isEmpty(); }
    }

    /** What this bike has of a ride. */
    interface Known {
        /** Null when it isn't here, else its fields. */
        java.util.function.Function<String, Object> ride(String id);
    }

    private HomeFeed() {}

    /**
     * @param people the server's keys and this bike's ids of everybody it knows
     * @param dead rides that were deleted here, on a phone or by the home before
     */
    static Change plan(List<Map<?, ?>> items, Map<String, String> people, Known known, Set<String> dead) {
        Change out = new Change();
        for (Map<?, ?> item : items) {
            Object id = item.get("id"), person = item.get("person");
            String rider = person instanceof String ? people.get(person) : null;
            if (rider == null || !(id instanceof String)) continue;
            String ride = (String)id;
            if (Boolean.TRUE.equals(item.get("deleted"))) out.gone.put(ride, (String)person);
            else out.gone.remove(ride);
            java.util.function.Function<String, Object> mine = known.ride(ride);
            boolean here = mine != null && rider.equals(mine.apply("rider"));
            if (mine != null && !here) continue; // it was handed to somebody else here; the server hears of that
            if (Boolean.TRUE.equals(item.get("deleted"))) {
                out.put.remove(ride);
                if (here) out.remove.add(ride);
                continue;
            }
            Map<String, Object> theirs = HomeRide.saved(item, rider);
            if (theirs == null) continue;
            if (here && !Boolean.TRUE.equals(mine.apply(HomeRide.FROM_HOME))) {
                out.own.put(ride, Boolean.TRUE.equals(theirs.get(HomeRide.CHART)));
                continue;
            }
            out.foreign.put(ride, (String)person);
            if (dead.contains(ride)) continue;
            out.remove.remove(ride);
            if (!here || newer(theirs, mine)) out.put.put(ride, theirs);
        }
        return out;
    }

    private static boolean newer(Map<String, Object> theirs, java.util.function.Function<String, Object> mine) {
        Object had = mine.apply("revision");
        return (Long)theirs.get("revision") > (had instanceof Number ? ((Number)had).longValue() : 0) ||
                theirs.containsKey(HomeRide.CHART) && !Boolean.TRUE.equals(mine.apply(HomeRide.CHART));
    }
}
