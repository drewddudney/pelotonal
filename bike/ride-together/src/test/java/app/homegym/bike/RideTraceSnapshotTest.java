package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import java.util.Base64;
import java.util.List;
import org.junit.Test;
import static org.junit.Assert.*;

public class RideTraceSnapshotTest {
    @Test public void syncAndChartReadTheRideCoreRawDeflateFixture() {
        // The same bytes as TraceCodecTests.testInflatesStandardRawDeflate on iPhone.
        byte[] encoded = Base64.getDecoder().decode("HY1BDoIwEEWvYv56TNpqE9MDuOMEhAUJgxKgmHaqRsLdHVi+9/+fWfFGsIQs/ELwhIhwJXQltTIsscqa3owxhA9CbZ0hT7FME52dbwjPpPZgezHk1MxtGnVUrxAEnY0IyPyYOQo0XTpW0SdmJRlk2vGueEqDRpte+C2Rq/Z7PCb0RUrS0ordbNsf");
        assertEquals(4, RideTrace.validatedPointCount(encoded));
        RideTrace chart = RideTrace.decode(encoded);
        assertEquals(4, chart.count());
        assertEquals(125, chart.value(RideTrace.POWER, 1));
        assertEquals(RideTrace.MISSING, chart.value(RideTrace.POWER, 2));
        assertEquals(100, chart.value(RideTrace.POWER, 3));
        assertEquals(132, chart.value(RideTrace.HEART, 2));
        assertEquals(180, chart.zoneMax);
        assertEquals("Free ride", chart.marks.get(0).title);
    }

    @Test public void syncChecksChannelValuesMarksAndZonesBeforeAcceptingAChart() {
        for (String field : List.of("\"w\":[42,1.2]", "\"rpm\":[null,false]", "\"zoneMs\":[0,1,2,3,4.2]",
                "\"marks\":[{\"t\":0,\"k\":\"pause\",\"d\":\"bad\"}]", "\"zoneMax\":true", "\"step\":7")) {
            String json = "{\"v\":1,\"n\":2," + field + "}";
            byte[] bytes = RideTrace.deflate(json.getBytes(StandardCharsets.UTF_8));
            assertThrows(field, IllegalArgumentException.class, () -> RideTrace.validatedPointCount(bytes));
            assertThrows(field, IllegalArgumentException.class, () -> RideTrace.decode(bytes));
        }
    }

    @Test public void durationCanExtendTheSeriesAndRecordingCanResumeAfterAGap() {
        String json = "{\"v\":1,\"n\":80,\"durationMs\":405001,\"rpm\":[81,null,2]}";
        byte[] bytes = RideTrace.deflate(json.getBytes(StandardCharsets.UTF_8));
        assertEquals(82, RideTrace.validatedPointCount(bytes));
        RideTrace chart = RideTrace.decode(bytes);
        assertEquals(82, chart.count());
        chart.bike(410000, 110, 90, 25);
        assertEquals(83, chart.count());
        assertEquals(83, chart.value(RideTrace.CADENCE, 2));
        assertEquals(RideTrace.MISSING, chart.value(RideTrace.CADENCE, 81));
        assertEquals(90, chart.value(RideTrace.CADENCE, 82));
    }

    @Test public void checkpointCannotSeeLaterReadingsMarksOrFinish() {
        RideTrace trace = new RideTrace();
        trace.segment(0, "free", "Ride");
        trace.bike(0, 80, 60, 25);
        trace.heart(0, 130);
        byte[] expected = trace.encode();
        RideTrace.Snapshot snapshot = trace.snapshot();

        trace.bike(1000, 150, 75, 35);
        trace.paused(1200, 8000);
        trace.finish(50000, 180, new long[]{0, 30000, 20000, 0, 0});

        assertArrayEquals(expected, snapshot.encode());
        assertEquals(80, RideTrace.decode(snapshot.encode()).value(RideTrace.POWER, 0));
        assertEquals(115, trace.stats(RideTrace.POWER).average, 0);
    }

