package app.homegym.bike;

import java.util.List;
import java.util.Map;
import java.util.function.Function;

/** A confirmed chart recovery may fill a missing zone summary on the same saved ride. */
final class ChartZones {
    static final String SOURCE = "chart-v1";
    final int maxHeart;
    final long[] times;

    private ChartZones(int maxHeart, long[] times) {
        this.maxHeart = maxHeart;
        this.times = times;
    }

    /** Score corrections are only eligible on the very same unzoned, linked bike ride. */
    static boolean sameRide(Function<String, Object> local, String id, Function<String, Object> cloud) {
        if (local.apply("zone_ms") != null || local.apply("zone_max_heart") != null ||
                Boolean.TRUE.equals(local.apply("qa_sample")) || Boolean.TRUE.equals(local.apply("qa_simulated")) ||
                id.isEmpty() || !id.equals(local.apply("id")) || !"bike".equals(cloud.apply("source")) ||
                whole(cloud.apply("deleted")) != 0) return false;
        Object owner = local.apply("rider");
        if (!(owner instanceof String rider) || rider.isEmpty() || !rider.equals(cloud.apply("rider"))) return false;
        long duration = whole(local.apply("duration_ms")), at = whole(local.apply("completed_at_ms"));
        return duration >= 1000 && duration <= 86_400_000 && duration == whole(cloud.apply("durationMs")) &&
                at > 0 && at == whole(cloud.apply("completedAt"));
    }

    /** Both the stable ride identity and the original heart readings must still agree. */
    static ChartZones matching(Function<String, Object> local, String id, Function<String, Object> cloud) {
        if (!(cloud.apply("heart") instanceof String json) || !json.contains(SOURCE)) return null;
        if (!sameRide(local, id, cloud)) return null;
        long duration = whole(local.apply("duration_ms"));
        try {
            if (!(Json.parse(json) instanceof Map<?, ?> heart) || !SOURCE.equals(heart.get("zoneSource"))) return null;
            long heard = whole(heart.get("ms")), average = whole(heart.get("avg")), peak = whole(heart.get("max"));
            if (heard <= 0 || heard > duration || heard != whole(local.apply("heart_ms")) ||
                    !Effort.validHeart(average) || average != whole(local.apply("average_heart")) ||
                    !Effort.validHeart(peak) || peak < average || peak != whole(local.apply("max_heart"))) return null;
            long reference = whole(heart.get("zoneMax"));
            if (reference <= 0 || reference > Integer.MAX_VALUE || !Effort.validMax((int)reference) ||
                    !(heart.get("zones") instanceof List<?> list) || list.size() != 5) return null;
            long[] times = new long[5];
            long remaining = duration;
            for (int i = 0; i < times.length; i++) {
                long ms = whole(list.get(i));
                if (ms < 0 || ms > remaining) return null;
                times[i] = ms;
                remaining -= ms;
            }
            return remaining == duration ? null : new ChartZones((int)reference, times);
        } catch (IllegalArgumentException malformed) {
            return null;
        }
    }

    private static long whole(Object value) {
        return value instanceof Long || value instanceof Integer ? ((Number)value).longValue() : -1;
    }
}
