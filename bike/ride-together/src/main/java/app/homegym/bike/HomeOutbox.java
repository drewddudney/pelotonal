package app.homegym.bike;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.*;
import java.util.function.BooleanSupplier;
import java.util.function.Function;

/**
 * What the home's server has of this bike's rides, goals and savings, and what it still needs. A ride that changed goes again; one
 * that was deleted here is deleted there. Only a deletion the bike wrote down counts: nothing is ever deleted because it's missing.
 * One home each: another one starts from nothing.
 */
final class HomeOutbox {
    static final int BATCH = 60;
    /** What the server refuses by itself waits this long before it's tried again, and holds up nothing else. */
    static final long LATER = 6 * 3_600_000L;
    /** So many refused by themselves in one go: the server and this bike don't understand each other, and asking on is no use. */
    static final int ENOUGH = 10;
    /** The server takes a ride whose end is at most so far ahead of its own clock. */
    static final long AHEAD = 300_000;
    private static final long DAY = 24 * 3_600_000L;

    interface Door {void put(Map<String, Object> changes) throws IOException;}

    /** One ride, one deletion, one goal or what somebody saves for. */
    static final class Change {
        final String list, person, id, digest;
        final Map<String, Object> row;

        private Change(String list, String person, String id, Map<String, Object> row) {
            this.list = list;
            this.person = person;
            this.id = id;
            this.row = row;
            digest = digest(row);
        }

        private String key() { return list + " " + person + " " + id; }
    }
    private static final String ITEMS = "items", DELETED = "deleted", GOALS = "goals", FUNDS = "funds";
    // Acknowledged deletion, distinct from a hexadecimal digest and the empty string for an uncertain result.
    private static final String DELETION_SENT = "-";
    /** A ride of another bike: only its deletion can go. */
    private static final String FOREIGN = "~";

    final String home;
    /** Person, ride, and what of it the server has; "" while the bike hasn't heard whether what it sent last arrived. */
    private final Map<String, Map<String, String>> rides = new TreeMap<>();
    private final Map<String, Long> goals = new TreeMap<>();
    private final Map<String, String> funds = new TreeMap<>();
    private long revision, whole;
    private final Map<String, Long> refused = new HashMap<>();
    private int lone, others; // refused of the last {@link #due}, now or before: rides, and deletions or goals
    private int alone;        // refused by themselves in this go

    HomeOutbox(String home) { this.home = home; }

    /** This home was connected anew: everything goes once more, in case its server lost some of it. */
    void again(long now) {
        for (Map<String, String> sent : rides.values()) sent.replaceAll((id, digest) -> FOREIGN.equals(digest) ? FOREIGN : "");
        goals.clear();
        funds.clear();
        refused.clear();
        whole = now;
    }

    /** So it does once a day: a server put back from last night's copy lacks what came after it, and can't know. */
    void daily(long now) { if (now < whole || now - whole > DAY) again(now); }

    /** What was refused goes once more at the next visit: the machine it belonged to isn't in the gym any more. */
    void retry() { refused.clear(); }

    /** Whether the server refused something of the last {@link #due}, now or before. */
    boolean holds() { return others + lone > 0; }
    /** How many rides those are. */
    int lone() { return lone; }
    private void refused(Change c) {
        if (c.list.equals(ITEMS)) lone++;
        else if (!FOREIGN.equals(rides.getOrDefault(c.person, Collections.emptyMap()).get(c.id))) others++; // the bike that recorded it still has it: nothing waits here
    }

    /** The server told of a ride another bike recorded. */
    void foreign(String person, String id) { rides.computeIfAbsent(person, p -> new TreeMap<>()).put(id, FOREIGN); }
    /** Deletions as "person:ride" that an app from before My Gym still had to send. Returns their rides. */
    Set<String> owes(Set<String> deletions) {
        Set<String> out = new TreeSet<>();
        for (String entry : deletions) {
            String[] parts = entry.split(":", 2);
            if (parts.length != 2 || parts[0].isEmpty() || parts[1].isEmpty()) continue;
            foreign(parts[0], parts[1]);
            out.add(parts[1]);
        }
        return out;
    }
    /** The server told that a ride is deleted: it needn't hear that from here. */
    void gone(String person, String id) {
        Map<String, String> sent = rides.getOrDefault(person, Collections.emptyMap());
        if (FOREIGN.equals(sent.get(id))) sent.remove(id);
        else if (sent.containsKey(id)) sent.put(id, DELETION_SENT);
    }
    /** Whether the server has this ride of this bike. */
    boolean has(String person, String id) {
        String sent = rides.getOrDefault(person, Collections.emptyMap()).getOrDefault(id, "");
        return !sent.isEmpty() && !sent.equals(FOREIGN) && !sent.equals(DELETION_SENT);
    }
    /** The server has these already: it told them. */
    void knows(String person, Long goal, Fund fund) {
        if (goal != null) goals.put(person, goal);
        if (fund != null) funds.put(person, fund.toString());
    }

