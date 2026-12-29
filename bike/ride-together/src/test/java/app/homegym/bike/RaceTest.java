package app.homegym.bike;

import org.junit.Test;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.*;
import static org.junit.Assert.*;

/** The race as a setting of a home: off until somebody turns it on, what it can count, and that every month keeps its own rule. */
public class RaceTest {
    private static final long MIN = 60000;
    private static final Prize.Bonus NONE = (month, now) -> Collections.emptyMap();

    private static final String ALEX = String.format("p%032x", 1), SAM = String.format("p%032x", 2);
    private static final List<String> RIDERS = Arrays.asList(ALEX, SAM);

    private static long at(String time) { return Homes.at(time); }
    private static Race.Rule month(int month, Leaderboard.Metric counts, int dollars, int alex) {
        return new Race.Rule(YearMonth.of(2030, month), counts, true, dollars, Collections.singletonMap(ALEX, alex));
    }
    /** At a steady 120 watts, all of it in one heart zone (0: no sensor). */
    private static Leaderboard.Ride ride(String id, String rider, String time, long minutes, double miles, int zone) {
        long[] zones = new long[5];
        if (zone > 0) zones[zone - 1] = minutes * MIN;
        return new Leaderboard.Ride(id, rider, minutes * MIN, minutes * 60 * 120, minutes * MIN, at(time), miles * RideEngine.METERS_PER_MILE, zone > 0 ? zones : null);
    }

    @Test public void thereIsNoRaceUntilSomebodyTurnsItOn() {
        RiderProfiles home = Homes.strangers(2);
        long now = at("2030-04-10T08:00");
        assertFalse(Household.race().any());
        assertFalse(home.racing(Race.OFF, ALEX, now));
        assertEquals("their own month is in miles", Leaderboard.Metric.DISTANCE, home.raceMetric(Race.OFF, ALEX, now));
        assertFalse(home.earnsPoints(Race.OFF, ALEX, now));
        assertFalse(home.board(Race.OFF, ALEX, now));
        assertFalse(BoardScreen.contest(home, Race.OFF, ALEX, Leaderboard.Metric.DISTANCE, Leaderboard.Period.MONTH, now));
        List<Leaderboard.Ride> rides = Collections.singletonList(ride("a", ALEX, "2030-04-10T08:00", 60, 9, 0));
        assertTrue(Prize.completed(rides, RIDERS, at("2030-06-01T08:00"), Race.OFF, NONE, null).isEmpty());
        assertTrue(EventRules.pendingMonths(Race.OFF, 0, at("2030-06-01T08:00"), key -> false).isEmpty());
        assertFalse(Race.OFF.challenges(LocalDate.of(2030, 4, 8)));
        assertFalse(new Race(null, true).any());
    }

    @Test public void aRaceNeedsSomebodyToRace() {
        Race race = new Race(Leaderboard.Metric.TIME, true);
        assertFalse(Homes.strangers(1).racing(race, ALEX, 0));
        assertTrue(Homes.strangers(2).racing(race, SAM, 0));
        assertTrue(Homes.strangers(5).racing(race, SAM, 0));
        assertFalse("somebody who isn't here", Homes.strangers(2).racing(race, "Alex", 0));
        assertEquals(Leaderboard.Metric.TIME, Homes.strangers(5).raceMetric(race, SAM, 0));
        assertEquals(RIDERS, Homes.strangers(2).pair(race));
        assertTrue("challenges are for two", Homes.strangers(3).pair(race).isEmpty());
        Race two = new Race(race.rules, RIDERS, null, false);
        assertEquals("unless two of them are named", RIDERS, Homes.strangers(5).pair(two));
        assertFalse(Homes.strangers(5).racing(two, Homes.strangers(5).active.get(4), 0));
    }

