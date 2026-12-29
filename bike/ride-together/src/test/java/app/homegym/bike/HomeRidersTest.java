package app.homegym.bike;

import org.junit.Test;
import java.util.*;
import static org.junit.Assert.*;

/** Who of the home is who on this bike. */
public class HomeRidersTest {
    private static final String HOME = "58ec372d-bceb-4d67-9e8c-edb002632167";
    private static final String A = "p11111111111111111111111111111111", B = "p22222222222222222222222222222222", C = "p33333333333333333333333333333333";
    private static final Set<String> NOBODY = Collections.emptySet();

    static String person(String key, String name, String more) {
        return "{\"key\":\"" + key + "\",\"name\":\"" + name + "\",\"color\":\"#47c9b2\",\"photo\":null" + more + "}";
    }
    static HomeAnswer answer(String settings, String... people) {
        return HomeAnswer.read("{\"version\":1,\"home\":\"" + HOME + "\",\"timeZone\":\"America/New_York\",\"people\":[" + String.join(",", people) + "],\"machines\":[]" +
                (settings == null ? "" : ",\"settings\":" + settings) + "}");
    }
    private static RiderProfiles join(RiderProfiles now, HomeAnswer answer) { return HomeRiders.dress(now, answer, HomeRiders.match(answer, now, NOBODY)); }

    @Test public void aNewBikeGetsEverybodyAndTheSameIdsAgainAfterAReset() {
        HomeAnswer home = answer("{}", person(A, "Alex", ",\"slot\":1"), person(B, "Sam", ",\"slot\":0"));
        RiderProfiles riders = join(RiderProfiles.empty(), home);
        assertEquals(2, riders.active.size());
        String alex = riders.gym.get(A);
        assertEquals("Alex", riders.name(alex));
        assertEquals(0xff47c9b2, riders.tint(alex));
        assertEquals(alex, riders.wearer(1));
        assertNotEquals("the server's keys are its own", A, alex);
        assertTrue(alex, alex.matches("p[0-9a-f]{32}"));
        assertEquals(riders.encode(), join(RiderProfiles.empty(), home).encode());
        assertSame("nothing new changes nothing", riders, join(riders, home));
        assertNotEquals("another home's person with the same key is somebody else", alex, HomeRiders.id("another", A));
    }

    @Test public void aNameNeverMakesAMatch() {
        RiderProfiles before = RiderProfiles.empty().with(new RiderProfiles.Profile(A, "Alex", 1, 1, false));
        HomeAnswer home = answer("{}", person(A, "Alex", ",\"slot\":1"), person(B, "Lane", ",\"slot\":0"));
        assertEquals(1, HomeRiders.strangers(home, before, NOBODY).size());
        assertEquals(2, HomeRiders.newcomers(home, before, NOBODY).size());
        RiderProfiles joined = join(before, home);
        assertEquals(3, joined.active.size());
        assertNotEquals("not even an id that looks like a key", A, joined.gym.get(A));
        assertEquals("the home says whose Watch is which", -1, joined.slot(A));
        assertEquals("Alex (2)", joined.name(joined.wearer(1)));
        assertEquals("Lane", joined.name(joined.wearer(0)));
        assertEquals("a guest doesn't race", Arrays.asList(joined.wearer(1), joined.wearer(0)), joined.racers(new Race(Leaderboard.Metric.TIME, false)));
    }

    @Test public void whoIsWhoIsChosenOnceAndHolds() {
        RiderProfiles before = RiderProfiles.empty().with(new RiderProfiles.Profile(B, "First", 0, -1, false));
        HomeAnswer home = answer("{}", person(A, "Alex", ",\"slot\":1"), person(B, "Lane", ",\"slot\":0"));
        RiderProfiles linked = RiderProfiles.decode(join(HomeRiders.link(before, Collections.singletonMap(A, B)), home).encode());
        assertEquals("their rides stay theirs", B, linked.gym.get(A));
        assertEquals("Alex", linked.name(B));
        assertEquals(B, linked.wearer(1));
        String second = linked.gym.get(B);
        RiderProfiles swapped = join(linked, answer("{}", person(B, "River", ",\"slot\":1"), person(A, "Renamed", ",\"slot\":0")));
        assertEquals("Renamed", swapped.name(B));
        assertEquals("River", swapped.name(second));
        assertEquals(second, swapped.wearer(1));
        assertTrue(BlePackets.watchBelongsToRider(0, swapped.slot(B)));
        assertThrows(IllegalArgumentException.class, () -> HomeRiders.link(linked, Collections.singletonMap(A, second)));
        assertThrows(IllegalArgumentException.class, () -> HomeRiders.link(before, Collections.singletonMap(A, "nobody")));
    }

