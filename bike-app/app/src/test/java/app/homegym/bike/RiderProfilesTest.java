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
        assertTrue(solo.pair().isEmpty());
        assertEquals(p.id, solo.current("Sam"));
        assertEquals(-1, solo.slot(p.id));
        assertEquals("", solo.wearer(0));
        assertEquals("", solo.wearer(1));
        assertFalse(BlePackets.watchBelongsToRider(0, solo.slot(p.id)));
        assertFalse(BlePackets.watchBelongsToRider(-1, solo.slot(p.id)));
    }

    @Test public void twoRidersMakeAPairAndAThirdEndsIt() {
        RiderProfiles.Profile alex = local("Alex", 0), sam = local("Sam", 1), kai = local("Kai", -1);
        RiderProfiles two = RiderProfiles.empty().with(alex).with(sam);
        assertEquals(Arrays.asList(alex.id, sam.id), two.pair());
        assertEquals(sam.id, two.current(sam.id));
        assertEquals("without a server nobody shares a points race", Leaderboard.Metric.DISTANCE, two.raceMetric(alex.id));
        assertTrue(two.competition.isEmpty());
        RiderProfiles three = RiderProfiles.decode(two.with(kai).encode());
        assertEquals(3, three.active.size());
        assertTrue(three.pair().isEmpty());
        assertThrows(IllegalArgumentException.class, () -> two.with(local("Guest", 0)));
    }

    @Test public void slotNumbersAreExplicitAndReversible() {
        RiderProfiles.Profile p = local("River", 1), q = local("Kai", 0);
        RiderProfiles roster = RiderProfiles.decode(RiderProfiles.empty().with(p).with(q).encode());
        assertEquals(q.id, roster.wearer(0));
        assertEquals(p.id, roster.wearer(1));
        assertEquals("", roster.wearer(-1));
        assertEquals("", roster.wearer(2));
        assertTrue(roster.pair().contains(p.id));
        assertThrows(IllegalArgumentException.class, () -> roster.with(local("Pat", 1)));
        RiderProfiles released = roster.with(new RiderProfiles.Profile(p.id, p.name, p.color, -1, false));
        assertTrue(released.slotAvailable(1, q.id));
        assertEquals("", released.wearer(1));
    }

    @Test public void historyAndSettingsSurviveRenameHideAndRestore() {
        RiderProfiles.Profile rider = local("  Ana   María ", -1);
        assertEquals("Ana María", rider.name);
        RiderProfiles original = RiderProfiles.empty().with(local("Pat", -1)).with(rider);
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
                new Leaderboard.Ride("ride1", rider.id, 120000, 0, 0, now, 0)),
                restored.active, Leaderboard.Metric.TIME, Leaderboard.Period.ALL, now);
        assertEquals(rider.id, board.get(0).rider);
        assertEquals(120000, board.get(0).durationMs);
        assertEquals(0, board.get(1).durationMs);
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
