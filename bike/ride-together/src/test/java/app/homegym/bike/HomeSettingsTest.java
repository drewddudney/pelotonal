package app.homegym.bike;

import org.junit.Test;
import java.time.LocalDate;
import java.util.*;
import static org.junit.Assert.*;

/** What the people of the home set, and what happens when it changed on both sides. */
public class HomeSettingsTest {
    private static final String A = "p11111111111111111111111111111111", B = "p22222222222222222222222222222222";
    private static final Map<String, String> IDS = Map.of(A, "Alex", B, "Sam");

    private static HomeAnswer answer(String settings) { return HomeRidersTest.answer(settings, HomeRidersTest.person(A, "Alex", ""), HomeRidersTest.person(B, "Sam", "")); }

    @Test public void theLastWordCountsAndAChangeMadeHereWaitsForItsTurn() {
        assertEquals("the server's, where nobody chose here", 90L, (long)HomeSettings.settle(0L, 0L, null, 90L, true));
        assertEquals("what was here before the first time", 120L, (long)HomeSettings.settle(120L, 0L, null, 90L, true));
        assertEquals("changed there", 60L, (long)HomeSettings.settle(90L, 0L, 90L, 60L, true));
        assertEquals("changed here and still to go", 150L, (long)HomeSettings.settle(150L, 0L, 90L, 90L, true));
        assertEquals("changed on both sides", 150L, (long)HomeSettings.settle(150L, 0L, 90L, 60L, true));
        assertEquals("taken away there", 0L, (long)HomeSettings.settle(90L, 0L, 90L, null, true));
        assertEquals("never had one there", 90L, (long)HomeSettings.settle(90L, 0L, null, null, true));
    }

    @Test public void whatOnlyThisBikeCanTakeAwayStaysWhenTheServerHasLostIt() {
        HomeOutbox.Fund shoes = new HomeOutbox.Fund("New Shoes", 120), trip = new HomeOutbox.Fund("A Trip", 300), none = HomeOutbox.Fund.NONE;
        assertEquals("the server begins anew or was put back", shoes, HomeSettings.settle(shoes, none, shoes, null, false));
        assertEquals("changed here meanwhile", trip, HomeSettings.settle(trip, none, shoes, null, false));
        assertEquals("taken away here", none, HomeSettings.settle(none, none, shoes, null, false));
        assertEquals("the first time", shoes, HomeSettings.settle(shoes, none, null, null, false));
        assertEquals("an empty one is somebody's word", none, HomeSettings.settle(shoes, none, shoes, none, false));
        assertEquals("and so is another one", trip, HomeSettings.settle(shoes, none, shoes, trip, false));
        assertEquals(90L, (long)HomeSettings.settle(90L, 0L, 90L, null, false));
    }

    @Test public void theRaceComesInTheBikesOwnIds() {
        HomeAnswer home = answer("{\"race\":{\"counts\":\"points\",\"challenges\":true,\"riders\":[\"" + A + "\",\"" + B + "\"],\"months\":[" +
                "{\"from\":\"2030-02\",\"counts\":\"distance\",\"challenges\":true,\"dollars\":50}," +
                "{\"from\":\"2030-04\",\"counts\":\"move\",\"challenges\":true,\"dollars\":50,\"percent\":{\"" + B + "\":70}}]}}");
        Race race = HomeSettings.race(home, IDS, null, false);
        assertEquals(Homes.RIDERS, race.riders);
        assertEquals(70, race.at(java.time.YearMonth.of(2030, 4)).percent("Sam"));
        assertTrue(race.moves());
        assertFalse(race.guests);
        LocalDate first = LocalDate.of(2030, 2, 18);
        assertFalse("the Monday this build knows", HomeSettings.race(home, IDS, first, false).challenges(first.minusWeeks(1)));
        for (String none : new String[]{"{}", "{\"race\":null}", "{\"race\":\"distance\"}", "{\"race\":{\"counts\":\"socks\",\"challenges\":true}}"})
            assertFalse(none, HomeSettings.race(answer(none), IDS, first, false).any());
    }

    @Test public void moveMonthsGoalsAndSavingsAreReadStrictly() {
        HomeAnswer home = answer("{\"move\":[{\"rider\":\"" + A + "\",\"month\":\"2030-04\",\"calories\":9000,\"at\":1900000000000}," +
                "{\"rider\":\"" + A + "\",\"month\":\"soon\",\"calories\":9000,\"at\":1900000000000},{\"rider\":\"nobody\",\"month\":\"2030-04\",\"calories\":9000,\"at\":1900000000000},7]," +
                "\"goalMinutes\":{\"" + A + "\":90,\"" + B + "\":100000},\"funds\":{\"" + A + "\":{\"name\":\" New Shoes \",\"target\":120},\"" + B + "\":7}}");
        List<CalorieRace.Total> moves = HomeSettings.moves(home, IDS);
        assertEquals(1, moves.size());
        assertEquals("Alex", moves.get(0).rider);
        assertEquals(90L, (long)HomeSettings.goal(home, A));
        assertNull(HomeSettings.goal(home, B));
        assertEquals(new HomeOutbox.Fund("New Shoes", 120), HomeSettings.fund(home, A));
        assertNull(HomeSettings.fund(home, B));
        assertTrue(HomeSettings.moves(answer("{}"), IDS).isEmpty());
        assertNull(HomeSettings.goal(answer("{}"), A));
    }
}