    @Test public void theIdOfAnOlderAppIsTheRiderWhoHasItOrIsKnownToBeOfThisHome() {
        HomeAnswer home = answer("{}", person(A, "Alex", ",\"icloud\":\"Alex\",\"slot\":0"), person(B, "Sam", ",\"icloud\":\"Sam\""));
        RiderProfiles here = Homes.pair();
        assertTrue(HomeRiders.strangers(home, here, NOBODY).isEmpty());
        RiderProfiles dressed = join(here, home);
        assertEquals(here.all.keySet(), dressed.all.keySet());
        assertTrue("that id is link enough", dressed.gym.isEmpty());
        assertEquals("only one of them has a place now", -1, dressed.slot("Sam"));
        RiderProfiles reset = HomeRiders.dress(RiderProfiles.empty(), home, HomeRiders.match(home, RiderProfiles.empty(), Homes.RIDERS));
        assertEquals("a reset bike of this home", new HashSet<>(Homes.RIDERS), reset.all.keySet());
        assertEquals("another bike knows no such id", 0, join(RiderProfiles.empty(), home).all.keySet().stream().filter(Homes.RIDERS::contains).count());
    }

    @Test public void whoLeavesTheHomeStaysAsAGuestWithTheirRides() {
        RiderProfiles both = join(RiderProfiles.empty(), answer("{}", person(A, "Alex", ""), person(B, "Sam", "")));
        String sam = both.gym.get(B);
        RiderProfiles after = join(both, answer("{}", person(A, "Alex", ""), person(C, "Kai", "")));
        assertEquals(3, after.all.size());
        assertEquals("Sam", after.name(sam));
        assertEquals(new HashSet<>(Arrays.asList(A, C)), after.gym.keySet());
    }

    @Test public void theBikesOwnPlacesHoldUntilTheHomeSetsOne() {
        HomeAnswer none = answer("{}", person(A, "Alex", ",\"icloud\":\"Alex\",\"slot\":null"), person(B, "Sam", ",\"icloud\":\"Sam\""));
        RiderProfiles kept = join(Homes.pair(), none);
        assertEquals("Alex", kept.wearer(0));
        assertEquals("Sam", kept.wearer(1));
        HomeAnswer odd = answer("{}", person(A, "Alex", ",\"slot\":1"), person(B, "Sam", ",\"slot\":1"), person(C, "Kai", ",\"slot\":7"));
        RiderProfiles riders = join(RiderProfiles.empty(), odd);
        assertEquals("one Watch, one wearer", riders.gym.get(A), riders.wearer(1));
        assertEquals("", riders.wearer(0));
    }

    @Test public void aServerWithoutSettingsAddsNobody() {
        HomeAnswer old = answer(null, person(A, "Ana", ",\"icloud\":\"Alex\",\"slot\":1"), person(B, "Sam", ""));
        assertFalse(old.modern());
        RiderProfiles now = join(Homes.pair(), old);
        assertEquals("Ana", now.name("Alex"));
        assertEquals("and moves no Watch", 0, now.slot("Alex"));
        assertEquals(2, now.all.size());
        assertTrue(HomeRiders.newcomers(old, Homes.pair(), Homes.RIDERS).isEmpty());
    }

    @Test public void thirtyTwoPeopleWithTheLongestNamesAllFit() {
        String[] people = new String[32];
        for (int i = 0; i < 32; i++) people[i] = person(String.format("p%032x", i + 1), "Alexandria Montgomery-Fitzgerald the Younger", "");
        RiderProfiles riders = join(RiderProfiles.empty(), answer("{}", people));
        assertEquals(32, riders.active.size());
        assertEquals(32, new HashSet<>(riders.gym.values()).size());
    }
}
