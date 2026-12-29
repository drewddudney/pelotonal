package app.homegym.bike;

import org.junit.Test;
import java.util.*;
import static org.junit.Assert.*;

/** A race that goes by heart-zone points, and the miles months before it. */
public class ZoneScoreTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");
    private static final long MIN = 60000;

    private static long midnight(String date) {
        return Homes.midnight(date);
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
        long dec = midnight("2026-12-05");
        List<Leaderboard.Ride> rides = Arrays.asList(
                new Leaderboard.Ride("mixed", "Alex", engine.durationMs, 0, 0, dec, 0, engine.zoneMs),
                ride("tempo", "Sam", dec, 2, 0, 0, 8, 0, 0));
        List<Leaderboard.Entry> board = Leaderboard.calculate(rides, RIDERS, Leaderboard.Metric.POINTS,
                Leaderboard.Period.MONTH, dec + 1000);
        Prize.Month month = Prize.current(rides, RIDERS, dec + 1000, Homes.POINTS, null, null);
        assertEquals(725, month.total("Alex"));
        assertEquals(800, month.total("Sam"));
        assertEquals("Sam", board.get(0).rider);
        assertEquals(month.total("Alex"), board.get(1).points);
        assertEquals("0.75 pts", month.metric().words(month.lead()));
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
        long dec = midnight("2026-12-05");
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
        assertEquals("5", ZoneScore.bonusText(ChallengeRules.COOP_BONUS));
        assertEquals("10", ZoneScore.bonusText(ChallengeRules.WIN_BONUS));
    }

    @Test public void novemberStaysAMilesRaceAndDecemberIsDecidedByPoints() {
        long nov = midnight("2026-11-10"), dec = midnight("2026-12-05");
        List<Leaderboard.Ride> rides = Arrays.asList(
                // November: Alex rode farther, Sam rode harder. Miles decide it.
                ride("n1", "Alex", nov, 20, 60, 0, 0, 0, 0),
                ride("n2", "Sam", nov, 10, 0, 0, 0, 0, 30),
                // December: same again, and now Sam's hard ride wins.
                ride("d1", "Alex", dec, 20, 60, 0, 0, 0, 0),
                ride("d2", "Sam", dec, 10, 0, 0, 0, 0, 30),
                ride("d2", "Sam", dec, 10, 0, 0, 0, 0, 30)); // a duplicate counts once
        long now = midnight("2027-01-02");
        List<Prize.Month> months = Prize.completed(rides, RIDERS, now, Homes.POINTS, null, null);
        Prize.Month december = months.get(0), november = months.get(1);
        assertEquals(Leaderboard.Metric.DISTANCE, november.metric());
        assertEquals(Collections.singletonList("Alex"), november.winners);
        assertEquals(Leaderboard.Metric.POINTS, december.metric());
        assertEquals(3000, december.total("Alex"));
        assertEquals(9000, december.total("Sam"));
        assertEquals(Collections.singletonList("Sam"), december.winners);
        assertEquals(100, (int) december.dollars.get("Sam"));
        assertEquals("60 pts", december.metric().words(december.lead()));
        assertEquals("Sam 90.00 pts  ·  Alex 30.00 pts", reorder(BoardScreen.monthLine(december)));
    }
    private static String reorder(String line) { // monthLine lists riders in household order
        String[] parts = line.split("  ·  ");
        return parts[1] + "  ·  " + parts[0];
    }

    @Test public void ridesWithoutHeartRateEarnNothingAndAnEmptyMonthHasNoWinner() {
        long dec = midnight("2026-12-05");
        List<Leaderboard.Ride> rides = Collections.singletonList(ride("x", "Alex", dec, 15));
        Prize.Month m = Prize.month(rides, RIDERS, Homes.DECEMBER, midnight("2027-01-02"), Homes.POINTS, null, null);
        assertEquals(0, m.total("Alex"));
        assertTrue(m.winners.isEmpty());
        assertEquals(0, (int) m.dollars.get("Alex"));
    }

    @Test public void challengeBonusCountsTenPointsPerBonusMile() {
        long dec = midnight("2026-12-05");
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("a", "Alex", dec, 5, 0, 0, 0, 10, 0),   // 20 pts
                ride("b", "Sam", dec, 5, 0, 0, 0, 0, 6));  // 18 pts
        Prize.Bonus bonus = (month, now) -> Collections.singletonMap("Sam", ChallengeRules.TIE_BONUS); // +5 pts
        Prize.Month m = Prize.month(rides, RIDERS, Homes.DECEMBER, midnight("2026-12-06"), Homes.POINTS, bonus, null);
        assertEquals(2300, m.total("Sam"));
        assertEquals(Collections.singletonList("Sam"), m.winners);
        assertFalse(m.complete);
    }

    @Test public void leaderboardRanksPointsAndTheLiveRaceUsesThem() {
        long dec = midnight("2026-12-05");
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("a", "Alex", dec, 20, 40, 0, 0, 0, 0),  // 20 pts
                ride("b", "Sam", dec, 5, 0, 0, 0, 0, 10)); // 30 pts
        List<Leaderboard.Entry> e = Leaderboard.calculate(rides, RIDERS, Leaderboard.Metric.POINTS, Leaderboard.Period.MONTH, dec + 1000);
        assertEquals("Sam", e.get(0).rider);
        assertEquals(3000, e.get(0).points);
        Map<String, Long> saved = new LinkedHashMap<>();
        saved.put("Alex", 2000L); saved.put("Sam", 3000L);
        RaceMath.Standing behind = RaceMath.standing("Alex", saved, 500, Leaderboard.Metric.POINTS);
        assertEquals("5.01 pts to pass Sam", behind.line());
        RaceMath.Standing passing = RaceMath.standing("Alex", saved, 1500, Leaderboard.Metric.POINTS);
        assertEquals("This ride puts you 5 pts ahead of Sam", passing.line());
        assertEquals("Sam", Milestones.passed("Alex", saved, 900, 1100, Leaderboard.Metric.POINTS));
        assertNull(Milestones.passed("Alex", saved, 1100, 1200, Leaderboard.Metric.POINTS));
    }

    @Test public void monthEventsSpeakInPoints() {
        long dec = midnight("2026-12-05");
        Prize.Month m = Prize.month(Arrays.asList(
                ride("a", "Alex", dec, 20, 40, 0, 0, 0, 0),
                ride("b", "Sam", dec, 5, 0, 0, 0, 0, 10)), RIDERS, Homes.DECEMBER, midnight("2027-01-02"), Homes.POINTS, null, null);
        Map<String, String> funds = new HashMap<>();
        funds.put("Sam", "Travel");
        EventRules.Event ev = EventRules.month(m, funds);
        assertEquals("Sam wins December!", ev.title);
        assertEquals("+$100 to the Travel fund · Sam 30 pts, Alex 20 pts", ev.body);

        EventRules.Ride alex = new EventRules.Ride("d", "Alex", "", 45 * MIN, 45 * MIN, 0, 1000, 45 * MIN, 150, dec + 10, false)
                .zones(new long[]{0, 0, 0, 0, 20 * MIN});
        EventRules.Ride sam = new EventRules.Ride("g", "Sam", "", 45 * MIN, 45 * MIN, 0, 9999, 45 * MIN, 150, dec, false)
                .zones(new long[]{0, 0, 0, 20 * MIN, 0});
        EventRules.Event lead = EventRules.lead(Arrays.asList(sam, alex), alex, RIDERS, Homes.POINTS, dec + 20, null);
        assertTrue(lead.body, lead.body.startsWith("Up 20 pts on Sam in December"));
        assertNull("no ride moves a Move ring", EventRules.lead(Arrays.asList(sam, alex), alex, RIDERS, Homes.MOVE, dec + 20, null));
    }
}
