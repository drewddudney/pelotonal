package app.homegym.bike;

import org.junit.Test;
import java.time.YearMonth;
import java.util.*;
import static org.junit.Assert.*;

public class EventRulesTest {
    private static final List<String> RIDERS = Arrays.asList("Alex", "Sam");

    private static long midnight(String date) {
        return Homes.midnight(date);
    }

    private static EventRules.Ride ride(String id, String rider, long at, double miles) {
        return new EventRules.Ride(id, rider, "", 1200000, 1200000, 0,
                miles * RideEngine.METERS_PER_MILE, 0, 0, at, false);
    }

    @Test public void goalCountsMondayButNotSundayOrTheCurrentRideTwice() {
        long monday = midnight("2026-11-02"); // After the clocks went back.
        EventRules.Ride current = ride("new", "Alex", monday + 3600000, 3);
        List<EventRules.Ride> all = Arrays.asList(
                ride("later", "Alex", current.completedAtMs + 1, 1),
                ride("sunday", "Alex", monday - 1, 2),
                ride("partner", "Sam", monday, 1),
                ride("first", "Alex", monday, 2),
                ride("first", "Alex", monday + 100, 2), current, current);
        EventRules.Event goal = EventRules.goal(all, current, 40);
        assertEquals("event-goal-Alex-2026-11-02", goal.recordName);
        assertEquals("40 of 40 min this week · 2 rides", goal.body);
        assertNull(EventRules.goal(all, current, 20));
        assertNull(EventRules.goal(all, current, 41));
    }

    @Test public void leadIncludesSameInstantAndBonusButExcludesPastMonthsAndSimulatedRides() {
        long at = midnight("2026-11-01");
        EventRules.Ride alex = ride("new", "Alex", at, 4);
        List<EventRules.Ride> all = Arrays.asList(alex, ride("partner", "Sam", at, 3),
                ride("earlier", "Sam", at - 1, 5), ride("later", "Sam", at + 1, 2),
                new EventRules.Ride("sim", "Sam", "", 1200000, 1200000, 0, 8200, 0, 0, at, true));
        Prize.Bonus bonus = (month, now) -> Collections.singletonMap("Sam", 50L);
        EventRules.Event lead = EventRules.lead(all, alex, RIDERS, Homes.POINTS, at, bonus);
        assertTrue(lead.body, lead.body.startsWith("Up 0.50 mi on Sam in November"));
        assertNull(EventRules.lead(all, alex, RIDERS, Homes.POINTS, at,
                (month, now) -> Collections.singletonMap("Sam", 100L)));
        assertNull(EventRules.lead(all, alex, RIDERS, Homes.POINTS, midnight("2026-12-01"), bonus));
    }

    @Test public void onlyUnannouncedFinishedMonthsNeedScoresIncludingEmptyMonths() {
        long november = midnight("2026-11-01");
        long february = midnight("2027-02-01");
        List<YearMonth> pending = EventRules.pendingMonths(Homes.POINTS, november, february, "2026-12"::equals);
        assertEquals(Arrays.asList(YearMonth.of(2026, 11), YearMonth.of(2027, 1)), pending);
        List<YearMonth> scored = new ArrayList<>();
        List<Prize.Month> results = EventRules.dueMonths(Arrays.asList(
                ride("old", "Sam", november - 1, 5), ride("start", "Alex", november, 3),
                ride("end", "Sam", february, 4)), RIDERS, pending, february, Homes.POINTS, (month, now) -> {
                    scored.add(month);
                    return Collections.emptyMap();
                }, null);
        assertEquals(pending, scored);
        assertEquals(Collections.singletonList("Alex"), results.get(0).winners);
        assertTrue(results.get(1).winners.isEmpty());
        assertEquals("event-month-2027-01", EventRules.month(results.get(1), Collections.emptyMap()).recordName);
        assertTrue(EventRules.pendingMonths(Homes.POINTS, november, february, key -> true).isEmpty());
        assertEquals(Collections.singletonList(Homes.OCTOBER),
                EventRules.pendingMonths(Homes.POINTS, 0, november, key -> false));
    }

    @Test public void partialUploadRetriesUntilEveryRecordIsConfirmed() {
        long at = midnight("2026-11-03");
        EventRules.Ride current = ride("new", "Alex", at, 4);
        List<EventRules.Event> events = EventRules.forRide(Collections.singletonList(current), current,
                RIDERS, Homes.POINTS, Collections.singletonMap("Alex", 20L), at, null);
        assertEquals(3, events.size());
        Map<String, List<EventRules.Event>> groups = Collections.singletonMap(current.id, events);
        Set<String> created = new HashSet<>(Arrays.asList("event-ride-new", "event-lead-new"));
        assertTrue(EventRules.confirmedRides(groups, created).isEmpty());
        created.add("event-goal-Alex-2026-11-02");
        assertEquals(Collections.singleton("new"), EventRules.confirmedRides(groups, created));
    }

    @Test public void aRideAndAMonthAreToldInTheBoardsWords() {
        long at = midnight("2026-10-20"), long_ = (6 * 60 + 5) * 60000 + 12000;
        assertEquals("Free Ride · 3.50 mi · 20:00", EventRules.ride(ride("short", "Sam", at, 3.5)).body);
        EventRules.Ride day = new EventRules.Ride("long", "Alex", "Scenic ride", long_, long_, 0,
                120.04 * RideEngine.METERS_PER_MILE, 0, 0, at, false);
        assertEquals("Scenic Ride · 120.0 mi · 6:05:12", EventRules.ride(day).body);
        Prize.Month october = EventRules.dueMonths(Arrays.asList(day, ride("short", "Sam", at, 3.5)), RIDERS,
                Collections.singletonList(Homes.OCTOBER), midnight("2026-11-01"), Homes.POINTS, null, null).get(0);
        assertEquals("+$100 to Alex’s fund · Alex 120.0 mi, Sam 3.50 mi",
                EventRules.month(october, Collections.emptyMap()).body);
    }
}
