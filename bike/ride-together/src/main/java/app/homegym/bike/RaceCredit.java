package app.homegym.bike;

import java.util.Map;
import java.util.function.Function;

/** An explicit, ride-specific estimate. It never supplies heart samples or challenge zone time. */
final class RaceCredit {
    static final String LOCAL = "estimated_race_points_hundredths";
    static final String FIELD = "estimatedRacePointsHundredths";
    private RaceCredit() {}

    private static boolean unmonitored(Function<String,Object> row) {
        return row.apply("heart_ms") == null && row.apply("average_heart") == null && row.apply("max_heart") == null
                && row.apply("zone_ms") == null && row.apply("zone_max_heart") == null;
    }

    static long stored(Function<String,Object> row) {
        Object amount = row.apply(LOCAL);
        if (!(amount instanceof Integer || amount instanceof Long) || !unmonitored(row)
                || !(row.apply("duration_ms") instanceof Number duration)) return 0;
        return ZoneScore.validEstimate(((Number)amount).longValue(), duration.longValue());
    }

    /** The existing backup's summary field carries either real data or this one estimate, never both. */
    static long fromCloud(String summary, long duration) {
        if (!summary.contains(FIELD)) return 0;
        try {
            if (Json.parse(summary) instanceof Map<?,?> fields && fields.size() == 1 &&
                    fields.get(FIELD) instanceof Long amount) return ZoneScore.validEstimate(amount, duration);
        } catch (IllegalArgumentException malformed) {
            return 0;
        }
        return 0;
    }

    /** Null leaves the local row alone. Zero removes a withdrawn credit. */
    static Long change(Function<String,Object> local, String id, Function<String,Object> cloud) {
        String summary = cloud.apply("heart") instanceof String text ? text : "";
        if (local.apply(LOCAL) == null && !summary.contains(FIELD)) return null;
        if (!unmonitored(local) || !ChartZones.sameRide(local, id, cloud)) return null;
        long value = fromCloud(summary, ((Number)local.apply("duration_ms")).longValue());
        if (value == stored(local)) return null;
        return value;
    }
}
