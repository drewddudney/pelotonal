package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class RoadSpeedTest {
    @Test public void noPowerIsStandingStill() {
        for (double w : new double[]{0, -5, Double.NaN, Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY}) assertEquals(0, RoadSpeed.metersPerSecond(w), 0);
    }
    @Test public void theSpeedTakesExactlyThatPower() {
        for (double w = .1; w <= 2500; w += .7) assertEquals(w, RoadSpeed.power(RoadSpeed.metersPerSecond(w)), 1e-6);
    }
    @Test public void morePowerIsAlwaysFaster() {
        double before = 0;
        for (double w = .5; w <= 2500; w += .5) {
            double v = RoadSpeed.metersPerSecond(w);
            assertTrue(v > before);
            before = v;
        }
    }
    @Test public void everydayPowersGiveEverydaySpeeds() {
        assertEquals(16.3, RoadSpeed.mph(100), .1);
        assertEquals(21.3, RoadSpeed.mph(200), .1);
        assertEquals(24.7, RoadSpeed.mph(300), .1);
        assertTrue(RoadSpeed.FASTEST > 20 && RoadSpeed.FASTEST < 25);
    }
    @Test public void anHourAtAHundredFiftyWattsMeasuresItsDistance() {
        RideEngine e = new RideEngine();
        e.resume(0);
        for (long t = 0; t < 3_600_000; t += 1000) e.sample(t, 150, 85);
        e.pause(3_600_000);
        assertEquals(RoadSpeed.metersPerSecond(150) * 3600, e.distanceMeters, .01);
        assertTrue(Leaderboard.measuredDistance(e.distanceMeters, e.measuredMs, e.durationMs));
        assertFalse(Leaderboard.measuredDistance(RideEngine.maxDistance(e.measuredMs) + 2, e.measuredMs, e.durationMs));
    }
}