    @Test public void itsNamesAreTheServers() {
        assertEquals(Arrays.asList("distance", "calories", "time", "rides", "points"), Arrays.asList(Race.CHOICES.stream().map(Race::key).toArray()));
        for (Leaderboard.Metric metric : Race.CHOICES) assertTrue(new Race(metric, true).same(Race.of(Race.key(metric), true)));
        assertEquals("the iPhones count it", Leaderboard.Metric.CALORIES, Race.counts("move"));
        assertSame(Race.OFF, Race.of(null, true));
        assertSame("something a newer server counts", Race.OFF, Race.of("socks", true));
        assertFalse(Race.of("distance", true).same(Race.of("distance", false)));
        assertThrows("nobody races on it", IllegalArgumentException.class, () -> new Race(Leaderboard.Metric.WORK, false));
    }

    @Test public void challengesAddToMilesAndPointsOnly() {
        assertTrue(Race.of("points", true).at(0).paysBonus());
        assertFalse(Race.of("points", false).at(0).paysBonus());
        assertTrue(Race.of("distance", true).at(0).paysBonus());
        assertFalse(Race.of("time", true).at(0).paysBonus());
        assertEquals("1.0 mi", Race.of("distance", true).at(0).bonusText(ChallengeRules.WIN_BONUS));
        assertEquals("10 pts", Race.of("points", true).at(0).bonusText(ChallengeRules.WIN_BONUS));
        assertEquals(1000, Race.of("points", true).at(0).bonus(ChallengeRules.WIN_BONUS));
        assertEquals(0, Race.of("rides", true).at(0).bonus(ChallengeRules.WIN_BONUS));
    }

    /** The iPhone has the same rides and the same expectations, in RaceRulesTests.testWhatARaceCounts.
     *  Calories are the whole ones each ride shows, added up: 179 and 143, not 322.65. */
    @Test public void whatARaceCounts() {
        String day = "2030-04-10T08:00";
        List<Leaderboard.Ride> rides = Arrays.asList(ride("a", ALEX, day, 30, 9.004, 3), ride("b", SAM, day, 25, 4.004, 1), ride("c", SAM, day, 20, 4.004, 1));
        Object[][] expected = {{Leaderboard.Metric.DISTANCE, 900L, 801L, "0.99 mi"}, {Leaderboard.Metric.BURNED, 215L, 322L, "107 cal"},
                {Leaderboard.Metric.TIME, 1800L, 2700L, "15 min"}, {Leaderboard.Metric.RIDES, 1L, 2L, "1 ride"}, {Leaderboard.Metric.POINTS, 3000L, 2250L, "7.50 pts"}};
        assertEquals(Race.CHOICES.size(), expected.length);
        for (Object[] row : expected) {
            Leaderboard.Metric metric = (Leaderboard.Metric) row[0];
            Map<String, Long> scores = new HashMap<>();
            for (Leaderboard.Entry e : Leaderboard.calculate(rides, RIDERS, metric, Leaderboard.Period.MONTH, at(day) + 1)) scores.put(e.rider, metric.score(e));
            assertEquals(metric.name(), row[1], scores.get(ALEX));
            assertEquals(metric.name(), row[2], scores.get(SAM));
            assertEquals(row[3], RaceText.words(metric, Math.abs(scores.get(ALEX) - scores.get(SAM))));
        }
    }

    @Test public void startingARideIsNoOvertaking() {
        Map<String, Long> level = new LinkedHashMap<>();
        level.put(ALEX, 4L);
        level.put(SAM, 4L);
        assertNull(Milestones.passed(ALEX, level, 0, 1, Leaderboard.Metric.RIDES));
        assertEquals(SAM, Milestones.passed(ALEX, level, 0, 1, Leaderboard.Metric.TIME));
    }

