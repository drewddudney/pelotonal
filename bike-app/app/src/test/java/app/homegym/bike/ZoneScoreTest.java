package app.homegym.bike;

import org.junit.Test;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.*;
import static org.junit.Assert.*;

/** Heart-zone points: what a minute is worth, and that the live ride, the board and the monthly prize agree. */
public class ZoneScoreTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");
    private static final long MIN = 60000;

    private static long midnight(String date) {
        return HomeTime.start(LocalDate.parse(date));
    }
    private static Leaderboard.Ride ride(String id, String rider, long at, double miles, long... zoneMinutes) {
        long[] zones = null;
        long duration = 45 * MIN;
        if (zoneMinutes.length == 5) {
            zones = new long[5];
            long sum = 0;
            for (int i = 0; i < 5; i++) { zones[i] = zoneMinutes[i] * MIN; sum += zones[i]; }
            duration = Math.max(duration, sum);
        }
        return new Leaderboard.Ride(id, rider, duration, 0, duration, at, miles * RideEngine.METERS_PER_MILE, zones);
    }

    @Test public void eachZoneMinuteIsWorthItsMultiplier() {
        assertEquals(50, ZoneScore.points(new long[]{MIN, 0, 0, 0, 0}, MIN));
        assertEquals(75, ZoneScore.points(new long[]{0, MIN, 0, 0, 0}, MIN));
        assertEquals(100, ZoneScore.points(new long[]{0, 0, MIN, 0, 0}, MIN));
        assertEquals(200, ZoneScore.points(new long[]{0, 0, 0, MIN, 0}, MIN));
        assertEquals(300, ZoneScore.points(new long[]{0, 0, 0, 0, MIN}, MIN));
        // 45 minutes sitting in zone 1 is worth less than 45 minutes in zone 5, and still counts.
        assertEquals(2250, ZoneScore.points(new long[]{45 * MIN, 0, 0, 0, 0}, 45 * MIN));
        assertEquals(13500, ZoneScore.points(new long[]{0, 0, 0, 0, 45 * MIN}, 45 * MIN));
        // Rounded to the nearest hundredth: 1 s in zone 5 is 0.05 pts.
        assertEquals(5, ZoneScore.points(new long[]{0, 0, 0, 0, 1000}, MIN));
        // Two half-hundredths in different zones must round only after summing the ride.
        assertEquals(1, ZoneScore.points(new long[]{0, 400, 300, 0, 0}, MIN));
        assertEquals("0.75", HeartSheet.pointsPerMinute(2));
        assertEquals("1", HeartSheet.pointsPerMinute(3));
    }

    @Test public void minutesInAllFiveZonesMatchOnTheBikeAndInSavedStandings() {
        RideEngine engine = new RideEngine();
        engine.maxHeartRate = 200;
        engine.resume(0);
        long time = 0;
        for (int bpm : new int[]{120, 140, 160, 180, 198}) {
            for (int seconds = 0; seconds < 60; seconds += 5) {
                engine.heart(time, bpm);
                time += 5_000;
            }
        }
        engine.advance(time);
        assertEquals(725, RaceMath.liveScore(Leaderboard.Metric.POINTS, engine));
        long dec = midnight("2030-12-05");
        List<Leaderboard.Ride> rides = Arrays.asList(
                new Leaderboard.Ride("mixed", "Alex", engine.durationMs, 0, 0, dec, 0, engine.zoneMs),
                ride("tempo", "Sam", dec, 2, 0, 0, 8, 0, 0));
        List<Leaderboard.Entry> board = Leaderboard.calculate(rides, RIDERS, Leaderboard.Metric.POINTS,
                Leaderboard.Period.MONTH, dec + 1000);
        Prize.Month month = Prize.current(rides, RIDERS, dec + 1000, null);
        assertEquals(725, month.points("Alex"));
        assertEquals(800, month.points("Sam"));
        assertEquals("Sam", board.get(0).rider);
        assertEquals(month.points("Alex"), board.get(1).points);
        assertEquals("0.75", ZoneScore.text(month.lead()));
    }

    @Test public void missingDamagedOrImpossibleRecordsScoreNothing() {
        assertEquals(0, ZoneScore.points(null, MIN));
        assertEquals(0, ZoneScore.points(new long[]{MIN, 0, 0, 0}, MIN));
        assertEquals(0, ZoneScore.points(new long[]{MIN, -1, 0, 0, 0}, MIN));
        assertEquals(0, ZoneScore.points(new long[]{Long.MAX_VALUE, Long.MAX_VALUE, 0, 0, 0}, Long.MAX_VALUE));
        // More zone time than the ride lasted (beyond 2 s of clock slack) is not a real ride.
        assertEquals(0, ZoneScore.points(new long[]{0, 0, 0, 0, 10 * MIN}, 5 * MIN));
        assertEquals(1510, ZoneScore.points(new long[]{0, 0, 0, 0, 5 * MIN + 2000}, 5 * MIN));
    }

    @Test public void shortIntervalsSurviveZoneChangesAndPausesOnTheLiveAndSavedBoard() {
        RideEngine engine = new RideEngine();
        engine.maxHeartRate = 200;
        engine.resume(0);
        engine.heart(0, 120);
        engine.advance(1000);
        assertEquals("0.01", ZoneScore.text(RaceMath.liveScore(Leaderboard.Metric.POINTS, engine)));
        engine.pause(3000);
        engine.resume(13_000);
        engine.heart(13_000, 140);
        engine.heart(16_000, 160);
        engine.heart(19_000, 180);
        engine.heart(22_000, 198);
        engine.pause(25_000);
        assertArrayEquals(new long[]{3000, 3000, 3000, 3000, 3000}, engine.zoneMs);
        // 0.3625 points in 15 seconds. Rounding each zone separately would give 0.37.
        long live = RaceMath.liveScore(Leaderboard.Metric.POINTS, engine);
        assertEquals(36, live);
        long dec = midnight("2030-12-05");
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("earlier", "Alex", dec, 1, 0, 0, 12, 0, 0),
                new Leaderboard.Ride("short", "Alex", engine.durationMs, 0, 0, dec, 0, engine.zoneMs));
        List<Leaderboard.Entry> board = Leaderboard.calculate(rides, RIDERS, Leaderboard.Metric.POINTS,
                Leaderboard.Period.MONTH, dec + 1000);
        assertEquals(1200 + live, board.get(0).points);
        assertEquals("12.36 pts", BoardScreen.score(Leaderboard.Metric.POINTS, board.get(0)));
    }

    @Test public void textKeepsHundredthsAcrossTheWholeScoreRange() {
        assertEquals("0", ZoneScore.text(0));
        assertEquals("4.5", ZoneScore.text(450));
        assertEquals("9.94", ZoneScore.text(994));
        assertEquals("9.95", ZoneScore.text(995));
        assertEquals("10", ZoneScore.text(1000));
        assertEquals("10.01", ZoneScore.text(1001));
        assertEquals("86.49", ZoneScore.text(8649));
        assertEquals("1,234", ZoneScore.text(123400));
        assertEquals("1,234.05", ZoneScore.text(123405));
        assertEquals("5", ZoneScore.text(ChallengeRules.COOP_BONUS));
        assertEquals("10", ZoneScore.text(ChallengeRules.WIN_BONUS));
    }

    @Test public void leaderboardRanksPointsAndTheLiveRaceUsesThem() {
        long dec = midnight("2030-12-05");
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("a", "Alex", dec, 20, 40, 0, 0, 0, 0),  // 20 pts
                ride("b", "Sam", dec, 5, 0, 0, 0, 0, 10)); // 30 pts
        List<Leaderboard.Entry> e = Leaderboard.calculate(rides, RIDERS, Leaderboard.Metric.POINTS, Leaderboard.Period.MONTH, dec + 1000);
        assertEquals("Sam", e.get(0).rider);
        assertEquals(3000, e.get(0).points);
        Map<String, Long> saved = new LinkedHashMap<>();
        saved.put("Alex", 2000L); saved.put("Sam", 3000L);
        RaceMath.Standing behind = RaceMath.standing("Alex", saved, 500, true);
        assertEquals("Sam", behind.rival);
        assertEquals("5.01 pts", behind.amount(behind.toPass()));
        RaceMath.Standing passing = RaceMath.standing("Alex", saved, 1500, true);
        assertEquals(RaceMath.Kind.PASSING, passing.kind);
        assertEquals("5 pts", passing.amount(passing.lead()));
        assertEquals("Sam", Milestones.passed("Alex", saved, 900, 1100, true));
        assertNull(Milestones.passed("Alex", saved, 1100, 1200, true));
    }
}
