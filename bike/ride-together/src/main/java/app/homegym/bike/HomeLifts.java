package app.homegym.bike;

import java.time.LocalDate;
import java.util.*;

/**
 * The days on which each rider of this bike trained on another machine of the gym, as the home's server told them. It knows this
 * week for certain and a few workouts before it. What was heard once stays, so that History can mark earlier weeks too.
 */
final class HomeLifts {
    private final Map<String, TreeSet<String>> days = new TreeMap<>();

    /** Monday to Sunday: whether there was a workout. */
    boolean[] week(String rider, LocalDate monday) {
        boolean[] out = new boolean[7];
        Set<String> known = days.getOrDefault(rider, new TreeSet<>());
        for (int i = 0; i < 7; i++) out[i] = known.contains(monday.plusDays(i).toString());
        return out;
    }

    /** Takes in a week of the server. True when a day came or went. Anything odd in it teaches nothing. */
    boolean learn(String rider, Object week) {
        if (!(week instanceof Map)) return false;
        Map<?, ?> w = (Map<?, ?>)week;
        Map<?, ?> marks = w.get("marks") instanceof Map ? (Map<?, ?>)w.get("marks") : Collections.emptyMap();
        TreeSet<String> before = days.getOrDefault(rider, new TreeSet<>()), now = new TreeSet<>(before);
        boolean certain = certain(w);
        for (Map<?, ?> day : rows(w.get("days"))) {
            String date = date(day.get("date"));
            if (date == null) continue;
            boolean other = false;
            if (day.get("kinds") instanceof List) for (Object kind : (List<?>)day.get("kinds")) other |= other(marks, kind);
            if (other) now.add(date);
            else if (certain) now.remove(date);
        }
        for (Map<?, ?> workout : rows(w.get("recent"))) {
            String date = date(workout.get("at"));
            if (date != null && other(marks, workout.get("kind"))) now.add(date);
        }
        if (now.equals(before)) return false;
        days.put(rider, now);
        return true;
    }

    /** Rides are this bike's own business: it knows them better than the server. */
    private static boolean other(Map<?, ?> marks, Object kind) { return marks.containsKey(kind) && !"ride".equals(marks.get(kind)); }

    /** A dash for a figure says that the server doesn't know those workouts right now: then no day has lost its own. */
    private static boolean certain(Map<?, ?> week) {
        for (Map<?, ?> figure : rows(week.get("figures"))) if ("—".equals(figure.get("text"))) return false;
        return true;
    }

    private static List<Map<?, ?>> rows(Object value) {
        List<Map<?, ?>> out = new ArrayList<>();
        if (value instanceof List) for (Object row : (List<?>)value) if (row instanceof Map) out.add((Map<?, ?>)row);
        return out;
    }

    /** The day in "2026-12-28" and in "2026-12-28T06:40:00-05:00", which is told in the time of this home. */
    private static String date(Object value) {
        if (!(value instanceof String) || ((String)value).length() < 10) return null;
        try { return LocalDate.parse(((String)value).substring(0, 10)).toString(); }
        catch (java.time.DateTimeException odd) { return null; }
    }

    String encode() { return Json.stringify(days); }

    static HomeLifts decode(String saved) {
        HomeLifts out = new HomeLifts();
        Object parsed;
        try { parsed = Json.parse(saved); } catch (IllegalArgumentException none) { return out; }
        if (parsed instanceof Map) for (Map.Entry<?, ?> e : ((Map<?, ?>)parsed).entrySet()) {
            TreeSet<String> known = new TreeSet<>();
            if (e.getValue() instanceof List) for (Object day : (List<?>)e.getValue()) if (date(day) != null) known.add(date(day));
            if (!known.isEmpty()) out.days.put((String)e.getKey(), known);
        }
        return out;
    }
}