    @Test public void finishedMonthsBackToTheFirstRide() {
        List<Leaderboard.Ride> rides = Arrays.asList(ride("a", ALEX, "2030-02-04T07:00", 20, 5, 3), ride("b", SAM, "2030-02-05T07:00", 20, 5, 0),
                ride("c", ALEX, "2030-04-04T07:00", 20, 5, 3), ride("c", ALEX, "2030-04-04T07:00", 20, 5, 3), // the same ride counts once
                ride("d", SAM, "2030-04-30T23:59", 20, 7, 0), ride("e", "Kai", "2029-04-05T07:00", 20, 7, 0), ride("f", ALEX, "2030-05-01T00:00", 20, 5, 3));
        long now = at("2030-05-02T08:00");
        Race miles = Race.of("distance", false);
        List<Prize.Month> months = Prize.completed(rides, RIDERS, now, miles, NONE, null);
        assertEquals("April, March and February", 3, months.size());
        assertEquals(at("2030-04-01T00:00"), months.get(0).startMs);
        assertEquals(Collections.singletonList(SAM), months.get(0).winners);
        assertTrue("nobody rode in March", months.get(1).winners.isEmpty());
        assertEquals("a tie", RIDERS, months.get(2).winners);
        assertEquals("nothing to win", 0, (int) months.get(0).dollars.get(SAM));
        assertEquals("with points the sensor decides", Collections.singletonList(ALEX), Prize.completed(rides, RIDERS, now, Race.of("points", false), NONE, null).get(0).winners);
        assertTrue(miles.hasPast(rides, RIDERS, now));
        assertFalse("only this month", miles.hasPast(rides.subList(6, 7), RIDERS, now));
        assertFalse(miles.hasPast(Collections.emptyList(), RIDERS, now));
    }

    // ---- The months' own rules

    @Test public void everyMonthKeepsTheRuleItWasRacedBy() {
        Race race = new Race(Arrays.asList(month(4, Leaderboard.Metric.TIME, 0, 100), month(2, Leaderboard.Metric.DISTANCE, 80, 90)), RIDERS, null, false);
        assertFalse(race.at(YearMonth.of(2030, 1)).on());
        assertEquals(Leaderboard.Metric.DISTANCE, race.at(YearMonth.of(2030, 3)).counts);
        assertEquals(Leaderboard.Metric.TIME, race.at(YearMonth.of(2031, 1)).counts);
        List<Leaderboard.Ride> rides = Arrays.asList(ride("a", ALEX, "2030-03-04T07:00", 20, 10, 0), ride("b", SAM, "2030-03-05T07:00", 30, 9.01, 0),
                ride("c", ALEX, "2030-04-04T07:00", 21, 5, 0), ride("d", SAM, "2030-04-05T07:00", 20, 9, 0), ride("e", ALEX, "2030-01-05T07:00", 20, 9, 0));
        List<Prize.Month> months = Prize.completed(rides, RIDERS, at("2030-05-20T08:00"), race, NONE, null);
        assertEquals("April back to February, not January", 3, months.size());
        assertEquals(Collections.singletonList(ALEX), months.get(0).winners);
        assertEquals("April pays nothing", 0, (int) months.get(0).dollars.get(ALEX));
        assertEquals("ten miles at 90 percent are nine", 900, months.get(1).total(ALEX));
        assertEquals(Collections.singletonList(SAM), months.get(1).winners);
        assertEquals(80, (int) months.get(1).dollars.get(SAM));
    }

