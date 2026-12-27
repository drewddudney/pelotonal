package app.homegym.bike;

import java.text.Normalizer;
import java.util.*;

/**
 * A snapshot of this bike's profiles. Keys, never names, own rides, files and preferences, so renaming someone moves nothing
 * and typing somebody's name on another bike links nothing.
 */
final class RiderProfiles {
    static final int NO_SLOT = -1;
    static final int[] COLORS = {0xff4aa3ff,0xffff9a3d,0xff47c9b2,0xffb394ff,0xfff382a9,0xffc2d769};
    static final int COLOR_COUNT = COLORS.length;
    static final int MAX_NAME = 24;

    static final class Profile {
        final String id, name, gymKey;
        final int color, slot;
        final boolean hidden;

        Profile(String id, String name, int color, int slot, boolean hidden) {
            this(id, name, color, slot, hidden, null);
        }

        Profile(String id, String name, int color, int slot, boolean hidden, String gymKey) {
            this.id = id;
            this.gymKey = gymKey;
            this.name = clean(name);
            this.color = color;
            this.slot = slot;
            this.hidden = hidden;
            if (id == null || !id.matches("p[0-9a-f]{32}")) throw new IllegalArgumentException("Invalid profile ID");
            if (color < 0 || color >= COLOR_COUNT) throw new IllegalArgumentException("Choose a color");
            if (slot < NO_SLOT || slot > 1) throw new IllegalArgumentException("Invalid Watch slot");
            if (gymKey != null && !gymKey.matches("p[0-9a-f]{32}")) throw new IllegalArgumentException("Invalid server profile");
        }
    }

    final Map<String, Profile> all;
    final List<String> active;
    /** The home server's key for a person, to the local key their rides are kept under. */
    final Map<String, String> gym;
    /** The riders the home server knows: they share its monthly race. */
    final List<String> competition;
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
                throw new IllegalArgumentException("This person is already linked to another profile");
            if (p.slot != NO_SLOT) {
                if (!slots[p.slot].isEmpty()) throw new IllegalArgumentException("Watch slot already in use");
                slots[p.slot] = p.id;
            }
        }
        if (visible.isEmpty() && !byId.isEmpty()) throw new IllegalArgumentException("Keep one profile visible");
        all = Collections.unmodifiableMap(byId);
        active = Collections.unmodifiableList(visible);
        gym = Collections.unmodifiableMap(bindings);
        competition = Collections.unmodifiableList(new ArrayList<>(bindings.values()));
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

    /** Riders in the server's race compare heart-zone points; everybody else compares distance. */
    Leaderboard.Metric raceMetric(String rider) {
        return competition.contains(rider) ? Leaderboard.Metric.POINTS : Leaderboard.Metric.DISTANCE;
    }

    /** The two riders of the weekly challenges: the server's two when paired, else the only two on this bike. Otherwise nobody. */
    List<String> pair() {
        if (!competition.isEmpty()) return competition.size() == 2 ? competition : Collections.emptyList();
        return active.size() == 2 ? active : Collections.emptyList();
    }

    String encode() {
        List<Object> rows = new ArrayList<>();
        for (Profile p : all.values()) {
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("id", p.id);
            row.put("name", p.name);
            row.put("color", p.color);
            row.put("slot", p.slot);
            row.put("hidden", p.hidden);
            if (p.gymKey != null) row.put("gymKey", p.gymKey);
            rows.add(row);
        }
        return Json.stringify(rows);
    }

    static RiderProfiles decode(String saved) {
        List<Profile> profiles = new ArrayList<>();
        for (Object item : (List<?>)Json.parse(saved)) {
            Map<?, ?> row = (Map<?, ?>)item;
            profiles.add(new Profile((String)row.get("id"), (String)row.get("name"),
                    Math.toIntExact((Long)row.get("color")), Math.toIntExact((Long)row.get("slot")),
                    (Boolean)row.get("hidden"), (String)row.get("gymKey")));
        }
        return new RiderProfiles(profiles);
    }
}
