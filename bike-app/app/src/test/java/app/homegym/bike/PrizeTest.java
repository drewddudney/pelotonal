package app.homegym.bike;

import org.junit.After;
import org.junit.Before;
import org.junit.Test;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.*;
import static org.junit.Assert.*;

/** The home server's monthly prize, worked out from saved rides. */
public class PrizeTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");
    private static final long MIN = 60000;

    @Before public void zone() { HomeTime.use("Europe/London"); }
    @After public void ownZone() { HomeTime.use(null); }

    private static long at(String date) { return HomeTime.start(LocalDate.parse(date)); }
    private static Leaderboard.Ride ride(String id, String rider, long at, int zone, long minutes) {
        long[] zones = new long[5];
        if (zone > 0) zones[zone - 1] = minutes * MIN;
        return new Leaderboard.Ride(id, rider, minutes * MIN, 0, minutes * MIN, at, 0, zone > 0 ? zones : null);
    }

    @Test public void harderMinutesBeatLongerRides() {
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("a", "Alex", at("2030-04-10"), 1, 60),   // 30 points
                ride("b", "Sam", at("2030-04-10"), 5, 30),    // 90 points
                ride("b", "Sam", at("2030-04-10"), 5, 30));   // the same ride counts once
        List<Prize.Month> months = Prize.completed(rides, RIDERS, YearMonth.of(2030, 4), at("2030-05-02"), null, 40);
        assertEquals(1, months.size());
        Prize.Month april = months.get(0);
        assertTrue(april.complete);
        assertEquals(3000, april.points("Alex"));
        assertEquals(9000, april.points("Sam"));
        assertEquals(Collections.singletonList("Sam"), april.winners);
        assertEquals(40, (int) april.dollars.get("Sam"));
        assertEquals(0, (int) april.dollars.get("Alex"));
        assertEquals("Alex 30 pts  ·  Sam 90 pts", BoardScreen.monthLine(april, id -> id));
        assertEquals(40, (int) Prize.totals(months, RIDERS).get("Sam"));
        assertEquals(1, Prize.monthsWon(months, "Sam"));
    }

    @Test public void aTieSplitsItAndAMonthWithoutPointsPaysNothing() {
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("a", "Alex", at("2030-03-04"), 3, 20), ride("b", "Sam", at("2030-03-05"), 4, 10),
                ride("c", "Alex", at("2030-04-04"), 0, 90)); // no heart rate
        List<Prize.Month> months = Prize.completed(rides, RIDERS, YearMonth.of(2030, 3), at("2030-05-01"), null, 40);
        assertTrue(months.get(0).winners.isEmpty());
        assertEquals(0, (int) months.get(0).dollars.get("Alex"));
        assertEquals(RIDERS, months.get(1).winners);
        assertEquals(20, (int) months.get(1).dollars.get("Alex"));
    }

    @Test public void theSameRideIdCountsAgainInAnotherMonthOnly() {
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("same", "Alex", at("2030-03-01"), 0, 10), ride("same", "Alex", at("2030-03-01") + 1, 5, 10),
                ride("same", "Alex", at("2030-04-01"), 5, 10));
        List<Prize.Month> months = Prize.completed(rides, RIDERS, YearMonth.of(2030, 3), at("2030-05-01"), null, 40);
        assertEquals(Collections.singletonList("Alex"), months.get(0).winners);
        assertEquals("the first record of an ID is the ride", Collections.emptyList(), months.get(1).winners);
    }

    @Test public void theBonusCountsButShowsApart() {
        List<Leaderboard.Ride> rides = Arrays.asList(
                ride("a", "Alex", at("2030-04-10"), 4, 10),  // 20 points
                ride("b", "Sam", at("2030-04-10"), 5, 6));   // 18 points
        Prize.Bonus bonus = (month, now) -> Collections.singletonMap("Sam", ChallengeRules.TIE_BONUS);
        Prize.Month month = Prize.current(rides, RIDERS, at("2030-04-11"), bonus);
        assertFalse(month.complete);
        assertEquals(1800, month.points("Sam"));
        assertEquals(2300, month.total("Sam"));
        assertEquals(300, month.lead());
        assertEquals(Collections.singletonList("Sam"), month.winners);
        assertEquals("nothing is paid before the month ends", 0, (int) month.dollars.get("Sam"));
        assertEquals("Alex 20 pts  ·  Sam 18 pts + 5 bonus", BoardScreen.monthLine(month, id -> id));
    }

    @Test public void withoutAServerThereIsNoPrize() {
        assertNull(Prize.parseStart(null));
        assertTrue(Prize.completed(Collections.emptyList(), RIDERS, null, at("2030-05-01"), null, 40).isEmpty());
        assertEquals(YearMonth.of(2030, 4), Prize.parseStart("2030-04"));
    }

    @Test public void theServersZoneDecidesWhichMonthARideIsIn() {
        long lateEvening = at("2030-05-01") - 30 * MIN; // 23:30 on 30 April in London, already May in Tokyo
        assertEquals(YearMonth.of(2030, 4), HomeTime.month(lateEvening));
        HomeTime.use("Asia/Tokyo");
        assertEquals(YearMonth.of(2030, 5), HomeTime.month(lateEvening));
        HomeTime.use("Nowhere/Here");
        assertEquals("an unknown zone falls back to the bike's own", java.time.ZoneId.systemDefault(), HomeTime.zone());
    }
}