    @Test public void aWordThisAppDoesntKnowIsAMonthWithoutARace() {
        Race race = Race.read(Json.parse("{\"counts\":\"distance\",\"challenges\":true,\"riders\":[\"a\",\"b\",\"x\"],\"months\":[" +
                "{\"from\":\"2030-05\",\"counts\":\"socks\",\"challenges\":true,\"dollars\":50}," +
                "{\"from\":\"2030-02\",\"counts\":\"distance\",\"challenges\":false,\"dollars\":50,\"percent\":{\"a\":70,\"b\":101,\"x\":3}}," +
                "{\"from\":\"soon\",\"counts\":\"time\"},7]}"), key -> key.equals("a") ? ALEX : key.equals("b") ? SAM : null, false);
        assertEquals("the plain rule is only for servers without months", 2, race.rules.size());
        assertEquals(RIDERS, race.riders);
        assertEquals(70, race.at(YearMonth.of(2030, 4)).percent(ALEX));
        assertEquals("more than everything can't count", 100, race.at(YearMonth.of(2030, 4)).percent(SAM));
        assertFalse(race.at(YearMonth.of(2030, 5)).on());
        assertFalse(race.challenges(LocalDate.of(2030, 5, 6)));
        assertTrue(Race.decode(race.encode()).same(race));
        assertTrue("one rule for all months", Race.read(Json.parse("{\"counts\":\"rides\",\"challenges\":false}"), key -> key, false).same(Race.of("rides", false)));
        assertSame(Race.OFF, Race.read(null, key -> key, false));
        for (String odd : new String[]{"", "7", "{", "{\"months\":[]}", "{\"months\":\"x\"}"}) assertSame(odd, Race.OFF, Race.decode(odd));
    }

    @Test public void whatIsChosenOnTheBikeHoldsFromThisMonthOn() {
        YearMonth march = YearMonth.of(2030, 3), april = YearMonth.of(2030, 4);
        Race miles = Race.OFF.choose(Leaderboard.Metric.DISTANCE, false, march);
        assertEquals("back to the first ride", Leaderboard.Metric.DISTANCE, miles.at(YearMonth.of(2029, 1)).counts);
        Race changed = Race.decode(miles.encode()).choose(Leaderboard.Metric.TIME, true, march);
        assertEquals("changed one's mind", Leaderboard.Metric.TIME, changed.at(YearMonth.of(2029, 1)).counts);
        Race later = Race.decode(changed.encode()).choose(Leaderboard.Metric.POINTS, true, april);
        assertEquals("March is over", Leaderboard.Metric.TIME, later.at(march).counts);
        assertEquals(Leaderboard.Metric.POINTS, later.at(april).counts);
        Race off = later.choose(null, false, YearMonth.of(2030, 5));
        assertFalse(off.at(YearMonth.of(2030, 5)).on());
        assertTrue("but the months before were raced", off.any());
        assertSame(Race.OFF, miles.choose(null, false, march));
    }

    @Test public void challengesBeginAtAMondayAndGoByItsMonth() {
        Race race = new Race(Arrays.asList(month(2, Leaderboard.Metric.DISTANCE, 0, 100), new Race.Rule(YearMonth.of(2030, 4), Leaderboard.Metric.TIME, false)), RIDERS, LocalDate.of(2030, 2, 11), false);
        assertFalse(race.challenges(LocalDate.of(2030, 2, 4)));
        assertTrue(race.challenges(LocalDate.of(2030, 2, 11)));
        assertTrue("until the week that began in March is over", race.challenges(LocalDate.of(2030, 3, 25)));
        assertFalse(race.challenges(LocalDate.of(2030, 4, 1)));
    }

