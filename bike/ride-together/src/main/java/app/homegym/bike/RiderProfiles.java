package app.homegym.bike;

import java.text.Normalizer;
import java.util.*;

/**
 * A snapshot of this bike's profiles. Keys, never labels, own rides, files and preferences.
 * Typing the same name on another bike must not grant a Watch slot or link an account.
 */
final class RiderProfiles {
    static final int NO_SLOT = -1;
    /** What a rider's key may look like. A new one is {@link #newId}; a home's seed can bring older ones. */
    private static final String ID = "[A-Za-z0-9_-]{1,64}";
    /** The home's eight colors, the same on the bike, the Tonal, the iPhone and the server. The order is this bike's own: saved profiles hold the index. */
    static final int[] COLORS = {0xff50a5ff,0xffffa416,0xff38ef97,0xff9878ff,0xfffe8498,0xffdcff31,0xffff4d49,0xffffd449};
    static final String[] COLOR_NAMES = {"Blue","Orange","Mint","Violet","Pink","Lime","Red","Gold"};
    static final int COLOR_COUNT = COLORS.length;
    /** Versions up to 0.39 know six colors and refuse any other index: saved rosters stay readable for them. */
    private static final int OLD_COLORS = 6;
    static final int MAX_NAME = 24;

    static final class Profile {
        final String id, name;
        /** This person's key on the home's server, or null. Riders of a home's own seed are known by their id there instead. */
        final String gymKey;
        final int color, slot;
        /** The exact color the home's server holds for this person, or 0 when it's one of the eight. */
        final int exact;
        final boolean hidden;

        Profile(String id, String name, int color, int slot, boolean hidden) {
            this(id, name, color, slot, hidden, null);
        }

        Profile(String id, String name, int color, int slot, boolean hidden, String gymKey) {
            this(id, name, color, slot, hidden, gymKey, 0);
        }

        Profile(String id, String name, int color, int slot, boolean hidden, String gymKey, int exact) {
            this.id = id;
            this.gymKey = gymKey;
            this.name = clean(name);
            this.color = color;
            this.slot = slot;
            this.hidden = hidden;
            if (!id.matches(ID)) throw new IllegalArgumentException("Invalid profile ID");
            if (color < 0 || color >= COLOR_COUNT) throw new IllegalArgumentException("Choose a color");
            if (slot < NO_SLOT || slot > 1) throw new IllegalArgumentException("Invalid Watch slot");
            if (gymKey != null && !gymKey.matches("p[0-9a-f]{32}")) throw new IllegalArgumentException("Invalid gym profile");
            this.exact = exact == 0 || (exact | 0xff000000) == COLORS[color] ? 0 : exact | 0xff000000;
        }

        /** The same person with another Watch slot, visibility or server link. */
        Profile with(int slot, boolean hidden, String gymKey) {
            return new Profile(id, name, color, slot, hidden, gymKey, exact);
        }

        /** The same person in {@code argb}: the nearest of the eight is kept beside it for older versions of the app. */
        Profile tinted(int argb) {
            return new Profile(id, name, nearest(argb), slot, hidden, gymKey, argb);
        }

        int tint() { return exact == 0 ? COLORS[color] : exact; }
    }

    final Map<String, Profile> all;
    final List<String> active;
    /** The server's keys to the ids on this bike. */
    final Map<String, String> gym;
    private final String[] slots = {"", ""};

    RiderProfiles(Collection<Profile> profiles) {
        LinkedHashMap<String, Profile> byId = new LinkedHashMap<>();
        LinkedHashMap<String, String> bindings = new LinkedHashMap<>();
        List<String> visible = new ArrayList<>();
        Set<String> names = new HashSet<>();
        for (Profile p : profiles) {
            if (byId.put(p.id, p) != null) throw new IllegalArgumentException("Duplicate profile ID");
            if (!names.add(p.name.toUpperCase(Locale.ROOT))) throw new IllegalArgumentException("That name is already in use");
            if (!p.hidden) visible.add(p.id);
            if (p.gymKey != null && bindings.put(p.gymKey, p.id) != null)
                throw new IllegalArgumentException("This gym profile is already linked");
            if (p.slot != NO_SLOT) {
                if (!slots[p.slot].isEmpty()) throw new IllegalArgumentException("Watch slot already in use");
                slots[p.slot] = p.id;
            }
        }
        if (visible.isEmpty() && !byId.isEmpty()) throw new IllegalArgumentException("Keep one profile visible");
        all = Collections.unmodifiableMap(byId);
        active = Collections.unmodifiableList(visible);
        gym = Collections.unmodifiableMap(bindings);
    }

