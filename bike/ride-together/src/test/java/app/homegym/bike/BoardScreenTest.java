package app.homegym.bike;

import org.junit.Test;
import java.util.*;
import static org.junit.Assert.*;

/** The Board's bars and small words: they have to say the same as the standings above them. */
public class BoardScreenTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");
    private static final long MIN = 60000, NOW = at("2026-12-28T18:00");

    private static long at(String time) {
        return Homes.at(time);
    }
    private static Leaderboard.Ride ride(String id, String rider, String time, int minutes, double miles) {
        return new Leaderboard.Ride(id, rider, minutes * MIN, minutes * 9000.0, minutes * MIN, at(time), miles * RideEngine.METERS_PER_MILE,
                new long[]{0, 0, minutes * MIN, 0, 0});
    }
    private static double[] bars(List<Leaderboard.Ride> rides, String rider, Leaderboard.Metric metric, boolean month) {
        return BoardScreen.amounts(rides, RIDERS, metric, month, NOW).get(rider);
    }

    @Test public void everyDayHasItsOwnBar() {
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("a", "Alex", "2026-12-01T00:05", 20, 6), ride("b", "Alex", "2026-12-03T07:00", 30, 9), ride("c", "Alex", "2026-12-03T19:00", 10, 3),
                ride("d", "Alex", "2026-11-30T23:55", 60, 18), ride("e", "Alex", "2026-12-28T18:30", 60, 18), // last month, and later than now
                ride("b", "Alex", "2026-12-03T07:00", 30, 9), ride("f", "Kai", "2026-12-04T07:00", 60, 18));
        double[] days = bars(rides, "Alex", Leaderboard.Metric.POINTS, true);
        assertEquals(31, days.length);
        assertEquals(2000, days[0], 0);
        assertEquals(-1, days[1], 0); // no ride that day
        assertEquals(4000, days[2], 0); // both rides of the day, the same one only once
        for (int i = 3; i < 31; i++) assertEquals(-1, days[i], 0);
        for (double day : bars(rides, "Sam", Leaderboard.Metric.POINTS, true)) assertEquals(-1, day, 0);
    }

    @Test public void aRideWithoutReadingsIsStillARideDay() {
        List<Leaderboard.Ride> rides = Collections.singletonList(new Leaderboard.Ride("a", "Sam", 30 * MIN, 0, 0, at("2026-12-10T08:00")));
        assertEquals(0, bars(rides, "Sam", Leaderboard.Metric.POINTS, true)[9], 0);
        assertEquals(0, bars(rides, "Sam", Leaderboard.Metric.DISTANCE, true)[9], 0);
        assertEquals(30 * MIN, bars(rides, "Sam", Leaderboard.Metric.TIME, true)[9], 0);
        assertEquals(1, bars(rides, "Sam", Leaderboard.Metric.RIDES, true)[9], 0);
    }

    @Test public void theBarsAddUpToTheFigure() {
        List<Leaderboard.Ride> rides = new ArrayList<>();
        for (int day = 1; day < 28; day += 3) {
            rides.add(ride("d" + day, "Alex", String.format(Locale.US, "2026-12-%02dT07:00", day), 20 + day, 5 + day / 7.0));
            rides.add(ride("g" + day, "Sam", String.format(Locale.US, "2026-12-%02dT20:00", day + 1), 25, 7));
        }
        for (Leaderboard.Metric metric : new Leaderboard.Metric[]{Leaderboard.Metric.POINTS, Leaderboard.Metric.DISTANCE, Leaderboard.Metric.TIME, Leaderboard.Metric.WORK, Leaderboard.Metric.RIDES, Leaderboard.Metric.BURNED})
            for (Leaderboard.Entry entry : Leaderboard.calculate(rides, RIDERS, metric, Leaderboard.Period.MONTH, NOW)) {
                double sum = 0;
                for (double day : bars(rides, entry.rider, metric, true)) sum += Math.max(0, day);
                double figure = metric == Leaderboard.Metric.POINTS ? entry.points : metric == Leaderboard.Metric.DISTANCE ? entry.distanceMeters
                        : metric == Leaderboard.Metric.TIME ? entry.durationMs : metric == Leaderboard.Metric.WORK ? entry.workJoules : metric == Leaderboard.Metric.BURNED ? entry.burned : entry.rideCount;
                assertEquals(metric + " of " + entry.rider, figure, sum, .001);
            }
    }

    @Test public void allTimeShowsTheLastHalfYearWeekByWeek() {
        List<Leaderboard.Ride> rides = Arrays.asList(ride("now", "Alex", "2026-12-28T07:00", 10, 3), ride("sunday", "Alex", "2026-12-27T23:00", 20, 6),
                ride("first", "Alex", "2026-07-06T00:00", 30, 9), ride("before", "Alex", "2026-07-05T23:00", 60, 18));
        double[] weeks = bars(rides, "Alex", Leaderboard.Metric.TIME, false);
        assertEquals(26, weeks.length);
        assertEquals(10 * MIN, weeks[25], 0); // a week starts on Monday
        assertEquals(20 * MIN, weeks[24], 0);
        assertEquals(30 * MIN, weeks[0], 0);
        assertEquals(-1, weeks[1], 0);
    }

    @Test public void placesAndLeadsInWords() {
        String[] places = {"1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "101st", "111th"};
        int[] ranks = {1, 2, 3, 4, 11, 12, 13, 21, 22, 101, 111};
        for (int i = 0; i < ranks.length; i++) assertEquals(places[i], BoardScreen.place(ranks[i]));
        assertEquals("189.91 pts", BoardScreen.gap(Leaderboard.Metric.POINTS, 18991));
        assertEquals("190.00 pts", BoardScreen.gap(Leaderboard.Metric.POINTS, 19000));
        assertEquals("483 cal", BoardScreen.gap(Leaderboard.Metric.CALORIES, 483));
        assertEquals("13.12 mi", BoardScreen.gap(Leaderboard.Metric.DISTANCE, 1312));
        assertEquals("1 h 12 min", BoardScreen.gap(Leaderboard.Metric.TIME, 4324));
        assertEquals("a lead of less than a minute", "29 s", BoardScreen.gap(Leaderboard.Metric.TIME, 29));
        assertEquals("between 12 h 8 min and 9 h 35 min", "2 h 33 min", BoardScreen.lead(Leaderboard.Metric.TIME, 43_685, 34_540));
        assertEquals("both say 12 h 8 min", "40 s", BoardScreen.lead(Leaderboard.Metric.TIME, 43_725, 43_685));
        assertEquals("189.91 pts", BoardScreen.lead(Leaderboard.Metric.POINTS, 103_487, 84_496));
        assertEquals("1 ride", BoardScreen.gap(Leaderboard.Metric.RIDES, 1));
        assertEquals("2 rides", BoardScreen.gap(Leaderboard.Metric.RIDES, 2));
    }

    @Test public void onlyTheMeasureThatDecidesTheMonthIsARace() {
        RiderProfiles home = Homes.pair().with(new RiderProfiles.Profile("p0123456789abcdef0123456789abcdef", "Kai", 2, -1, false));
        long november = at("2026-11-30T23:59"), december = at("2026-12-01T00:00"); // the first one on their Move rings
        for (Leaderboard.Metric metric : Leaderboard.Metric.values()) {
            for (String rider : RIDERS) {
                assertEquals(metric == Leaderboard.Metric.DISTANCE, BoardScreen.contest(home, Homes.MOVE, rider, metric, Leaderboard.Period.MONTH, november));
                assertEquals(metric == Leaderboard.Metric.CALORIES, BoardScreen.contest(home, Homes.MOVE, rider, metric, Leaderboard.Period.MONTH, december));
                assertFalse(BoardScreen.contest(home, Homes.MOVE, rider, metric, Leaderboard.Period.ALL, NOW)); // the months before are paid already
            }
            // A guest is on the Board, but not in the two's race.
            assertFalse(BoardScreen.contest(home, Homes.MOVE, home.active.get(2), metric, Leaderboard.Period.MONTH, NOW));
        }
    }

    @Test public void theBoardShowsTheRacesOwnMeasureFirst() {
        RiderProfiles home = Homes.strangers(2);
        String rider = home.active.get(0);
        assertEquals(Arrays.asList(Leaderboard.Metric.CALORIES, Leaderboard.Metric.DISTANCE, Leaderboard.Metric.TIME, Leaderboard.Metric.WORK, Leaderboard.Metric.RIDES),
                BoardScreen.metrics(Homes.pair(), Homes.MOVE, "Alex", NOW));
        for (Leaderboard.Metric counts : Race.CHOICES) {
            List<Leaderboard.Metric> shown = BoardScreen.metrics(home, new Race(counts, false), rider, NOW);
            assertEquals(counts, shown.get(0));
            assertEquals("each once", shown.size(), new HashSet<>(shown).size());
            assertEquals("points mean nothing without a race for them", counts == Leaderboard.Metric.POINTS, shown.contains(Leaderboard.Metric.POINTS));
            assertFalse("no iPhone counts here", shown.contains(Leaderboard.Metric.CALORIES));
        }
        assertFalse("the same as the calories", BoardScreen.metrics(home, new Race(Leaderboard.Metric.BURNED, false), rider, NOW).contains(Leaderboard.Metric.WORK));
    }

    @Test public void theRideGoingOnIsTheWhiteEndOfItsDay() {
        assertArrayEquals(new float[]{60, 0}, BoardScreen.bar(600, -1, 1000, 100, 8, 4), .01f); // a day without one
        assertArrayEquals(new float[]{8, 0}, BoardScreen.bar(-1, -1, 1000, 100, 8, 4), .01f);
        assertArrayEquals(new float[]{40, 30}, BoardScreen.bar(400, 300, 1000, 100, 8, 4), .01f);
        assertArrayEquals(new float[]{0, 30}, BoardScreen.bar(-1, 300, 1000, 100, 8, 4), .01f); // the first ride of the day
        assertArrayEquals(new float[]{8, 8}, BoardScreen.bar(0, 0, 1000, 100, 8, 4), .01f); // both show, however little they brought
        assertArrayEquals(new float[]{8, 0}, BoardScreen.bar(0, -1, 0, 100, 8, 4), .01f);
        for (double saved = 0; saved <= 1000; saved += 12.5) {
            float[] best = BoardScreen.bar(saved, 1000 - saved, 1000, 100, 8, 4);
            assertTrue(best[0] >= 8 && best[1] >= 8);
            assertEquals(100, best[0] + 4 + best[1], .01);
        }
    }

    @Test public void theFundSaysNothingTwice() {
        assertEquals("", BoardScreen.fund(250, 0, 250)); // the prize above it says so already
        assertEquals("$500", BoardScreen.fund(500, 0, 250));
        assertEquals("$0", BoardScreen.fund(0, 0, 250));
        assertEquals("$250 of $2,000", BoardScreen.fund(250, 2000, 250));
    }

    @Test public void aThousandHasItsComma() {
        Leaderboard.Entry year = new Leaderboard.Entry("Alex");
        year.rideCount = 90;
        year.distanceMeters = 1371.2 * RideEngine.METERS_PER_MILE;
        year.workJoules = 41_250_400;
        year.durationMs = 68_531_000;
        assertEquals("a total isn't a clock", "19 h 2 min", BoardScreen.score(Leaderboard.Metric.TIME, year));
        assertEquals("1,371 mi", BoardScreen.score(Leaderboard.Metric.DISTANCE, year));
        assertEquals("1,371 mi", BoardScreen.gap(Leaderboard.Metric.DISTANCE, 137120));
        assertEquals("41,250 kJ", BoardScreen.score(Leaderboard.Metric.WORK, year));
        assertEquals("2,795 kJ", BoardScreen.gap(Leaderboard.Metric.WORK, 27950));
    }

    @Test public void aBonusStandsBesideTheMonthNotInIt() {
        Prize.Month month = Prize.month(Collections.singletonList(ride("a", "Alex", "2026-12-02T07:00", 30, 9)), RIDERS, Homes.DECEMBER, NOW, Homes.POINTS,
                (m, now) -> Collections.singletonMap("Alex", ChallengeRules.WIN_BONUS), null);
        assertEquals("30.00 pts + 10 bonus", BoardScreen.ridden(month, "Alex"));
        assertEquals("0.00 pts", BoardScreen.ridden(month, "Sam"));
    }
}