    /**
     * The first home raced by rules that were written into the app: miles with the challenges' bonus, then what the iPhones counted
     * with a share for one of the two, final six hours after the month. The same months come out of the rules as a setting.
     */
    @Test public void theFixedRulesOfBeforeGiveTheSameMonths() {
        for (int seed = 0; seed < 60; seed++) {
            Random random = new Random(seed);
            List<Leaderboard.Ride> rides = new ArrayList<>();
            List<ChallengeRules.Ride> done = new ArrayList<>();
            for (long at = at("2026-10-02T06:00"); at < at("2027-02-20T00:00"); at += (200 + random.nextInt(3000)) * MIN) {
                String id = "r" + rides.size(), rider = Homes.RIDERS.get(random.nextInt(2));
                long duration = (5 + random.nextInt(70)) * MIN;
                double meters = random.nextInt(20) == 0 ? 0 : duration / 1000.0 * (5 + 4 * random.nextDouble());
                for (int copy = random.nextInt(12) == 0 ? 2 : 1; copy > 0; copy--)
                    rides.add(new Leaderboard.Ride(id, rider, duration, duration * .15, duration, at, meters, null));
                done.add(new ChallengeRules.Ride(id, rider, "free", duration, duration, meters, at, null, false));
            }
            List<CalorieRace.Total> burned = new ArrayList<>();
            for (YearMonth month = Homes.DECEMBER; month.isBefore(YearMonth.of(2027, 3)); month = month.plusMonths(1)) for (String rider : Homes.RIDERS) {
                long end = HomeTime.start(month.plusMonths(1));
                if (random.nextInt(8) > 0) burned.add(CalorieRace.Total.of(rider, month.toString(), Long.toString(1 + random.nextInt(30000)),
                        end + (random.nextInt(4) == 0 ? 6 * 60 * MIN - 1 : 6 * 60 * MIN + random.nextInt(9))));
            }
            CalorieRace moves = new CalorieRace(burned, Homes.MOVE);
            for (String moment : new String[]{"2026-12-31T23:59", "2027-01-01T05:59", "2027-01-01T06:01", "2027-02-01T12:00", "2027-02-21T12:00"}) {
                long now = at(moment);
                Prize.Bonus bonus = (month, until) -> ChallengeRules.bonus(done, Homes.RIDERS, month, until, Homes.MOVE, false);
                List<Prize.Month> months = Prize.completed(rides, Homes.RIDERS, now, Homes.MOVE, bonus, moves);
                YearMonth expected = HomeTime.month(now).minusMonths(1);
                for (Prize.Month month : months) {
                    assertEquals(expected, month.month);
                    assertEquals(seed + " " + moment, before(expected, rides, moves, bonus, now), result(month));
                    expected = expected.minusMonths(1);
                }
                assertEquals(YearMonth.of(2026, 9), expected);
            }
        }
    }
    private static String result(Prize.Month m) {
        return m.month + " " + m.complete + " " + m.total("Alex") + " " + m.total("Sam") + " " + m.winners + " " + m.dollars;
    }
    /** The rules as they stood in the app. */
    private static String before(YearMonth month, List<Leaderboard.Ride> rides, CalorieRace moves, Prize.Bonus bonus, long now) {
        long from = at(month + "-01T00:00"), to = at(month.plusMonths(1) + "-01T00:00"), alex = 0, sam = 0;
        boolean complete = true, decided = true;
        if (month.isBefore(YearMonth.of(2026, 12))) {
            double[] meters = new double[2];
            Set<String> seen = new HashSet<>();
            for (Leaderboard.Ride ride : rides) if (ride.completedAtMs >= from && ride.completedAtMs < to && seen.add(ride.id)) meters[ride.rider.equals("Alex") ? 0 : 1] += ride.distanceMeters;
            alex = Math.round(meters[0] / 16.09344) + bonus.hundredths(month, now).get("Alex");
            sam = Math.round(meters[1] / 16.09344) + bonus.hundredths(month, now).get("Sam");
        } else {
            CalorieRace.Total a = moves.total("Alex", month), s = moves.total("Sam", month);
            if (a != null && a.readAt > now) a = null;
            if (s != null && s.readAt > now) s = null;
            alex = a == null ? 0 : (a.calories * 90 + 50) / 100;
            sam = s == null ? 0 : s.calories;
            complete = decided = a != null && s != null && a.readAt >= to + 6 * 60 * MIN && s.readAt >= to + 6 * 60 * MIN;
        }
        List<String> winners = !decided || alex + sam == 0 ? Collections.emptyList() : alex == sam ? Homes.RIDERS : Collections.singletonList(alex > sam ? "Alex" : "Sam");
        Map<String, Integer> dollars = new LinkedHashMap<>();
        for (String rider : Homes.RIDERS) dollars.put(rider, winners.contains(rider) ? 100 / winners.size() : 0);
        return month + " " + complete + " " + alex + " " + sam + " " + winners + " " + dollars;
    }
}
