package app.homegym.bike;

import java.time.LocalDate;
import java.util.*;

/**
 * What the people of a home set, as its server sends it: weekly goals, the race and its months, the red Move rings and what everybody
 * saves for. Goals and savings can also change on this bike, so each side's last word is compared with what they agreed on before.
 */
final class HomeSettings {
    private HomeSettings() {}

    /**
     * What this bike should have now.
     * @param told what the server said before, or null when it never said anything
     * @param theirs what it says now, or null when it says nothing
     * @param others whether something else than this bike can have taken it away there. If not, a server that says nothing any more has
     *     lost it, was put back from an older copy or begins anew: what this bike has stays and goes there again.
     */
    static <T> T settle(T mine, T none, T told, T theirs, boolean others) {
        T now = theirs != null ? theirs : told != null && others ? none : null; // it had one and has none any more
        if (now == null) return mine;
        // A change made here hasn't got there yet and stands. The first time, so does anything this bike already has.
        return mine.equals(told == null ? none : told) ? now : mine;
    }

    /** The race in this bike's own ids. {@code first}: the Monday the challenges began, where the server doesn't say. */
    static Race race(HomeAnswer answer, Map<String, String> ids, LocalDate first, boolean guests) {
        Race race = Race.read(answer.settings.get("race"), ids::get, guests);
        return !race.any() || race.challengesFrom != null || first == null ? race : new Race(race.rules, race.riders, first, guests);
    }

    /** Everybody's months on the Move ring. */
    static List<CalorieRace.Total> moves(HomeAnswer answer, Map<String, String> ids) {
        List<CalorieRace.Total> out = new ArrayList<>();
        if (answer.settings.get("move") instanceof List) for (Object item : (List<?>)answer.settings.get("move")) {
            if (!(item instanceof Map)) continue;
            Map<?, ?> row = (Map<?, ?>)item;
            Long calories = Json.whole(row.get("calories")), at = Json.whole(row.get("at"));
            String rider = row.get("rider") instanceof String ? ids.get(row.get("rider")) : null;
            CalorieRace.Total total = rider == null || calories == null || at == null ? null
                    : CalorieRace.Total.of(rider, String.valueOf(row.get("month")), calories.toString(), at);
            if (total != null) out.add(total);
        }
        return out;
    }

    static Long goal(HomeAnswer answer, String key) {
        Long minutes = Json.whole(part(answer, "goalMinutes").get(key));
        return minutes == null || minutes < 0 || minutes > 10080 ? null : minutes;
    }

    static HomeOutbox.Fund fund(HomeAnswer answer, String key) {
        Object found = part(answer, "funds").get(key);
        if (!(found instanceof Map)) return null;
        Object name = ((Map<?, ?>)found).get("name");
        Long target = Json.whole(((Map<?, ?>)found).get("target"));
        return new HomeOutbox.Fund(name instanceof String ? ((String)name).trim() : "", target == null ? 0 : Math.max(0, target));
    }

    private static Map<?, ?> part(HomeAnswer answer, String name) {
        Object part = answer.settings.get(name);
        return part instanceof Map ? (Map<?, ?>)part : Collections.emptyMap();
    }
}