    static RiderProfiles empty() { return new RiderProfiles(Collections.emptyList()); }

    static String clean(String raw) {
        String name = Normalizer.normalize(raw == null ? "" : raw, Normalizer.Form.NFC)
                .replaceAll("[\\s\\p{Z}]+", " ").trim();
        if (name.isEmpty() || name.codePointCount(0, name.length()) > MAX_NAME ||
                name.codePoints().noneMatch(c -> !Character.isISOControl(c) && Character.getType(c) != Character.FORMAT))
            throw new IllegalArgumentException("Enter a name of 1–" + MAX_NAME + " characters");
        if (name.codePoints().anyMatch(c -> Character.isISOControl(c) || Character.getType(c) == Character.SURROGATE
                || (c >= 0x202a && c <= 0x202e) || (c >= 0x2066 && c <= 0x2069)))
            throw new IllegalArgumentException("Remove hidden characters from the name");
        return name;
    }

    static String newId() { return "p" + UUID.randomUUID().toString().replace("-", ""); }

    RiderProfiles with(Profile profile) {
        LinkedHashMap<String, Profile> updated = new LinkedHashMap<>(all);
        updated.put(profile.id, profile);
        return new RiderProfiles(updated.values());
    }

    String current(String last) {
        return active.contains(last) ? last : active.isEmpty() ? "" : active.get(0);
    }

    String name(String id) {
        Profile p = all.get(id);
        return p == null ? "Rider" : p.name;
    }

    int color(String id) {
        Profile p = all.get(id);
        return p == null ? 0 : p.color;
    }

    /** The color to draw this person in, everywhere. */
    int tint(String id) {
        Profile p = all.get(id);
        return p == null ? COLORS[0] : p.tint();
    }

    /** The home's color closest to {@code argb}. */
    static int nearest(int argb) {
        int best = 0, distance = Integer.MAX_VALUE;
        for (int i = 0; i < COLORS.length; i++) {
            int diff = 0;
            for (int shift = 0; shift < 24; shift += 8) {
                int delta = ((argb >> shift) & 255) - ((COLORS[i] >> shift) & 255);
                diff += delta * delta;
            }
            if (diff < distance) { distance = diff; best = i; }
        }
        return best;
    }

    /** Whether two colors are the same to the eye (at most 20 apart in RGB): then a swatch stands for a color of the server's. */
    static boolean close(int a, int b) {
        int diff = 0;
        for (int shift = 0; shift < 24; shift += 8) { int delta = ((a >> shift) & 255) - ((b >> shift) & 255); diff += delta * delta; }
        return diff <= 400;
    }

    /**
     * A person's color for words, figures and thin bars on {@code ground}: just as it is, unless it's too dark to read there. Then
     * it is mixed with white up to a contrast of 3:1. The eight stay as they are on everything this app is drawn on.
     */
    static int readable(int argb, int ground) {
        int color = argb | 0xff000000;
        for (int step = 1; step <= 50 && contrast(color, ground) < 3; step++) {
            color = 0xff000000;
            for (int shift = 0; shift < 24; shift += 8) {
                int part = (argb >> shift) & 255;
                color |= (part + (255 - part) * step / 50) << shift;
            }
        }
        return color;
    }

    /** How far two colors stand apart to the eye, from 1 to 21 (WCAG). */
    static double contrast(int a, int b) {
        double x = luminance(a), y = luminance(b);
        return (Math.max(x, y) + .05) / (Math.min(x, y) + .05);
    }

    private static double luminance(int argb) {
        double sum = 0;
        double[] share = {.0722, .7152, .2126};
        for (int i = 0; i < 3; i++) {
            double part = ((argb >> 8 * i) & 255) / 255.0;
            sum += share[i] * (part <= .04045 ? part / 12.92 : Math.pow((part + .055) / 1.055, 2.4));
        }
        return sum;
    }

    /**
     * What stands for a person without a picture: the first letter of their first word and of their last ("Alex" is A, "Mary Ann
     * Lee" ML), as on the gym's server, its page and the iPhone. A word that has no letter or digit, an emoji say, only counts
     * when there is no other.
     */
    static String initials(String name) {
        List<String> letters = new ArrayList<>(), marks = new ArrayList<>();
        for (String word : Normalizer.normalize(name, Normalizer.Form.NFC).split("[\\s\\p{Z}]+")) {
            if (word.isEmpty()) continue;
            OptionalInt letter = word.codePoints().filter(Character::isLetterOrDigit).findFirst();
            String capital = new String(Character.toChars(letter.orElse(word.codePointAt(0)))).toUpperCase(Locale.ROOT);
            (letter.isPresent() ? letters : marks).add(capital.substring(0, capital.offsetByCodePoints(0, 1))); // "ß" is "SS" as a capital
        }
        List<String> words = letters.isEmpty() ? marks : letters;
        return words.isEmpty() ? "" : words.size() == 1 ? words.get(0) : words.get(0) + words.get(words.size() - 1);
    }

