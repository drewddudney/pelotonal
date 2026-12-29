package app.homegym.bike;

import org.junit.Test;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.*;
import static org.junit.Assert.*;

/** The calorie race's rules. The iPhone app's MoveMonthsTests check the same numbers. */
public class CalorieRaceTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");
    private static final YearMonth JANUARY = YearMonth.of(2027, 1), DECEMBER = Homes.DECEMBER;
    private static final long HOUR = 3600000, MIN = 60000;
    private static final Race FROM_JANUARY = Homes.MOVE.startingIn(JANUARY);

    private static long midnight(String date) {
        return Homes.midnight(date);
    }
    private static CalorieRace.Total total(String rider, String month, long calories, long readAt) {
        CalorieRace.Total t = CalorieRace.Total.of(rider, month, Long.toString(calories), readAt);
        assertNotNull(t);
        return t;
    }
    private static CalorieRace race(CalorieRace.Total... totals) { return new CalorieRace(Arrays.asList(totals), Homes.MOVE); }
    /** A 45-minute ride: miles, and all of it in zone 5 (135 points). */
    private static Leaderboard.Ride ride(String id, String rider, long at, double miles) {
        return new Leaderboard.Ride(id, rider, 45 * MIN, 100000, 45 * MIN, at, miles * RideEngine.METERS_PER_MILE,
                new long[]{0, 0, 0, 0, 45 * MIN});
    }

    @Test public void aMileOnFootCountsTheSameForBoth() {
        Race.Rule rule = Homes.MOVE.at(DECEMBER);
        assertEquals(8933, rule.share("Alex", 9925));
        assertEquals(7619, rule.share("Sam", 7619));
        assertEquals("0.90", rule.multiplier("Alex"));
        assertNull(rule.multiplier("Sam"));
        assertEquals("8,933", CalorieRace.text(8933));
        // Half a calorie rounds up, as on the iPhones.
        assertEquals(5, rule.share("Alex", 5));
        assertEquals(0, rule.share("Alex", -5));
    }

    @Test public void onlyAPlausibleMonthOfCaloriesIsATotal() {
        long at = midnight("2027-01-12");
        assertNull(CalorieRace.Total.of("Alex", "2027-1", "500", at));
        assertNull(CalorieRace.Total.of("Alex", "January", "500", at));
        assertNull(CalorieRace.Total.of("Alex", "2027-01", "0", at));
        assertNull(CalorieRace.Total.of("Alex", "2027-01", "1000001", at));
        assertNull(CalorieRace.Total.of("Alex", "2027-01", "12.5", at));
        assertNull(CalorieRace.Total.of("", "2027-01", "500", at));
        assertNull(CalorieRace.Total.of(null, "2027-01", "500", at));
        assertNull(CalorieRace.Total.of("Alex", "2027-01", "500", 0));
    }

    @Test public void theNewestReadingOfAMonthCountsAndSurvivesARestart() {
        long at = midnight("2027-01-12");
        CalorieRace race = race(total("Alex", "2027-01", 9000, at), total("Sam", "2027-01", 7619, at), total("Alex", "2027-02", 100, at))
                .with(Arrays.asList(total("Alex", "2027-01", 9925, at + HOUR), total("Sam", "2027-01", 5000, at - HOUR)));
        assertEquals(9925, race.total("Alex", JANUARY).calories);
        assertEquals(7619, race.total("Sam", JANUARY).calories);
        CalorieRace saved = CalorieRace.decode(race.encode(), Homes.MOVE);
        assertEquals(race.encode(), saved.encode());
        assertEquals(at + HOUR, saved.total("Alex", JANUARY).readAt);
        assertEquals(8933, saved.score("Alex", JANUARY));
        assertEquals(8933 + 90, saved.score("Alex"));
        // "All time" starts with December, the first month raced this way.
        assertEquals(8933 + 90 + 9000, saved.with(Arrays.asList(total("Alex", "2026-12", 10000, at), total("Alex", "2026-11", 17250, at))).score("Alex"));
        assertEquals(0, saved.score("Sam", DECEMBER));
        for (String damaged : new String[]{null, "", "{", "{}", "[1,null,{\"rider\":\"Alex\"}]"})
            assertEquals("[]", CalorieRace.decode(damaged, Homes.MOVE).encode());
    }

    @Test public void iCloudRecordsAreReadStrictlyAndForThisHouseholdOnly() {
        String body = CalorieRace.queryBody();
        assertTrue(body, body.contains("\"fieldName\":\"kind\"") && body.contains("\"value\":\"calories\"") && body.contains("\"recordType\":\"Event\""));
        String response = "{\"records\":[" + String.join(",",
                record("calories", "Alex", "2027-01", "9925"), record("calories", "Sam", "2027-01", "7619"),
                record("lead", "Sam", "2027-01", "7700"), record("calories", "Someone", "2027-01", "99999"),
                record("calories", "Alex", "Jan", "1"), "{\"recordName\":\"x\",\"serverErrorCode\":\"THROTTLED\"}", "null") + "]}";
        List<CalorieRace.Total> found = CalorieRace.parse(response, RIDERS);
        assertEquals(2, found.size());
        assertEquals(1800000000123L, found.get(0).readAt);
        assertEquals(8933, new CalorieRace(found, Homes.MOVE).score("Alex", JANUARY));
        assertTrue(CalorieRace.parse("not json", RIDERS).isEmpty());
    }
    private static String record(String kind, String rider, String title, String body) {
        return "{\"recordName\":\"r\",\"recordType\":\"Event\",\"fields\":{\"kind\":{\"value\":\"" + kind + "\",\"type\":\"STRING\"},\"rider\":{\"value\":\"" + rider
                + "\"},\"title\":{\"value\":\"" + title + "\"},\"body\":{\"value\":\"" + body + "\"},\"at\":{\"value\":1800000000123,\"type\":\"TIMESTAMP\"}}}";
    }

    @Test public void decemberIsTheFirstMonthDecidedByCaloriesAndNovemberStaysMiles() {
        long now = midnight("2026-12-29"), first = midnight("2026-12-01");
        assertEquals(Leaderboard.Metric.DISTANCE, Homes.MOVE.at(first - 1).counts);
        assertEquals("from midnight at home", Leaderboard.Metric.CALORIES, Homes.MOVE.at(first).counts);
        List<Leaderboard.Ride> rides = Arrays.asList(ride("n", "Sam", midnight("2026-11-20"), 5), ride("d", "Sam", midnight("2026-12-05"), 50));
        CalorieRace race = race(total("Alex", "2026-12", 9925, now), total("Sam", "2026-12", 7619, now));
        Prize.Bonus bonus = (month, at) -> Collections.singletonMap("Sam", 5000L);
        Prize.Month december = Prize.current(rides, RIDERS, now, Homes.MOVE, bonus, race);
        assertTrue(december.calories());
        assertEquals(Collections.singletonList("Alex"), december.winners);
        assertEquals("8,933 cal", RaceText.words(december.metric(), december.total("Alex"))); // as the prize sheet shows it
        assertEquals("1,314 cal", december.metric().words(december.lead()));
        assertEquals(0, december.bonusScore("Sam")); // no ride, point or challenge adds to it
        assertFalse(december.complete);
        assertEquals("Alex 8,933 cal  ·  Sam 7,619 cal", BoardScreen.monthLine(december));
        Prize.Month november = Prize.completed(rides, RIDERS, now, Homes.MOVE, bonus, race).get(0);
        assertTrue(november.complete && !november.calories());
        assertEquals(Leaderboard.Metric.DISTANCE, november.metric());
        assertEquals(100, (int) november.dollars.get("Sam"));
        assertEquals("another home goes on with points", Leaderboard.Metric.POINTS, Prize.current(rides, RIDERS, now, Homes.POINTS, null, null).metric());
    }

    @Test public void aFinishedMonthPaysOnceBothIPhonesHaveCountedItToTheEnd() {
        long february = midnight("2027-02-01"), counted = february + CalorieRace.SETTLING_MS, now = february + 12 * HOUR;
        CalorieRace race = race(total("Alex", "2027-01", 40000, counted), total("Sam", "2027-01", 35999, counted - 1));
        List<Prize.Month> months = Prize.completed(Collections.emptyList(), RIDERS, now, FROM_JANUARY, null, race);
        assertEquals(1, months.size());
        assertFalse(months.get(0).complete);
        assertTrue("Both final readings are needed to name a winner", months.get(0).winners.isEmpty());
        assertEquals(0, Prize.monthsWon(months, "Alex"));
        assertEquals(0, (int) Prize.totals(months, RIDERS).get("Alex"));
        assertTrue(EventRules.dueMonths(Collections.emptyList(), RIDERS, Collections.singletonList(JANUARY), now, Homes.MOVE, null, race).isEmpty());

        race = race.with(Collections.singletonList(total("Sam", "2027-01", 36001, counted)));
        months = Prize.completed(Collections.emptyList(), RIDERS, now, FROM_JANUARY, null, race);
        assertTrue(months.get(0).complete);
        assertEquals(Collections.singletonList("Sam"), months.get(0).winners); // 36,001 against 36,000
        assertEquals(1, Prize.monthsWon(months, "Sam"));
        assertEquals(100, (int) Prize.totals(months, RIDERS).get("Sam"));
        List<Prize.Month> due = EventRules.dueMonths(Collections.emptyList(), RIDERS, Collections.singletonList(JANUARY), now, Homes.MOVE, null, race);
        EventRules.Event news = EventRules.month(due.get(0), Collections.singletonMap("Sam", "Travel"));
        assertEquals("Sam wins January!", news.title);
        assertEquals("+$100 to the Travel fund · Sam 36,001 cal, Alex 36,000 cal", news.body);
    }

    @Test public void aFastPhoneCannotSettleTheMonthBeforeItsReading() {
        long counted = midnight("2027-02-01") + CalorieRace.SETTLING_MS;
        CalorieRace totals = race(total("Alex", "2027-01", 50, counted), total("Sam", "2027-01", 45, counted + 1));
        for (long now : new long[] {counted - 1, counted}) {
            Prize.Month pending = Prize.month(Collections.emptyList(), RIDERS, JANUARY, now, Homes.MOVE, null, totals);
            assertFalse(pending.complete);
            assertTrue(pending.winners.isEmpty());
            assertEquals(0, (int) pending.dollars.get("Alex"));
            assertEquals(0, (int) pending.dollars.get("Sam"));
            assertTrue(EventRules.dueMonths(Collections.emptyList(), RIDERS, Collections.singletonList(JANUARY),
                    now, Homes.MOVE, null, totals).isEmpty());
        }
        Prize.Month settled = Prize.month(Collections.emptyList(), RIDERS, JANUARY, counted + 1, Homes.MOVE, null, totals);
        assertTrue(settled.complete);
        assertEquals(50, (int) settled.dollars.get("Alex"));
        assertEquals(50, (int) settled.dollars.get("Sam"));
    }

    @Test public void aMonthOneIPhoneNeverCountedIsNeverPaid() {
        CalorieRace race = race(total("Alex", "2027-01", 40000, midnight("2027-02-02")));
        List<Prize.Month> months = Prize.completed(Collections.emptyList(), RIDERS, midnight("2027-02-20"), FROM_JANUARY, null, race);
        assertFalse(months.get(0).complete);
        assertEquals(0, (int) months.get(0).dollars.get("Alex"));
    }

    @Test public void aMissingScoreIsNotZeroAndDoesNotGiveTheOtherRiderALead() {
        long now = midnight("2027-01-20");
        CalorieRace race = race(total("Alex", "2027-01", 2000, now));
        Prize.Month month = Prize.current(Collections.emptyList(), RIDERS, now, Homes.MOVE, null, race);
        assertEquals(0, month.total("Sam")); // the prize sheet shows "—" for it, and why
        assertEquals("Not shared yet", BoardScreen.calorieNote(race, "Sam", now));
        assertTrue(month.winners.isEmpty());
        race = race.with(Collections.singletonList(total("Sam", "2027-01", 4000, now)));
        assertEquals(Collections.singletonList("Sam"), Prize.current(Collections.emptyList(), RIDERS, now, Homes.MOVE, null, race).winners);
    }

    @Test public void theBoardCountsPeopleWhoNeverRode() {
        long now = midnight("2027-02-12");
        CalorieRace race = race(total("Sam", "2027-01", 100, now), total("Sam", "2027-02", 7619, now), total("Alex", "2027-02", 8000, now));
        List<Leaderboard.Ride> rides = Collections.singletonList(ride("a", "Alex", now - HOUR, 5));
        List<Leaderboard.Entry> month = Leaderboard.calculate(rides, RIDERS, Leaderboard.Metric.CALORIES, Leaderboard.Period.MONTH, now, Homes.MOVE, Collections.emptyMap(), race);
        assertEquals("Sam", month.get(0).rider);
        assertEquals("7,619 cal", BoardScreen.score(Leaderboard.Metric.CALORIES, month.get(0)));
        assertEquals("7,200 cal", BoardScreen.score(Leaderboard.Metric.CALORIES, month.get(1)));
        assertEquals("—", BoardScreen.score(Leaderboard.Metric.RIDES, month.get(0)));
        List<Leaderboard.Entry> all = Leaderboard.calculate(rides, RIDERS, Leaderboard.Metric.CALORIES, Leaderboard.Period.ALL, now, Homes.MOVE, Collections.emptyMap(), race);
        assertEquals(7719, all.get(0).calories);
        assertEquals("—", BoardScreen.score(Leaderboard.Metric.CALORIES, new Leaderboard.Entry("Alex")));
    }

    @Test public void theRaceLineSpeaksInCaloriesAndARideNeverMovesIt() {
        Map<String, Long> saved = new LinkedHashMap<>();
        saved.put("Alex", 8039L); saved.put("Sam", 7619L);
        RideEngine engine = new RideEngine();
        engine.durationMs = 45 * MIN; engine.zoneMs[4] = 45 * MIN;
        assertEquals(0, RaceMath.liveScore(Leaderboard.Metric.CALORIES, engine));
        assertEquals("You lead Sam by 420 cal", RaceMath.standing("Alex", saved, 0, Leaderboard.Metric.CALORIES).line());
        assertEquals("421 cal to pass Alex", RaceMath.standing("Sam", saved, 0, Leaderboard.Metric.CALORIES).line());
        assertEquals("No calories yet this month", RaceMath.standing("Alex", Collections.singletonMap("Sam", 0L), 0, Leaderboard.Metric.CALORIES).words());
    }

    @Test public void aRideNeverAnnouncesALeadInACalorieMonth() {
        long at = midnight("2027-01-12");
        EventRules.Ride ride = new EventRules.Ride("r", "Alex", "", 45 * MIN, 45 * MIN, 0, 9000, 45 * MIN, 150, at, false).zones(new long[]{0, 0, 0, 0, 45 * MIN});
        List<EventRules.Event> events = EventRules.forRide(Collections.singletonList(ride), ride, RIDERS, Homes.MOVE, Collections.emptyMap(), at, null);
        assertEquals(1, events.size());
        assertEquals(EventRules.RIDE, events.get(0).kind);
    }

    @Test public void challengeResultsOnlyNameABonusWhileOneCounts() {
        // Weeks ending November 22 (before calories) and December 6 (calories), each with one long ride by Alex.
        String before = result("2026-11-16"), december = result("2026-11-30");
        assertTrue(before, before.endsWith("+1.0 bonus mi to Alex"));
        assertFalse(december, december.contains("bonus"));
    }
    private static String result(String monday) {
        LocalDate week = LocalDate.parse(monday);
        long start = midnight(monday);
        List<ChallengeRules.Ride> rides = Collections.singletonList(new ChallengeRules.Ride("a" + monday, "Alex", "free", 60 * MIN, 60 * MIN,
                16000, start + 10 * HOUR, new long[]{0, 0, 60 * MIN, 0, 0}, false));
        for (ChallengeRules.Note note : ChallengeRules.notes(week, rides, RIDERS, start + 8 * 24 * HOUR, Homes.MOVE, false))
            if (note.recordName.startsWith("event-challenge-result-") && note.title.startsWith("Alex won")) return note.body;
        throw new AssertionError("No head-to-head result in the week of " + monday);
    }
}
