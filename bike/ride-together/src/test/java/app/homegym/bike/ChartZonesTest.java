package app.homegym.bike;

import java.util.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class ChartZonesTest {
    private final Map<String,Object> local = new HashMap<>(Map.of(
            "id","ride-1", "rider","member-7", "duration_ms",12_250, "completed_at_ms",1_800_000_000_000L,
            "heart_ms",7_250, "average_heart",145, "max_heart",170));
    private final Map<String,Object> cloud = new HashMap<>(Map.of(
            "source","bike", "deleted",0L, "rider","member-7", "durationMs",12_250L, "completedAt",1_800_000_000_000L));
    private final Map<String,Object> heart = new HashMap<>(Map.of(
            "ms",7_250, "avg",145, "max",170, "zoneMax",200, "zoneSource","chart-v1",
            "zones",List.of(0,5_000,0,2_250,0)));

    private ChartZones match() {
        cloud.put("heart",Json.stringify(heart));
        return ChartZones.matching(local::get,"ride-1",cloud::get);
    }

    @Test public void restoresPartialFinalBucketWithoutFillingGapsAndOnlyOnce() {
        RideTrace trace = new RideTrace();
        trace.heart(1_000, 140);
        trace.heart(11_000, 170);
        trace.finish(12_250, 200, null);
        ChartZones recovery = match();
        assertNotNull(recovery);
        assertEquals(200, recovery.maxHeart);
        assertArrayEquals(new long[]{0,5000,0,2250,0}, recovery.times);
        assertArrayEquals(trace.zoneTimes(),recovery.times);
        assertEquals(14, ZoneScore.points(recovery.times,trace.durationMs));
        assertFalse(local.containsKey("zone_ms"));
        local.put("zone_ms",recovery.times);
        assertNull(match());
    }

    @Test public void onlyLiveLinkedRidesAlreadyPresentOnBothSidesCanBeRepaired() {
        Set<String> saved = Set.of("match","local","deleted","tombstone","hidden");
        SyncPlan plan = SyncPlan.plan(saved,Set.of("tombstone"),
                Map.of("match",false,"deleted",true,"tombstone",false,"hidden",false,"restore",false),
                Set.of("hidden"));
        assertEquals(Set.of("match"),plan.shared);
        assertEquals(Set.of("deleted","tombstone"),plan.removeLocally);
        assertEquals(Set.of("tombstone"),plan.uploadDeletions);
        assertEquals(Set.of("restore"),plan.addFromCloud);
    }

    @Test public void neverReplacesOriginalZonesOrCrossesRidersOrSessions() {
        assertNotNull(match());
        assertNull(ChartZones.matching(local::get,"wrong",cloud::get));
        for(String key:List.of("rider","completed_at_ms","duration_ms","heart_ms","average_heart","max_heart",
                "zone_ms","zone_max_heart","qa_sample","qa_simulated")){
            Object prior=local.put(key,key.startsWith("qa_")?true:1);
            assertNull(key,match());
            local.put(key,prior);
        }
        assertNotNull(match());
        cloud.put("deleted",1L);
        assertNull(match());
    }

    @Test public void invalidZoneSummariesAndUnmarkedChangesStayOut() {
        for (List<?> times:List.of(List.of(0,0,0,0),List.of(0,0,0,0,0),List.of(0,-1,0,0,2),
                List.of(0,10.5,0,0,1),List.of(1,Long.MAX_VALUE,0,0,0),List.of(0,0,0,0,12_251))) {
            heart.put("zones",times);
            assertNull(match());
        }
        heart.put("zones",List.of(0,5_000,0,2_250,0));
        for (long max: new long[]{119,231,Long.MIN_VALUE+200,Long.MAX_VALUE}) {
            heart.put("zoneMax",max);
            assertNull(match());
        }
        heart.put("zoneMax",200);
        heart.remove("zoneSource");
        assertNull(match());
        cloud.put("heart","{bad chart-v1");
        assertNull(ChartZones.matching(local::get,"ride-1",cloud::get));
    }
}
