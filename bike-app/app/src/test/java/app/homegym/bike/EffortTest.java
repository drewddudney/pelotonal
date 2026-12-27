package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** Heart zones and the max heart rate they need. */
public class EffortTest {
    @Test public void withoutAMaxHeartRateThereAreNoZonesAndNoPoints() {
        assertEquals(0, Effort.zone(150, 0));
        RideEngine engine = new RideEngine();
        engine.resume(0);
        for (int t = 0; t <= 60000; t += 1000) engine.heart(t, 150);
        engine.advance(60000);
        assertTrue("the heart rate itself is kept", engine.heartMs > 50000);
        assertArrayEquals(new long[5], engine.zoneMs);
        assertEquals(0, RaceMath.liveScore(Leaderboard.Metric.POINTS, engine));
    }

    @Test public void zonesFollowTheRidersOwnMaximum() {
        assertEquals(1, Effort.zone(120, 200));
        assertEquals(2, Effort.zone(130, 200));
        assertEquals(3, Effort.zone(150, 200));
        assertEquals(4, Effort.zone(170, 200));
        assertEquals(5, Effort.zone(190, 200));
        assertEquals("130–149 bpm", Effort.zoneRange(2, 200));
        assertEquals("under 130 bpm", Effort.zoneRange(1, 200));
    }

    @Test public void anAgeGivesARoughMaximum() {
        assertEquals(180, HeartSheet.fromAge(40));
        assertEquals(0, HeartSheet.fromAge(0));
        assertEquals(0, HeartSheet.fromAge(5));
        assertEquals(0, HeartSheet.fromAge(140));
        for (int age = 10; age <= 100; age++) assertTrue(Effort.validMax(HeartSheet.fromAge(age)));
    }

    @Test public void impossibleReadingsAreIgnored() {
        for (double bpm : new double[]{0, 29, 231, Double.NaN, Double.POSITIVE_INFINITY}) assertEquals(0, Effort.zone(bpm, 190));
        assertFalse(Effort.validMax(119));
        assertFalse(Effort.validMax(231));
    }
}
