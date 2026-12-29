package app.homegym.bike;

import org.junit.Test;
import java.time.LocalDateTime;
import java.util.*;
import static org.junit.Assert.*;

/** The ride that is going on counts the same on the Board, in its prize and in the race panel. */
public class RaceNowTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");
    private static final long MIN = 60000, NOW = Homes.at("2026-12-28T18:00");
    private static final Prize.Bonus NONE = (month, now) -> Collections.emptyMap();

    private static Leaderboard.Ride saved(String id, String rider, int day, int minutes) {
        long at = LocalDateTime.of(2026, 12, day, 7, 0).atZone(Homes.ZONE).toInstant().toEpochMilli();
        return new Leaderboard.Ride(id, rider, minutes * MIN, minutes * 9000.0, minutes * MIN, at, minutes * .25 * RideEngine.METERS_PER_MILE, new long[]{0, 0, minutes * MIN, 0, 0});
    }
    /** Sam has ridden half an hour in zone 4 (60 points). They have 100 saved, Alex has 130. */
    private static RideEngine engine() {
        RideEngine e = new RideEngine();
        e.durationMs = 30 * MIN;
        e.measuredMs = 30 * MIN;
        e.workJoules = 300000;
        e.distanceMeters = 7.5 * RideEngine.METERS_PER_MILE;
        e.zoneMs[3] = 30 * MIN;
        return e;
    }
    private static final List<Leaderboard.Ride> SAVED = Arrays.asList(saved("a", "Alex", 3, 130), saved("b", "Sam", 5, 100));
    private static List<Leaderboard.Entry> board(List<Leaderboard.Ride> rides, Leaderboard.Metric metric) {
        return Leaderboard.calculate(rides, RIDERS, metric, Leaderboard.Period.MONTH, NOW);
    }

    @Test public void withoutARideTheBoardIsTheSavedOne() {
        assertNull(RaceNow.ride("id", "Sam", new RideEngine(), NOW));
        assertNull(RaceNow.ride(null, NOW)); // the service isn't bound yet
        assertSame(SAVED, RaceNow.with(SAVED, null));
        assertEquals(0, RaceNow.adds(Leaderboard.Metric.POINTS, null));
    }

    @Test public void theBoardRanksWithTheRideGoingOn() {
        Leaderboard.Ride now = RaceNow.ride("now", "Sam", engine(), NOW);
        assertEquals("Alex", board(SAVED, Leaderboard.Metric.POINTS).get(0).rider);
        Leaderboard.Entry first = board(RaceNow.with(SAVED, now), Leaderboard.Metric.POINTS).get(0);
        assertEquals("Sam", first.rider);
        assertEquals(1, first.rank);
        assertEquals(16000, first.points);
        assertEquals(2, first.rideCount);
        assertEquals(Collections.singletonList("Sam"), Prize.current(RaceNow.with(SAVED, now), RIDERS, NOW, Homes.POINTS, NONE, null).winners);
        assertEquals(2, SAVED.size()); // nothing is written anywhere
    }

    @Test public void thePanelAddsWhatTheBoardAdds() {
        Leaderboard.Ride now = RaceNow.ride("now", "Sam", engine(), NOW);
        for (Leaderboard.Metric metric : Leaderboard.Metric.values()) {
            long before = 0, after = 0;
            for (Leaderboard.Entry e : board(SAVED, metric)) if (e.rider.equals("Sam")) before = metric.score(e);
            for (Leaderboard.Entry e : board(RaceNow.with(SAVED, now), metric)) if (e.rider.equals("Sam")) after = metric.score(e);
            assertEquals(metric.name(), after - before, RaceNow.adds(metric, now));
        }
        // The riding page reads the engine itself.
        for (Leaderboard.Metric metric : Race.CHOICES) assertEquals(metric.name(), RaceMath.liveScore(metric, engine()), RaceNow.adds(metric, now));
        assertEquals(1, RaceMath.liveScore(Leaderboard.Metric.RIDES, engine()));
        assertEquals(0, RaceNow.adds(Leaderboard.Metric.CALORIES, now)); // they count once the iPhone has them
    }

    /** The month and the ride are rounded together, once. Apart, 0.004 mi and 0.004 mi would be nothing, and the panel 0.01 mi behind the Board. */
    @Test public void theMonthAndTheRideAreRoundedTogether() {
        Leaderboard.Ride saved = new Leaderboard.Ride("a", "Sam", 20 * MIN + 600, 144000, 20 * MIN + 600, NOW - 3600000, 5.004 * RideEngine.METERS_PER_MILE, null);
        RideEngine e = new RideEngine();
        e.durationMs = e.measuredMs = 10 * MIN + 600;
        e.distanceMeters = 3.004 * RideEngine.METERS_PER_MILE;
        Leaderboard.Ride now = RaceNow.ride("now", "Sam", e, NOW);
        for (Leaderboard.Metric metric : Leaderboard.Metric.values()) {
            Leaderboard.Entry before = Leaderboard.calculate(Collections.singletonList(saved), Collections.singletonList("Sam"), metric, Leaderboard.Period.MONTH, NOW).get(0);
            Leaderboard.Entry both = Leaderboard.calculate(Arrays.asList(saved, now), Collections.singletonList("Sam"), metric, Leaderboard.Period.MONTH, NOW).get(0);
            assertEquals("the panel " + metric, metric.score(both), metric.score(before) + RaceNow.adds(metric, before, now));
            if (metric != Leaderboard.Metric.WORK) assertEquals("the pages " + metric, metric.score(both), metric.score(before) + RaceMath.liveScore(metric, e, before));
        }
        assertEquals("by itself", 300, RaceNow.adds(Leaderboard.Metric.DISTANCE, now));
    }

    @Test public void aRideCountsOnceAtMost() {
        Leaderboard.Ride now = RaceNow.ride("b", "Sam", engine(), NOW); // it was saved this moment
        assertEquals(10000, board(RaceNow.with(SAVED, now), Leaderboard.Metric.POINTS).get(1).points);
    }

    @Test public void itIsAPictureOfThisMoment() {
        RideEngine e = engine();
        Leaderboard.Ride now = RaceNow.ride("now", "Sam", e, NOW);
        e.zoneMs[3] += 10 * MIN;
        assertEquals(6000, now.racePoints());
    }
}
