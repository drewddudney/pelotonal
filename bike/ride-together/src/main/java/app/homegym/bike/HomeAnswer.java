package app.homegym.bike;

import java.util.*;

/**
 * What the home's own server tells a machine: who lives here, how each of them looks, their weeks and the machines of the gym.
 * An answer that isn't right in anything this bike would take over is refused as a whole, and the bike keeps what it has.
 * No Android in here, so the rules are tested on the JVM.
 */
final class HomeAnswer {
    static final int VERSION = 1;

    static final class Person {
        /** The server's own key for this person, and the id older apps of this home stored for them, or "". */
        final String key, icloud, name;
        final int color;
        /** This person's Watch place on this bike, or {@link RiderProfiles#NO_SLOT}. */
        final int slot;
        /** Null: the server never had a picture. Removed: it was taken away there. */
        final PhotoRecords.Stored picture;
        final Object week;

        private Person(Map<?, ?> row, Map<?, ?> weeks, Set<Object> slots) {
            key = text(row, "key");
            icloud = row.get("icloud") == null ? "" : text(row, "icloud");
            name = text(row, "name");
            color = RiderProfiles.parse(text(row, "color"));
            need(key.matches("p[0-9a-f]{32}") && color != 0);
            Long place = Json.whole(row.get("slot"));
            slot = place != null && place >= 0 && place <= 1 && slots.add(place) ? place.intValue() : RiderProfiles.NO_SLOT;
            Object photo = row.get("photo");
            if (photo == null) picture = null;
            else {
                Map<?, ?> p = map(photo);
                Long at = Json.whole(p.get("updatedAt"));
                need(at != null && at > 0);
                boolean gone = p.get("etag") == null;
                picture = new PhotoRecords.Stored(PhotoRecords.HOME, gone ? "" : text(p, "etag"), at, gone);
            }
            week = weeks.get(key);
        }
    }

    static final class Machine {
        final String kind, name, line;

        private Machine(Map<?, ?> row) {
            kind = text(row, "kind");
            name = text(row, "name");
            line = row.get("line") instanceof String ? (String)row.get("line") : "";
        }

        // How it stands, the server says in words only.
        boolean ready() { return line.startsWith("Ready") || line.startsWith("On now"); }
        boolean gone() { return line.startsWith("Does not answer") || line.startsWith("Last seen"); }
    }

    /** Which home this is. Another one has other people and other rides. */
    final String home;
    /** As which kind of machine the server knows this bike, or "". */
    final String kind;
    /** Where the home's days and months begin, and what its people set; "" and null from a server that doesn't send them yet. */
    final String timeZone;
    final Map<?, ?> settings;
    final List<Person> people;
    final List<Machine> machines;

    HomeAnswer(Map<?, ?> answer) {
        need(Long.valueOf(VERSION).equals(answer.get("version")));
        home = text(answer, "home");
        Object own = answer.get("machine") instanceof Map ? ((Map<?, ?>)answer.get("machine")).get("kind") : null;
        kind = own instanceof String ? (String)own : "";
        timeZone = answer.get("timeZone") instanceof String ? (String)answer.get("timeZone") : "";
        settings = answer.get("settings") instanceof Map ? (Map<?, ?>)answer.get("settings") : null;
        Map<?, ?> weeks = answer.get("weeks") instanceof Map ? (Map<?, ?>)answer.get("weeks") : Collections.emptyMap();
        List<Person> everybody = new ArrayList<>();
        Set<String> seen = new HashSet<>();
        Set<Object> slots = new HashSet<>();
        for (Object row : list(answer.get("people"))) {
            Person p = new Person(map(row), weeks, slots);
            need(seen.add(p.key) && (p.icloud.isEmpty() || seen.add("icloud " + p.icloud)));
            everybody.add(p);
        }
        need(!everybody.isEmpty());
        people = Collections.unmodifiableList(everybody);
        List<Machine> here = new ArrayList<>();
        for (Object row : list(answer.get("machines"))) here.add(new Machine(map(row)));
        machines = Collections.unmodifiableList(here);
    }

    /** A server that sends the home's settings also keeps everybody's rides and charts for its machines. */
    boolean modern() { return settings != null; }

    static HomeAnswer read(String json) { return new HomeAnswer(map(Json.parse(json))); }

    /** So many machines of this bike's kind stand in the gym. More than one: perhaps somebody added this one a second time. */
    int alike() {
        int n = 0;
        for (Machine m : machines) if (m.kind.equals(kind)) n++;
        return n;
    }

    static Map<?, ?> map(Object value) {
        need(value instanceof Map);
        return (Map<?, ?>)value;
    }

    private static List<?> list(Object value) {
        need(value instanceof List);
        return (List<?>)value;
    }

    private static String text(Map<?, ?> row, String key) {
        Object value = row.get(key);
        need(value instanceof String && !((String)value).isEmpty());
        return (String)value;
    }

    private static void need(boolean ok) {
        if (!ok) throw new IllegalArgumentException("Not an answer of the home’s server");
    }
}