    /** The server has none of this person: what this bike has goes there, also when it went before. */
    void lacks(String person, boolean goal, boolean fund) {
        if (goal) goals.remove(person);
        if (fund) funds.remove(person);
    }

    /** What somebody saves for, and how much it costs. */
    static final class Fund {
        static final Fund NONE = new Fund("", 0);
        final String name;
        final long target;
        Fund(String name, long target) { this.name = name; this.target = target; }
        @Override public String toString() { return target + " " + name; }
        @Override public boolean equals(Object o) { return o instanceof Fund && o.toString().equals(toString()); }
        @Override public int hashCode() { return toString().hashCode(); }
    }

    List<Change> due(Map<String, String> people, List<Function<String, Object>> history, Set<String> deleted, Map<String, Long> minutes, long now) {
        return due(people, history, deleted, minutes, Collections.emptyMap(), false, now);
    }

    /**
     * What has to go: deletions, then the newest rides, then goals and savings.
     * @param people the server's key of each rider of this bike it knows
     * @param history the saved rides, newest first, each as a reader of its fields
     * @param deleted the ids of every ride that was deleted, here or on a phone
     * @param minutes each rider's weekly goal, 0 for none
     * @param saving what each rider saves for; nobody who hasn't said so
     * @param modern whether the server also takes what only a bike shows of a ride
     */
    List<Change> due(Map<String, String> people, List<Function<String, Object>> history, Set<String> deleted, Map<String, Long> minutes,
                     Map<String, Fund> saving, boolean modern, long now) {
        List<Change> out = new ArrayList<>();
        for (String person : people.values()) {
            for (Map.Entry<String, String> ride : rides.getOrDefault(person, Collections.emptyMap()).entrySet()) {
                String id = ride.getKey();
                if (deleted.contains(id) && !DELETION_SENT.equals(ride.getValue()))
                    out.add(new Change(DELETED, person, id, map("id", id, "person", person)));
            }
        }
        Set<String> seen = new HashSet<>(deleted);
        for (Function<String, Object> ride : history) {
            Object rider = ride.apply("rider"), id = ride.apply("id");
            String person = rider instanceof String ? people.get(rider) : null;
            if (person == null || !(id instanceof String) || !seen.add((String)id) || Boolean.TRUE.equals(ride.apply(HomeRide.FROM_HOME))) continue;
            Map<String, Object> row = HomeRide.session(ride, person, modern);
            if (row == null || (Long)row.get("endedAtMs") > now + AHEAD) continue;
            Change c = new Change(ITEMS, person, (String)id, row);
            if (!c.digest.equals(rides.getOrDefault(person, Collections.emptyMap()).get(id))) out.add(c);
        }
        for (Map.Entry<String, String> e : people.entrySet()) {
            Long goal = minutes.getOrDefault(e.getKey(), 0L);
            if (goal >= 0 && goal <= 10080 && !goal.equals(goals.get(e.getValue())))
                out.add(new Change(GOALS, e.getValue(), "", map("person", e.getValue(), "minutes", goal)));
            Fund fund = saving.get(e.getKey());
            if (fund != null && !fund.toString().equals(funds.get(e.getValue())))
                out.add(new Change(FUNDS, e.getValue(), "", map("person", e.getValue(), "name", fund.name, "target", fund.target)));
        }
        others = lone = 0;
        out.removeIf(c -> {
            boolean wait = refused.getOrDefault(c.key() + c.digest, 0L) > now;
            if (wait) refused(c);
            return wait;
        });
        return out;
    }

    /**
     * Sends {@code due}, a batch at a time. {@code save} writes this memory down: before a batch, so that a ride whose answer
     * gets lost can still be deleted later, and after it. {@code quiet} is asked before every request, because somebody may have
     * begun to ride. False when it stopped early.
     */
    boolean send(List<Change> due, Door door, Runnable save, BooleanSupplier quiet, long now) throws IOException {
        alone = 0;
        for (int from = 0; from < due.size(); from += BATCH)
            if (!put(due.subList(from, Math.min(due.size(), from + BATCH)), door, save, quiet, now)) return false;
        return true;
    }

