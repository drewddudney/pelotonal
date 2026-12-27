package app.homegym.bike;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.*;
import static org.junit.Assert.*;

/** The weekly challenges for two riders. */
public class ChallengeRulesTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");
    private static final long MIN = 60000, HOUR = 60 * MIN, DAY = 24 * HOUR;
    private static final LocalDate MONDAY = LocalDate.of(2030, 4, 8);
    private static final long WEEK = 7 * DAY;
    private long start;

    @Before public void zone() { HomeTime.use("UTC"); start = HomeTime.start(MONDAY); }
    @After public void ownZone() { HomeTime.use(null); }

    private static ChallengeRules.Ride ride(String id, String rider, long at, long minutes, long[] zones) {
        return new ChallengeRules.Ride(id, rider, minutes * MIN, minutes * MIN, minutes * 500.0, at, zones);
    }
    private ChallengeRules.Result week(List<ChallengeRules.Ride> rides, long now, String... types) {
        return ChallengeRules.result(MONDAY, rides, RIDERS, now, types);
    }

    @Test public void everyDeviceWithTheSameRidesPicksTheSameThree() {
        assertEquals("2030-W15", ChallengeRules.weekId(MONDAY));
        List<ChallengeRules.Ride> rides = new ArrayList<>();
        for (int i = 1; i <= 8; i++) rides.add(ride("r" + i, RIDERS.get(i % 2), start - i * 3 * DAY, 30, new long[]{0, 0, 30 * MIN, 0, 0}));
        ChallengeRules.Week first = ChallengeRules.generate(MONDAY, rides, RIDERS);
        Collections.reverse(rides);
        rides.add(ride("later", "Alex", start + HOUR, 60, null)); // a ride of the week itself changes nothing
        ChallengeRules.Week second = ChallengeRules.generate(MONDAY, rides, RIDERS);
        assertEquals(3, first.challenges.size());
        for (int i = 0; i < 3; i++) {
            assertEquals(first.challenges.get(i).type, second.challenges.get(i).type);
            assertEquals(first.challenges.get(i).title, second.challenges.get(i).title);
            assertEquals(first.challenges.get(i).targets, second.challenges.get(i).targets);
            assertEquals(first.challenges.get(i).baselines, second.challenges.get(i).baselines);
        }
        assertEquals(ChallengeRules.COOP, first.challenges.get(0).kind);
        assertEquals(ChallengeRules.H2H, first.challenges.get(1).kind);
    }

    @Test public void weeksDifferAndOnlyAskForHeartRateWhenBothHaveIt() {
        Set<String> seen = new HashSet<>();
        for (int i = 0; i < 20; i++) {
            ChallengeRules.Week w = ChallengeRules.generate(MONDAY.plusWeeks(i), Collections.emptyList(), RIDERS);
            assertEquals("wild-streak", w.slot(ChallengeRules.WILD).type);
            seen.add(w.challenges.get(0).type + w.challenges.get(1).type);
        }
        assertTrue(seen.size() > 3);
    }

    @Test public void aTeamChallengePaysBothAsSoonAsItIsDone() {
        List<ChallengeRules.Ride> rides = Arrays.asList(
                ride("a", "Alex", start + 9 * HOUR, 80, null), ride("b", "Sam", start + DAY + 9 * HOUR, 52, null));
        // Without history the usual is 60 minutes each: together 60 + 60 and a tenth, rounded to five.
        ChallengeRules.Result half = week(rides, start + DAY, "coop-minutes", "h2h-days", "wild-streak");
        ChallengeRules.Progress open = half.slot(ChallengeRules.COOP);
        assertEquals("Ride 130 minutes together", open.challenge.title);
        assertEquals("open", open.status);
        assertEquals(80, open.combined);
        assertTrue(half.rewards.isEmpty());
        ChallengeRules.Result done = week(rides, start + 2 * DAY, "coop-minutes", "h2h-days", "wild-streak");
        assertEquals("done", done.slot(ChallengeRules.COOP).status);
        assertEquals(start + DAY + 9 * HOUR, done.slot(ChallengeRules.COOP).doneAt);
        assertEquals(2, done.rewards.size());
        for (ChallengeRules.Reward r : done.rewards) assertEquals(ChallengeRules.COOP_BONUS, r.bonus);
    }

    @Test public void headToHeadIsMeasuredAgainstEachRidersOwnUsual() {
        List<ChallengeRules.Ride> rides = new ArrayList<>();
        // Alex usually rides 120 minutes a week and Sam 40.
        for (int w = 1; w <= 4; w++) {
            rides.add(ride("a" + w, "Alex", start - w * WEEK + HOUR, 120, null));
            rides.add(ride("s" + w, "Sam", start - w * WEEK + HOUR, 40, null));
        }
        rides.add(ride("a", "Alex", start + HOUR, 90, null));
        rides.add(ride("s", "Sam", start + HOUR, 50, null));
        ChallengeRules.Result running = week(rides, start + DAY, "coop-days", "h2h-minutes", "wild-streak");
        assertEquals("Sam", running.slot(ChallengeRules.H2H).leader);
        assertEquals("nobody has won before the week is over", "", running.slot(ChallengeRules.H2H).winner);
        ChallengeRules.Result over = week(rides, start + WEEK, "coop-days", "h2h-minutes", "wild-streak");
        assertEquals("won", over.slot(ChallengeRules.H2H).status);
        assertEquals("Sam", over.slot(ChallengeRules.H2H).winner);
        assertEquals(750, (long) over.slot(ChallengeRules.H2H).relative.get("Alex"));
        assertEquals(1250, (long) over.slot(ChallengeRules.H2H).relative.get("Sam"));
        assertEquals("missed", over.slot(ChallengeRules.COOP).status);
        assertEquals(1, over.rewards.size());
        assertEquals(ChallengeRules.WIN_BONUS, over.rewards.get(0).bonus);
    }

    @Test public void aTiePaysBothAndAnEmptyWeekPaysNobody() {
        List<ChallengeRules.Ride> rides = Arrays.asList(ride("a", "Alex", start + HOUR, 20, null), ride("s", "Sam", start + DAY, 20, null));
        ChallengeRules.Progress tied = week(rides, start + WEEK, "coop-days", "h2h-days", "wild-streak").slot(ChallengeRules.H2H);
        assertEquals("tied", tied.status);
        assertEquals("", tied.winner);
        ChallengeRules.Result empty = week(Collections.emptyList(), start + WEEK, "coop-days", "h2h-days", "wild-streak");
        assertEquals("none", empty.slot(ChallengeRules.H2H).status);
        assertTrue(empty.rewards.isEmpty());
    }

    @Test public void streaksNeedTenMinutesOnDaysInARow() {
        List<ChallengeRules.Ride> rides = new ArrayList<>();
        for (String who : RIDERS) {
            rides.add(ride(who + 1, who, start + 8 * HOUR, 6, null));
            rides.add(ride(who + 2, who, start + 20 * HOUR, 6, null)); // twelve minutes in two rides are one day
            rides.add(ride(who + 3, who, start + DAY + 8 * HOUR, 9, null)); // a minute short
            rides.add(ride(who + 4, who, start + 2 * DAY + 8 * HOUR, 15, null));
        }
        assertEquals("open", week(rides, start + 3 * DAY, "coop-days", "h2h-days", "wild-streak").slot(ChallengeRules.WILD).status);
        for (String who : RIDERS) rides.add(ride(who + 5, who, start + 3 * DAY + 8 * HOUR, 15, null));
        assertEquals("done", week(rides, start + 4 * DAY, "coop-days", "h2h-days", "wild-streak").slot(ChallengeRules.WILD).status);
    }

    @Test public void damagedHeartRecordsCountForNothing() {
        List<ChallengeRules.Ride> rides = Arrays.asList(
                ride("a", "Alex", start + HOUR, 30, new long[]{0, 0, 40 * MIN, 0, 0}),              // longer than the ride
                ride("b", "Alex", start + 2 * HOUR, 30, new long[]{Long.MAX_VALUE, 1, 0, 0, 0}),
                ride("c", "Sam", start + HOUR, 30, new long[]{5 * MIN, 5 * MIN, 10 * MIN, 5 * MIN, 5 * MIN}));
        ChallengeRules.Progress p = week(rides, start + DAY, "coop-days", "h2h-days", "wild-zone").slot(ChallengeRules.WILD);
        assertEquals(20, p.combined);
        assertEquals(0, (long) p.values.get("Alex"));
    }

    @Test public void theMonthsBonusTakesEveryRewardDatedInIt() {
        List<ChallengeRules.Ride> rides = new ArrayList<>();
        for (int d = 0; d < 28; d++) for (String who : RIDERS)
            rides.add(ride(who + d, who, start + d * DAY + 8 * HOUR, who.equals("Alex") ? 40 : 35, null));
        long now = HomeTime.start(LocalDate.of(2030, 6, 1));
        Map<String, Long> april = ChallengeRules.bonus(rides, RIDERS, YearMonth.of(2030, 4), now);
        Map<String, Long> may = ChallengeRules.bonus(rides, RIDERS, YearMonth.of(2030, 5), now);
        long paid = 0;
        for (ChallengeRules.Result w : ChallengeRules.past(rides, RIDERS, now, 20)) for (ChallengeRules.Reward r : w.rewards) paid += r.bonus;
        assertTrue(april.get("Alex") > 0);
        assertEquals(paid, april.get("Alex") + april.get("Sam") + may.get("Alex") + may.get("Sam"));
        ChallengeRules.Record record = ChallengeRules.record(ChallengeRules.past(rides, RIDERS, now, 20), RIDERS);
        assertTrue(record.coopDone > 0 && record.coopDone <= record.coopTotal);
    }

    @Test public void aNewPairHasNoMissedWeeksBeforeItsFirstRide() {
        assertTrue(ChallengeRules.past(Collections.emptyList(), RIDERS, start, 8).isEmpty());
        List<ChallengeRules.Ride> rides = Arrays.asList(
                ride("a", "Somebody else", start - 3 * WEEK, 30, null), ride("b", "Alex", start - WEEK, 30, null));
        assertEquals(1, ChallengeRules.past(rides, RIDERS, start, 8).size());
    }
}
