package app.homegym.bike;

import java.util.*;
import java.util.function.Function;

/**
 * A ride between this bike and the home's server: what goes there, and what a ride of another bike, or one this bike lost, looks like
 * when it comes back. No addresses of videos, diagnostics or readings leave the bike this way; a ride's chart goes by itself.
 */
final class HomeRide {
    /** Marks a saved ride that came from the server, and one of those whose chart can be had there. */
    static final String FROM_HOME = "from_home", CHART = "home_chart";
    static final String ESTIMATE = "pointEstimate";

    private HomeRide() {}

    /**
     * A saved ride as the server wants it, without its revision, or null when it's not one to send. The other machines and the home's
     * page show its name as it comes. {@code modern}: the server also keeps the figures that only a bike shows.
     */
    static Map<String, Object> session(Function<String, Object> read, String person, boolean modern) {
        String title = label(read.apply("title"), "Free ride", 256);
        if (Boolean.TRUE.equals(read.apply("qa_simulated")) || Boolean.TRUE.equals(read.apply("qa_sample")) ||
                title.startsWith("QA simulated") || title.startsWith("QA sample")) return null;
        String id = read.apply("id") instanceof String ? (String)read.apply("id") : "";
        long duration = whole(read.apply("duration_ms")), at = whole(read.apply("completed_at_ms"));
        if (!id.matches("[A-Za-z0-9_-]{1,128}") || duration < 1000 || duration > 86400000 || at <= 0) return null;
        Map<String, Object> row = new LinkedHashMap<>();
        row.put("id", id);
        row.put("person", person);
        row.put("endedAtMs", at);
        row.put("durationMs", duration);
        row.put("title", RideText.title(title.trim()));
        row.put("mode", label(read.apply("mode"), "free", 40));
        row.put("metrics", metrics(read, duration, modern));
        return row;
    }

    private static Map<String, Object> metrics(Function<String, Object> read, long duration, boolean modern) {
        Map<String, Object> row = new LinkedHashMap<>();
        long measured = whole(read.apply("measured_ms"));
        if (measured > 0 && measured <= duration + 2000) {
            row.put("measuredMs", measured);
            double work = number(read.apply("work_joules"));
            double distance = number(read.apply("distance_m"));
            if (Leaderboard.measured(work, measured, duration)) row.put("workJoules", work);
            if (Leaderboard.measuredDistance(distance, measured, duration)) row.put("distanceMeters", distance);
            double watts = number(read.apply("max_watts")), cadence = number(read.apply("average_cadence"));
            if (watts >= 0 && watts <= 2500) row.put("maxWatts", watts);
            if (cadence >= 0 && cadence <= 250) row.put("averageCadence", cadence);
        }
        long avg = whole(read.apply("average_heart")), peak = whole(read.apply("max_heart"));
        if (Effort.validHeart(avg)) row.put("averageHeart", avg);
        if (Effort.validHeart(peak) && peak >= avg) row.put("maxHeart", peak);
        if (modern) {
            long heard = whole(read.apply("heart_ms")), pedaled = whole(read.apply("pedaling_ms")), estimate = RaceCredit.stored(read);
            if (heard > 0 && heard <= duration + 2000) row.put("heartMs", heard);
            if (pedaled > 0 && pedaled <= duration + 2000) row.put("pedalingMs", pedaled);
            if (estimate > 0) row.put(ESTIMATE, estimate);
        }
        long max = whole(read.apply("zone_max_heart"));
        if (max >= 120 && max <= 230) row.put("zoneMax", max);
        List<Long> zones = zones(read.apply("zone_ms"), duration);
        if (zones != null) row.put("zoneMs", zones);
        return row;
    }