    /** {@code #RRGGBB} as an opaque color, or 0 for anything else. */
    static int parse(String hex) {
        return hex != null && hex.matches("#[a-fA-F0-9]{6}") ? 0xff000000 | Integer.parseInt(hex.substring(1), 16) : 0;
    }

    static String hex(int argb) { return String.format(Locale.ROOT, "#%06X", argb & 0xffffff); }

    int slot(String id) {
        Profile p = all.get(id);
        return p == null || p.hidden ? NO_SLOT : p.slot;
    }

    String wearer(int slot) {
        if (slot < 0 || slot >= slots.length) return "";
        String id = slots[slot];
        return active.contains(id) ? id : "";
    }

    boolean slotAvailable(int slot, String id) {
        return slot >= 0 && slot < slots.length && (slots[slot].isEmpty() || slots[slot].equals(id));
    }

    /** Who a race here is between: the ones it names, the riders of the home's server, or else everybody on this bike. */
    List<String> racers(Race race) {
        List<String> named = new ArrayList<>(race.riders);
        named.retainAll(all.keySet());
        return !named.isEmpty() ? named : gym.isEmpty() ? active : new ArrayList<>(gym.values());
    }

    /** Once a race is on and there is somebody to race. */
    boolean racing(Race race, String rider, long at) {
        List<String> racers = racers(race);
        return race.at(at).on() && racers.size() > 1 && racers.contains(rider);
    }

    /** What this rider's month goes by; without a race it's their distance. */
    Leaderboard.Metric raceMetric(Race race, String rider, long at) {
        return racing(race, rider, at) ? race.at(at).counts : Leaderboard.Metric.DISTANCE;
    }

    /** Whether this rider has a Board and a race panel. Where a home lets its guests see the race, they do too. */
    boolean board(Race race, String rider, long at) { return race.guests && race.at(at).on() || racing(race, rider, at); }

    /** What a Board begins with. Nobody but the racers has a Move ring in the race, so a guest sees points instead. */
    Leaderboard.Metric boardMetric(Race race, String rider, long at) {
        Leaderboard.Metric counts = race.at(at).counts;
        return racing(race, rider, at) ? counts : !board(race, rider, at) ? Leaderboard.Metric.DISTANCE
                : counts == Leaderboard.Metric.CALORIES ? Leaderboard.Metric.POINTS : counts;
    }

    /** Whether time in heart zones earns race points then. */
    boolean earnsPoints(Race race, String rider, long at) {
        return board(race, rider, at) && boardMetric(race, rider, at) == Leaderboard.Metric.POINTS;
    }

    /** The two of the weekly challenges, or nobody. Adding a guest changes nothing between two who are named. */
    List<String> pair(Race race) {
        List<String> racers = racers(race);
        return racers.size() == 2 ? racers : Collections.emptyList();
    }

    String encode() {
        List<Object> rows = new ArrayList<>();
        for (Profile p : all.values()) {
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("id", p.id);
            row.put("name", p.name);
            row.put("color", p.color < OLD_COLORS ? p.color : 1);
            row.put("slot", p.slot);
            row.put("hidden", p.hidden);
            if (p.gymKey != null) row.put("gymKey", p.gymKey);
            if (p.exact != 0 || p.color >= OLD_COLORS) row.put("tint", hex(p.tint()));
            rows.add(row);
        }
        return Json.stringify(rows);
    }

    static RiderProfiles decode(String saved) {
        List<Profile> profiles = new ArrayList<>();
        for (Object item : (List<?>)Json.parse(saved)) {
            Map<?, ?> row = (Map<?, ?>)item;
            int tint = parse((String)row.get("tint")), color = Math.toIntExact((Long)row.get("color"));
            profiles.add(new Profile((String)row.get("id"), (String)row.get("name"),
                    tint == 0 ? color : nearest(tint), Math.toIntExact((Long)row.get("slot")),
                    (Boolean)row.get("hidden"), (String)row.get("gymKey"), tint));
        }
        return new RiderProfiles(profiles);
    }
}
