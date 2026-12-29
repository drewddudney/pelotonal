package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.*;
import static app.homegym.bike.HomeAnswer.Person;
import static app.homegym.bike.RiderProfiles.Profile;

/**
 * Which rider of this bike is which person of the home, and how the home's people become riders. Rides, goals and pictures on the bike
 * belong to its own ids, so a match never comes from a name: it's the id an older app of this home stored, a link made here before, or
 * what {@link #id} makes of the server's key. Whoever isn't in the home stays on the bike as a guest, with all of their rides.
 */
final class HomeRiders {
    private HomeRiders() {}

    /** The id a person gets on a bike that never knew them. The same home always gives the same one. */
    static String id(String home, String key) {
        try {
            return "p" + RideHex.prefix(MessageDigest.getInstance("SHA-256").digest((home + "\n" + key).getBytes(StandardCharsets.UTF_8)), 16);
        } catch (NoSuchAlgorithmException never) { throw new IllegalStateException(never); }
    }

    /**
     * The home's people by this bike's ids.
     * @param own the riders this build knows of its own home, whether they're on the bike yet or not
     */
    static Map<String, Person> match(HomeAnswer answer, RiderProfiles now, Collection<String> own) {
        Map<String, Person> out = new LinkedHashMap<>();
        for (Person p : answer.people) {
            String id = !p.icloud.isEmpty() && (now.all.containsKey(p.icloud) || answer.modern() && own.contains(p.icloud)) ? p.icloud
                    : now.gym.containsKey(p.key) ? now.gym.get(p.key) : answer.modern() ? id(answer.home, p.key) : null;
            if (id != null) out.putIfAbsent(id, p);
        }
        return out;
    }

    /** Riders of this bike that nobody of the home was matched to. Only their owners know whether they're somebody new to it. */
    static List<Profile> strangers(HomeAnswer answer, RiderProfiles now, Collection<String> own) {
        Map<String, Person> here = match(answer, now, own);
        List<Profile> out = new ArrayList<>();
        for (Profile p : now.all.values()) if (!here.containsKey(p.id)) out.add(p);
        return out;
    }

    /** The home's people this bike has no rider for yet. */
    static List<Person> newcomers(HomeAnswer answer, RiderProfiles now, Collection<String> own) {
        List<Person> out = new ArrayList<>();
        match(answer, now, own).forEach((id, p) -> { if (!now.all.containsKey(id)) out.add(p); });
        return out;
    }

    /** The bike's riders with the links their owners chose: a person's key and the rider they are here. */
    static RiderProfiles link(RiderProfiles now, Map<String, String> chosen) {
        LinkedHashMap<String, Profile> all = new LinkedHashMap<>(now.all);
        chosen.forEach((key, id) -> {
            Profile p = all.get(id);
            if (p == null || !key.equals(p.gymKey) && now.gym.containsKey(key)) throw new IllegalArgumentException("Choose another profile");
            all.put(id, p.with(p.slot, p.hidden, key));
        });
        return new RiderProfiles(all.values());
    }

    /**
     * This bike's riders with the names and exact colors of the home, and with everybody who lives there. A server that sends no
     * settings only dresses the riders it matches. The same object when nothing changes.
     */
    static RiderProfiles dress(RiderProfiles now, HomeAnswer answer, Map<String, Person> here) {
        LinkedHashMap<String, Profile> all = new LinkedHashMap<>(now.all);
        if (answer.modern()) join(all, answer, here);
        RiderProfiles known = new RiderProfiles(all.values());
        Map<String, String> names = names(known, here);
        here.forEach((id, person) -> {
            Profile p = all.get(id);
            if (p == null) return;
            if (p.tint() != person.color) p = p.tinted(person.color);
            all.put(id, new Profile(id, names.get(id), p.color, p.slot, p.hidden, p.gymKey, p.exact));
        });
        RiderProfiles next = new RiderProfiles(all.values());
        return next.encode().equals(now.encode()) ? now : next;
    }

    /** New people come, whoever left the home stays as a guest, and the home says whose Watch is which. */
    private static void join(Map<String, Profile> all, HomeAnswer answer, Map<String, Person> here) {
        Set<String> keys = new HashSet<>(), names = new HashSet<>();
        Map<Integer, String> slots = new HashMap<>();
        for (Person p : answer.people) keys.add(p.key);
        here.forEach((id, p) -> { if (p.slot >= 0) slots.put(p.slot, id); });
        for (Profile p : new ArrayList<>(all.values())) {
            names.add(p.name.toUpperCase(Locale.ROOT));
            Person person = here.get(p.id);
            // Somebody the home knows by the id of an older app needs no link: that id is the link.
            String key = person != null && !person.icloud.equals(p.id) ? person.key : p.gymKey != null && !keys.contains(p.gymKey) ? null : p.gymKey;
            // Until somebody sets a Watch in My Gym, this bike's own places hold.
            int slot = slots.isEmpty() ? p.slot : person != null ? person.slot : slots.containsKey(p.slot) ? RiderProfiles.NO_SLOT : p.slot;
            all.put(p.id, p.with(slot, p.hidden, key));
        }
        here.forEach((id, person) -> {
            if (all.containsKey(id)) return;
            String name = unique(person.name, names, all.size() + 1);
            all.put(id, new Profile(id, name, 0, person.slot, false, person.icloud.equals(id) ? null : person.key).tinted(person.color));
        });
    }

    private static String unique(String wanted, Set<String> taken, int number) {
        String name = name(wanted, "Rider " + number);
        for (int i = 2; !taken.add(name.toUpperCase(Locale.ROOT)); i++) {
            String more = " (" + i + ")", start = name(wanted, "Rider " + number);
            int letters = Math.min(start.codePointCount(0, start.length()), RiderProfiles.MAX_NAME - more.length());
            name = start.substring(0, start.offsetByCodePoints(0, letters)).trim() + more;
        }
        return name;
    }

    /** Everybody's new name. Whose is taken on this bike, by a guest for example, keeps the old one, and that alone. */
    private static Map<String, String> names(RiderProfiles now, Map<String, Person> here) {
        Map<String, String> names = new HashMap<>();
        for (Profile p : now.all.values()) names.put(p.id, here.containsKey(p.id) ? name(here.get(p.id).name, p.name) : p.name);
        for (boolean moved = true; moved;) {
            moved = false;
            Map<String, Integer> often = new HashMap<>();
            for (String name : names.values()) often.merge(name.toUpperCase(Locale.ROOT), 1, Integer::sum);
            // An old name somebody goes back to may be another's new one: look again.
            for (Profile p : now.all.values())
                if (often.get(names.get(p.id).toUpperCase(Locale.ROOT)) > 1 && !p.name.equals(names.put(p.id, p.name))) moved = true;
        }
        return names;
    }

    /** A name as long as this bike shows one, or the old one when nothing of it can be shown. */
    private static String name(String name, String old) {
        int letters = Math.min(RiderProfiles.MAX_NAME, name.codePointCount(0, name.length()));
        try { return RiderProfiles.clean(name.substring(0, name.offsetByCodePoints(0, letters))); }
        catch (IllegalArgumentException odd) { return old; }
    }
}
