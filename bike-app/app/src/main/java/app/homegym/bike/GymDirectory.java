package app.homegym.bike;

import java.time.YearMonth;
import java.util.*;
import static app.homegym.bike.RiderProfiles.Profile;

/** The home server's answer, checked before anything changes: its people, and the household's settings. */
final class GymDirectory {
    final String home;
    final List<Profile> members;
    final int monthlyDollars;
    final YearMonth prizeStart;
    /** The household's time zone, or null when the server doesn't say. */
    final String zone;
    private final Map<?, ?> settings;

    GymDirectory(Map<?, ?> reply) {
        if (!Long.valueOf(1).equals(reply.get("version"))) throw new IllegalArgumentException("Incompatible home server");
        home = UUID.fromString((String)reply.get("householdId")).toString();
        settings = (Map<?, ?>)reply.get("settings");
        monthlyDollars = Math.toIntExact((Long)settings.get("monthlyDollars"));
        if (monthlyDollars < 0 || monthlyDollars > 1_000_000) throw new IllegalArgumentException("Invalid prize");
        String start = (String)settings.get("prizeStartMonth");
        prizeStart = start == null ? null : YearMonth.parse(start);
        if (monthlyDollars > 0 && (prizeStart == null || prizeStart.getYear() < 2000 || prizeStart.getYear() > 9999))
            throw new IllegalArgumentException("Invalid prize month");
        Object named = reply.get("timeZone");
        zone = named instanceof String && HomeTime.parse((String)named) != null ? (String)named : null;
        List<Profile> list = new ArrayList<>();
        Set<String> names = new HashSet<>();
        for (Object item : (List<?>)reply.get("profiles")) {
            Map<?, ?> row = (Map<?, ?>)item;
            String key = (String)row.get("key");
            if (key == null || !key.matches("p[0-9a-f]{32}")) throw new IllegalArgumentException("Invalid rider key");
            int slot = row.containsKey("bikeSlot") ? Math.toIntExact((Long)row.get("bikeSlot")) : -1;
            String name = unique((String)row.get("name"), names);
            int color = nearestColor((String)row.get("color"), list.size());
            list.add(new Profile(key, name, color, slot, false, key));
        }
        if (list.isEmpty() || list.size() > 32) throw new IllegalArgumentException("Check the bike's rider access");
        // Enforce key and slot uniqueness before showing any choices or changing anything.
        members = new ArrayList<>(new RiderProfiles(list).all.values());
    }

    /** Newly paired riders get a fresh local ID unless the user explicitly selects an existing one.
     * Refresh uses precisely the persisted links. Even a matching remote ID may not claim a local profile. */
    RiderProfiles merge(RiderProfiles local, Map<String, String> approved) {
        List<Profile> result = new ArrayList<>();
        Set<String> linked = new HashSet<>(), names = new HashSet<>();
        for (Profile member : members) {
            String id = approved.get(member.id);
            if (id == null) continue;
            if (!local.all.containsKey(id) || !linked.add(id))
                throw new IllegalArgumentException("Choose a different bike profile for each rider");
        }
        for (Profile p : local.all.values()) {
            if (linked.contains(p.id)) continue;
            // An unlinked profile keeps all history. Only the server assigns Watch slots while paired.
            result.add(new Profile(p.id, p.name, p.color, -1, p.hidden));
            names.add(p.name.toUpperCase(Locale.ROOT));
        }
        for (Profile p : members) {
            String id = approved.get(p.id);
            if (id == null) id = RiderProfiles.newId();
            result.add(new Profile(id, unique(p.name, names), p.color, p.slot, false, p.id));
        }
        return new RiderProfiles(result);
    }

    static RiderProfiles detach(RiderProfiles local) {
        if (local.gym.isEmpty()) return local;
        List<Profile> result = new ArrayList<>();
        for (Profile p : local.all.values()) result.add(new Profile(p.id, p.name, p.color, -1, p.hidden));
        return new RiderProfiles(result);
    }

    Object setting(String group, String key) {
        Object values = settings.get(group);
        return values instanceof Map ? ((Map<?, ?>)values).get(key) : null;
    }

    private static String unique(String label, Set<String> taken) {
        String clean = label.replaceAll("[\\s\\p{Z}]+", " ").trim();
        for (int i = 1;; i++) {
            String suffix = i == 1 ? "" : " (" + i + ")";
            int count = Math.min(clean.codePointCount(0, clean.length()), RiderProfiles.MAX_NAME - suffix.length());
            String name = RiderProfiles.clean(clean.substring(0, clean.offsetByCodePoints(0, count)).trim() + suffix);
            if (taken.add(name.toUpperCase(Locale.ROOT))) return name;
        }
    }

    private static int nearestColor(String hex, int index) {
        if (hex == null || !hex.matches("#[a-fA-F0-9]{6}")) return index % RiderProfiles.COLOR_COUNT;
        int rgb = Integer.parseInt(hex.substring(1), 16), best = 0, distance = Integer.MAX_VALUE;
        for (int i = 0; i < RiderProfiles.COLORS.length; i++) {
            int diff = 0;
            for (int shift = 0; shift < 24; shift += 8) {
                int delta = ((rgb >> shift) & 255) - ((RiderProfiles.COLORS[i] >> shift) & 255);
                diff += delta * delta;
            }
            if (diff < distance) { distance = diff; best = i; }
        }
        return best;
    }
}
