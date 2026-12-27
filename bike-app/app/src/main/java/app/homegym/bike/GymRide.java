package app.homegym.bike;

import java.util.*;
import java.util.function.Function;

/** The only data sent off this bike. No URLs, diagnostics, locations or raw sensor traces. */
final class GymRide {
    private GymRide() {}

    static Map<String, Object> summary(Function<String, Object> read, String owner) {
        String title = label(read.apply("title"), "Free ride", 256);
        if (Boolean.TRUE.equals(read.apply("simulated"))) return null;
        String id = (String)read.apply("id");
        long duration = whole(read.apply("duration_ms")), at = whole(read.apply("completed_at_ms"));
        if (id == null || !id.matches("[A-Za-z0-9_-]{1,128}") || duration < 1000 || duration > 86400000 || at <= 0)
            return null;
        Map<String, Object> row = new LinkedHashMap<>();
        row.put("id", id);
        row.put("rider", owner);
        row.put("title", title);
        row.put("mode", label(read.apply("mode"), "free", 40));
        row.put("durationMs", duration);
        row.put("completedAtMs", at);
        row.put("revision", Math.max(1, whole(read.apply("revision"))));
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
        long max = whole(read.apply("zone_max_heart"));
        if (max >= 120 && max <= 230) row.put("zoneMax", max);
        Object zones = read.apply("zone_ms");
        if (zones instanceof List && ((List<?>)zones).size() == 5) {
            long remaining = duration + 2000;
            List<Long> values = new ArrayList<>();
            for (Object value : (List<?>)zones) {
                long ms = whole(value);
                if (ms < 0 || ms > remaining) return row;
                remaining -= ms;
                values.add(ms);
            }
            row.put("zoneMs", values);
        }
        return row;
    }

    private static long whole(Object value) {
        return value instanceof Number ? ((Number)value).longValue() : -1;
    }

    private static double number(Object value) {
        return value instanceof Number ? ((Number)value).doubleValue() : Double.NaN;
    }

    static String label(Object value, String fallback, int max) {
        if (!(value instanceof String)) return fallback;
        String text = ((String)value).replaceAll("[\\p{C}\\p{Z}\\s]+", " ").trim();
        if (text.isEmpty()) return fallback;
        return text.substring(0, text.offsetByCodePoints(0, Math.min(max, text.codePointCount(0, text.length()))));
    }
}