    /** The server's ride as this bike saves one, or null for anything that can't be a ride. Whatever isn't sound in it is left out. */
    static Map<String, Object> saved(Map<?, ?> item, String rider) {
        Long at = Json.whole(item.get("endedAtMs")), duration = Json.whole(item.get("durationMs"));
        Object id = item.get("id");
        if (!(id instanceof String) || !((String)id).matches("[A-Za-z0-9_-]{1,128}") || at == null || at <= 0 ||
                duration == null || duration < 1000 || duration > 86400000) return null;
        Map<?, ?> m = item.get("metrics") instanceof Map ? (Map<?, ?>)item.get("metrics") : Collections.emptyMap();
        Map<String, Object> row = new LinkedHashMap<>();
        row.put("id", id);
        row.put("rider", rider);
        row.put("duration_ms", duration);
        row.put("completed_at_ms", at);
        row.put("title", label(item.get("title"), "Free ride", 256));
        row.put("mode", label(item.get("mode"), "free", 40));
        long measured = whole(m.get("measuredMs"));
        double work = number(m.get("workJoules")), distance = number(m.get("distanceMeters"));
        boolean read = Leaderboard.measured(work, measured, duration);
        row.put("measured_ms", read ? measured : 0L);
        row.put("work_joules", read ? work : 0.0);
        row.put("average_watts", read ? work * 1000 / measured : 0.0);
        row.put("distance_m", Leaderboard.measuredDistance(distance, measured, duration) ? distance : 0.0);
        double cadence = number(m.get("averageCadence")), watts = number(m.get("maxWatts"));
        if (cadence >= 0 && cadence <= 250) row.put("average_cadence", cadence);
        if (watts >= 0 && watts <= 2500) row.put("max_watts", watts);
        if (read && work > 0) row.put("calories_kcal", Math.round(Effort.calories(work)));
        long pedaled = whole(m.get("pedalingMs"));
        if (pedaled > 0 && pedaled <= duration + 2000) row.put("pedaling_ms", pedaled);
        long avg = whole(m.get("averageHeart")), peak = whole(m.get("maxHeart"));
        if (Effort.validHeart(avg)) {
            List<Long> zones = zones(m.get("zoneMs"), duration);
            long heard = whole(m.get("heartMs")), sum = 0;
            if (zones != null) for (long zone : zones) sum += zone;
            // Another app may not say for how long it heard a pulse. The zones know, or else it was the whole ride.
            row.put("heart_ms", Math.min(duration, heard > 0 ? heard : sum > 0 ? sum : duration));
            row.put("average_heart", avg);
            row.put("max_heart", Effort.validHeart(peak) && peak >= avg ? peak : avg);
            long max = whole(m.get("zoneMax"));
            if (zones != null && Effort.validMax((int)max)) {
                row.put("zone_ms", zones);
                row.put("zone_max_heart", max);
            }
        } else {
            long estimate = ZoneScore.validEstimate(whole(m.get(ESTIMATE)), duration);
            if (estimate > 0) row.put(RaceCredit.LOCAL, estimate);
        }
        row.put("revision", Math.max(1, whole(item.get("revision"))));
        row.put(FROM_HOME, true);
        if (Boolean.TRUE.equals(item.get("trace"))) row.put(CHART, true);
        return row;
    }

    /** Time in the five zones, or null unless it can all have been in this ride. */
    private static List<Long> zones(Object value, long duration) {
        if (!(value instanceof List) || ((List<?>)value).size() != 5) return null;
        long left = duration + 2000;
        List<Long> out = new ArrayList<>();
        for (Object part : (List<?>)value) {
            long ms = whole(part);
            if (ms < 0 || ms > left) return null;
            left -= ms;
            out.add(ms);
        }
        return out;
    }

    private static long whole(Object value) { return value instanceof Number ? ((Number)value).longValue() : -1; }
    private static double number(Object value) { return value instanceof Number ? ((Number)value).doubleValue() : Double.NaN; }

    private static String label(Object value, String fallback, int max) {
        if (!(value instanceof String)) return fallback;
        String text = ((String)value).replaceAll("[\\p{C}\\p{Z}\\s]+", " ").trim();
        if (text.isEmpty()) return fallback;
        return text.substring(0, text.offsetByCodePoints(0, Math.min(max, text.codePointCount(0, text.length()))));
    }
}