    private boolean put(List<Change> batch, Door door, Runnable save, BooleanSupplier quiet, long now) throws IOException {
        if (!quiet.getAsBoolean()) return false;
        // The server keeps the highest number it has seen of a ride. A clock that was set back must not make a change look old.
        revision = Math.max(now, revision + 1);
        Map<String, Object> body = new LinkedHashMap<>();
        for (Change c : batch) {
            Map<String, Object> row = new LinkedHashMap<>(c.row);
            // Until the answer is here nobody knows which of the two the server has. What it had before doesn't count any longer: a
            // goal that's set back to it meanwhile has to go too.
            if (c.list.equals(ITEMS)) {
                row.put("revision", revision);
                rides.computeIfAbsent(c.person, p -> new TreeMap<>()).put(c.id, "");
            } else if (c.list.equals(GOALS)) goals.remove(c.person);
            else if (c.list.equals(FUNDS)) funds.remove(c.person);
            @SuppressWarnings("unchecked") List<Object> rows = (List<Object>)body.computeIfAbsent(c.list, l -> new ArrayList<>());
            rows.add(row);
        }
        save.run();
        try {
            door.put(body);
        } catch (HomeClient.Refused no) {
            // One bad row makes the server refuse all of them. It's found by halves and left alone.
            if (no.status != 400 && no.status != 409 && no.status != 413) throw no;
            if (batch.size() == 1) {
                refused.put(batch.get(0).key() + batch.get(0).digest, now + LATER);
                refused(batch.get(0));
                if (++alone == ENOUGH) throw no;
                return true;
            }
            int half = batch.size() / 2;
            return put(batch.subList(0, half), door, save, quiet, now) && put(batch.subList(half, batch.size()), door, save, quiet, now);
        }
        for (Change c : batch) {
            if (c.list.equals(ITEMS)) rides.get(c.person).put(c.id, c.digest);
            // Keep the owner for the next daily replay. A restored server may still have yesterday's ride.
            else if (c.list.equals(DELETED)) rides.get(c.person).put(c.id, DELETION_SENT);
            else if (c.list.equals(GOALS)) goals.put(c.person, (Long)c.row.get("minutes"));
            else funds.put(c.person, new Fund((String)c.row.get("name"), (Long)c.row.get("target")).toString());
        }
        save.run();
        return true;
    }

    /** Whether the server took all of them: it counts rides with deletions, goals and savings each. */
    static boolean confirmed(Map<String, Object> changes, Map<?, ?> reply) {
        return count(changes, ITEMS) + count(changes, DELETED) == number(reply.get("accepted")) && count(changes, GOALS) == number(reply.get("goals")) &&
                (count(changes, FUNDS) == 0 || count(changes, FUNDS) == number(reply.get("funds")));
    }
    private static long count(Map<String, Object> changes, String list) { return changes.get(list) instanceof List ? ((List<?>)changes.get(list)).size() : 0; }
    private static long number(Object value) { return value instanceof Long ? (Long)value : -1; }

    private static String digest(Map<String, Object> row) {
        try {
            byte[] all = MessageDigest.getInstance("SHA-256").digest(Json.stringify(row).getBytes(StandardCharsets.UTF_8));
            return RideHex.prefix(all, 8);
        } catch (NoSuchAlgorithmException never) { throw new IllegalStateException(never); }
    }

    private static Map<String, Object> map(Object... pairs) {
        Map<String, Object> out = new LinkedHashMap<>();
        for (int i = 0; i < pairs.length; i += 2) out.put((String)pairs[i], pairs[i + 1]);
        return out;
    }

    String encode() { return Json.stringify(map("home", home, "revision", revision, "whole", whole, "goals", goals, "funds", funds, "rides", rides)); }

    /** The memory of {@code home}; an empty one when what's saved is another home's or can't be read. */
    static HomeOutbox decode(String saved, String home) {
        HomeOutbox out = new HomeOutbox(home);
        Object parsed;
        try { parsed = Json.parse(saved); } catch (IllegalArgumentException none) { return out; }
        if (!(parsed instanceof Map) || !home.equals(((Map<?, ?>)parsed).get("home"))) return out;
        Map<?, ?> all = (Map<?, ?>)parsed;
        if (all.get("revision") instanceof Long) out.revision = (Long)all.get("revision");
        if (all.get("whole") instanceof Long) out.whole = (Long)all.get("whole");
        if (all.get("goals") instanceof Map) for (Map.Entry<?, ?> e : ((Map<?, ?>)all.get("goals")).entrySet())
            if (e.getValue() instanceof Long) out.goals.put((String)e.getKey(), (Long)e.getValue());
        if (all.get("funds") instanceof Map) for (Map.Entry<?, ?> e : ((Map<?, ?>)all.get("funds")).entrySet())
            if (e.getValue() instanceof String) out.funds.put((String)e.getKey(), (String)e.getValue());
        if (all.get("rides") instanceof Map) for (Map.Entry<?, ?> person : ((Map<?, ?>)all.get("rides")).entrySet()) {
            if (!(person.getValue() instanceof Map)) continue;
            Map<String, String> sent = new TreeMap<>();
            for (Map.Entry<?, ?> ride : ((Map<?, ?>)person.getValue()).entrySet())
                if (ride.getValue() instanceof String) sent.put((String)ride.getKey(), (String)ride.getValue());
            out.rides.put((String)person.getKey(), sent);
        }
        return out;
    }
}