    @Test public void statsUseRoundedBucketsAndIgnoreGapsAndTrailingSilence() {
        RideTrace trace = new RideTrace();
        trace.bike(0, 0, 0, 0);
        trace.bike(10000, 60, 70, 40);
        trace.bike(11000, 61, 70, 40);
        trace.finish(30000, 0, null);
        RideTrace restored = RideTrace.decode(trace.encode());

        assertEquals(6, restored.count());
        assertEquals(RideTrace.MISSING, restored.value(RideTrace.POWER, 1));
        assertEquals(RideTrace.MISSING, restored.value(RideTrace.POWER, 5));
        RideTrace.ChannelStats watts = restored.stats(RideTrace.POWER);
        assertEquals(2, watts.count);
        assertEquals(0, watts.min);
        assertEquals(61, watts.max);
        assertEquals(30.5, watts.average, 0);
        RideTrace.ChannelStats heart = restored.stats(RideTrace.HEART);
        assertEquals(0, heart.count);
        assertEquals(RideTrace.MISSING, heart.min);
        assertEquals(RideTrace.MISSING, heart.max);
        assertTrue(Double.isNaN(heart.average));
    }

    @Test public void restoringAnOlderChartAfterAHandoffKeepsOnlySharedData() {
        RideTrace trace = new RideTrace();
        trace.segment(0, "free", "Ride");
        trace.bike(0, 150, 80, 40);
        trace.heart(0, 172);
        trace.paused(5000, 10000);
        trace.finish(25000, 180, new long[]{0, 0, 0, 0, 25000});
        for (String earlier : List.of("", "previous")) {
            RideTrace.Snapshot pending = trace.snapshot(earlier);
            RideTrace recovered = RideTrace.restoreCheckpoint(pending.encode(), "current");
            assertEquals(150, recovered.value(RideTrace.POWER, 0));
            assertEquals(80, recovered.value(RideTrace.CADENCE, 0));
            assertEquals(40, recovered.value(RideTrace.RESISTANCE, 0));
            assertEquals(25000, recovered.durationMs);
            assertEquals(2, recovered.marks.size());
            assertEquals("Ride", recovered.marks.get(0).title);
            assertFalse(recovered.has(RideTrace.HEART));
            assertNull(recovered.zoneTimes());
            assertEquals(0, recovered.zoneMax);
            recovered.heart(25000, 112);
            assertEquals(112, recovered.stats(RideTrace.HEART).max);
        }
    }

    @Test public void onlyMatchingCheckpointsRecoverHeartAndHistoryNeverExportsTheHandoffId() {
        RideTrace trace = new RideTrace();
        trace.heart(0, 112);
        trace.finish(25000, 180, new long[]{0, 25000, 0, 0, 0});
        byte[] original = trace.encode();
        assertArrayEquals(original, trace.snapshot("").encode());
        for (String current : List.of("", "second")) {
            byte[] checkpoint = trace.snapshot(current).encode();
            RideTrace recovered = RideTrace.restoreCheckpoint(checkpoint, current);
            assertEquals(112, recovered.value(RideTrace.HEART, 0));
            assertArrayEquals(trace.zoneTimes(), recovered.zoneTimes());
            assertArrayEquals(original, recovered.encode());
            if (!current.isEmpty()) {
                assertFalse(RideTrace.restoreCheckpoint(checkpoint, "").has(RideTrace.HEART));
            }
        }
    }

    @Test public void aHandoffAfterAnUncommittedSaveForgetsTheFirstRidersZones() {
        RideTrace trace = new RideTrace();
        trace.bike(0, 150, 80, 40);
        trace.heart(0, 172);
        trace.finish(25000, 180, new long[]{0, 0, 0, 0, 25000});
        trace.forget(RideTrace.HEART);
        RideTrace restored = RideTrace.decode(trace.encode());
        assertEquals(150, restored.value(RideTrace.POWER, 0));
        assertFalse(restored.has(RideTrace.HEART));
        assertNull(restored.zoneTimes());
        assertEquals(0, restored.zoneMax);
    }

    @Test public void aRideHandedOverKeepsItsPowerAndForgetsTheFirstHeart() {
        RideTrace trace = new RideTrace();
        for (int t = 0; t < 20000; t += 1000) {
            trace.bike(t, 150, 80, 40);
            trace.heart(t, 172);
        }
        trace.forget(RideTrace.HEART);
        for (int t = 20000; t < 30000; t += 1000) {
            trace.bike(t, 120, 80, 40);
            trace.heart(t, 112);
        }
        trace.finish(30000, 0, null);
        RideTrace restored = RideTrace.decode(trace.encode());

        assertEquals(150, restored.value(RideTrace.POWER, 0));
        assertEquals(RideTrace.MISSING, restored.value(RideTrace.HEART, 3));
        assertEquals(112, restored.value(RideTrace.HEART, 4));
        assertEquals(112, restored.stats(RideTrace.HEART).max);
    }
}
