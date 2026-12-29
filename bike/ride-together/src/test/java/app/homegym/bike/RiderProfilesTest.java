package app.homegym.bike;

import java.util.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class RiderProfilesTest {
    private RiderProfiles.Profile local(String name, int slot) {
        return new RiderProfiles.Profile(RiderProfiles.newId(), name, 3, slot, false);
    }

    @Test public void freshBikeDoesNotBindPeopleByNameOrPosition() {
        RiderProfiles empty = RiderProfiles.empty();
        assertTrue(empty.active.isEmpty());
        assertEquals("", empty.current("Alex"));
        RiderProfiles.Profile p = local("Sam", -1);
        RiderProfiles solo = RiderProfiles.decode(empty.with(p).encode());
        assertTrue(solo.gym.isEmpty());
        assertTrue(solo.pair(new Race(Leaderboard.Metric.POINTS, true)).isEmpty());
        assertEquals(p.id, solo.current("Sam"));
        assertEquals(-1, solo.slot(p.id));
        assertEquals("", solo.wearer(0));
        assertEquals("", solo.wearer(1));
        assertFalse(BlePackets.watchBelongsToRider(0, solo.slot(p.id)));
        assertFalse(BlePackets.watchBelongsToRider(-1, solo.slot(p.id)));
    }

    @Test public void guestsChangeNothingBetweenTheTwoWhoRace() {
        RiderProfiles roster = Homes.pair().with(local("Jordan", -1)).with(local("Pat", -1));
        roster = RiderProfiles.decode(roster.encode());
        assertEquals(4, roster.active.size());
        assertEquals("Alex", roster.wearer(0));
        assertEquals("Sam", roster.wearer(1));
        assertEquals("Sam", roster.current("Sam"));
        assertEquals(-1, roster.slot(roster.active.get(2)));
        long start = Homes.midnight("2026-12-01");
        String guest = roster.active.get(2);
        assertEquals(Homes.RIDERS, roster.racers(Homes.MOVE));
        assertEquals(Homes.RIDERS, roster.pair(Homes.MOVE));
        assertEquals(Leaderboard.Metric.DISTANCE, roster.raceMetric(Homes.MOVE, "Sam", start - 1));
        assertEquals(Leaderboard.Metric.CALORIES, roster.raceMetric(Homes.MOVE, "Sam", start));
        assertFalse(roster.earnsPoints(Homes.MOVE, "Sam", start));
        assertTrue(roster.earnsPoints(Homes.POINTS, "Sam", start));
        assertFalse("before the first month", roster.racing(Homes.MOVE, "Sam", Homes.midnight("2026-09-30")));
        assertFalse(roster.racing(Homes.MOVE, guest, start));
        assertEquals(Leaderboard.Metric.DISTANCE, roster.raceMetric(Homes.MOVE, guest, start));
        assertTrue("a guest sees the Board", roster.board(Homes.MOVE, guest, start));
        assertEquals("in points, for want of a Move ring", Leaderboard.Metric.POINTS, roster.boardMetric(Homes.MOVE, guest, start));
        Race private_ = new Race(Homes.MOVE.rules, Homes.RIDERS, null, false);
        assertFalse(roster.board(private_, guest, start));
        assertThrows(IllegalArgumentException.class, () -> Homes.pair().with(local("Guest", 0)));
    }

    @Test public void slotNumbersAreExplicitAndReversible() {
        RiderProfiles.Profile p = local("River", 1), q = local("Kai", 0);
        RiderProfiles roster = RiderProfiles.decode(RiderProfiles.empty().with(p).with(q).encode());
        assertEquals(q.id, roster.wearer(0));
        assertEquals(p.id, roster.wearer(1));
        assertEquals("", roster.wearer(-1));
        assertEquals("", roster.wearer(2));
        assertTrue(roster.pair(new Race(Leaderboard.Metric.DISTANCE, true)).contains(p.id));
        assertThrows(IllegalArgumentException.class, () -> roster.with(local("Ben", 1)));
        RiderProfiles released = roster.with(new RiderProfiles.Profile(p.id, p.name, p.color, -1, false));
        assertTrue(released.slotAvailable(1, q.id));
        assertEquals("", released.wearer(1));
    }

    @Test public void historyAndSettingsSurviveRenameHideAndRestore() {
        RiderProfiles.Profile rider = local("  Ana   María ", -1);
        assertEquals("Ana María", rider.name);
        RiderProfiles original = Homes.pair().with(rider);
        RiderProfiles edited = original.with(new RiderProfiles.Profile(rider.id, "李 / Jo: 🚴", 4, -1, false));
        assertEquals("Ana María", original.name(rider.id));
        RiderProfiles hidden = edited.with(new RiderProfiles.Profile(rider.id, edited.name(rider.id), 4, -1, true));
        assertFalse(hidden.active.contains(rider.id));
        assertNotEquals(rider.id, hidden.current(rider.id));
        RiderProfiles restored = RiderProfiles.decode(hidden.encode()).with(edited.all.get(rider.id));
        assertEquals("李 / Jo: 🚴", restored.name(rider.id));
        assertEquals(4, restored.color(rider.id));
        assertTrue(restored.current(rider.id).matches("p[0-9a-f]{32}"));
        long now = 1700000000000L;
        List<Leaderboard.Entry> board = Leaderboard.calculate(Collections.singletonList(
                new Leaderboard.Ride("ride1", rider.id, 120000, 0, 0, now)),
                restored.active, Leaderboard.Metric.TIME, Leaderboard.Period.ALL, now);
        assertEquals(rider.id, board.get(0).rider);
        assertEquals(120000, board.get(0).durationMs);
        assertEquals(0, board.get(1).durationMs);
    }

    @Test public void cloudChangesCannotUploadOrDeleteLocalOnlyRides() {
        Set<String> local = new HashSet<>(Arrays.asList("claimed", "on-bike", "remove", "publish"));
        Set<String> localOnly = new HashSet<>(Arrays.asList("claimed", "on-bike"));
        Map<String, Boolean> cloud = new HashMap<>();
        cloud.put("claimed", true);
        cloud.put("remove", true);
        cloud.put("restore", false);
        cloud.put("deleted", false);
        SyncPlan plan = SyncPlan.plan(local, Collections.singleton("deleted"), cloud, localOnly);
        assertEquals(Collections.singleton("remove"), plan.removeLocally);
        assertEquals(Collections.singleton("publish"), plan.upload);
        assertEquals(Collections.singleton("restore"), plan.addFromCloud);
        assertEquals(Collections.singleton("deleted"), plan.uploadDeletions);
    }

    @Test public void aPairHasNoMissedChallengesFromBeforeItsFirstRide() {
        List<String> pair = Arrays.asList("one", "two");
        long now = Homes.at("2026-12-23T14:00");
        Race race = new Race(Leaderboard.Metric.DISTANCE, true);
        assertTrue(ChallengeRules.past(Collections.emptyList(), pair, now, 8, race, false).isEmpty());
        List<ChallengeRules.Ride> rides = Arrays.asList(
                new ChallengeRules.Ride("a", "other", "free", 60000, 0, 0, now - 21*86400000L, null, false),
                new ChallengeRules.Ride("b", "one", "free", 60000, 0, 0, now - 7*86400000L, null, false));
        assertEquals(1, ChallengeRules.past(rides, pair, now, 8, race, false).size());
    }

    /** The same names as in the tests of the gym's server and the iPhone. */
    @Test public void initialsAreTheFirstLettersOfTheFirstAndTheLastWord() {
        String[][] all = {{"Alex", "A"}, {"Sam", "S"}, {"mary ann lee", "ML"}, {"de la Cruz", "DC"}, {" Ben  de  Groot ", "BG"}, {"élodie", "É"}, {"E\u0301lodie", "É"},
                {"Jean-Luc Picard", "JP"}, {"O'Neil", "O"}, {"Straße ßa", "SS"}, {"7 of 9", "79"}, {"\u00a0Ana\u2003Diaz\n", "AD"}, {"", ""}, {"  ", ""},
                {"💪 Ana", "A"}, {"Ana 💪", "A"}, {"💪", "💪"}, {"李小龙", "李"}, {"Нина Орлова", "НО"}, {"محمد علي", "مع"}, {"\uD835\uDC00na", "\uD835\uDC00"}};
        for (String[] one : all) assertEquals(one[0], one[1], RiderProfiles.initials(one[0]));
    }

    /** Black pages, sheets, the empty part of a bar, a note, and the lit page in the dock. */
    private static final int[] GROUNDS = {0xff000000, 0xff1c1c1e, 0xff2c2c2e, 0xff242426, 0xff3d3d41};

    @Test public void theEightColorsAreReadableAsTheyAre() {
        for (int color : RiderProfiles.COLORS) for (int ground : GROUNDS) assertEquals(RiderProfiles.hex(color), color, RiderProfiles.readable(color, ground));
    }

    @Test public void aColorTooDarkToReadGetsLighterOnlyUntilItCanBe() {
        for (int dark : new int[]{0xff000080, 0xff000000, 0xff400000, 0xff123456, 0xff2c2c2e}) for (int ground : GROUNDS) {
            int shown = RiderProfiles.readable(dark, ground);
            double contrast = RiderProfiles.contrast(shown, ground);
            assertTrue(RiderProfiles.hex(dark) + " " + contrast, contrast >= 3 && contrast < 3.4);
        }
        int navy = RiderProfiles.readable(0xff000080, 0xff000000);
        assertTrue("still blue", (navy & 255) > ((navy >> 16) & 255) + 60 && ((navy >> 16) & 255) == ((navy >> 8) & 255));
        assertEquals("bright enough already", 0xffff0000, RiderProfiles.readable(0xffff0000, 0xff000000));
        assertEquals(21, RiderProfiles.contrast(0xffffffff, 0xff000000), .001);
    }

    @Test public void invalidNamesAndDuplicateKeysAreRejected() {
        RiderProfiles roster = RiderProfiles.empty().with(local("José", -1));
        for (String invalid : Arrays.asList("", "  ", "\u200b", "\u00a0\n", "a\u202eb",
                "1234567890123456789012345", "JOSE\u0301", "  josé  ")) {
            assertThrows(IllegalArgumentException.class, () -> roster.with(local(invalid, -1)));
        }
        String row = roster.encode().substring(1, roster.encode().length()-1);
        assertThrows(IllegalArgumentException.class, () -> RiderProfiles.decode("["+row+","+row+"]"));
        assertThrows(IllegalArgumentException.class, () -> new RiderProfiles.Profile("../", "A", 0, -1, false));
    }
}
