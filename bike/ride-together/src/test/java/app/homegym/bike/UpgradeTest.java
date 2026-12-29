package app.homegym.bike;

import org.junit.After;
import org.junit.Test;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.time.YearMonth;
import java.util.*;
import java.util.function.Function;
import static org.junit.Assert.*;

/** What an older version of the app saved is there after an update, and a new bike begins with nothing. */
public class UpgradeTest {
    private static final long NOW = 1_800_000_000_000L;
    /** As 0.40 wrote them. */
    private static final String ROSTER = "[{\"id\":\"Alex\",\"name\":\"Alex\",\"color\":0,\"slot\":0,\"hidden\":false,\"tint\":\"#4DA3FF\"},{\"id\":\"Sam\",\"name\":\"Sam\",\"color\":1,\"slot\":1,\"hidden\":false}," +
            "{\"id\":\"p0123456789abcdef0123456789abcdef\",\"name\":\"Guest\",\"color\":2,\"slot\":-1,\"hidden\":false},{\"id\":\"p1123456789abcdef0123456789abcdef\",\"name\":\"Kai\",\"color\":1,\"slot\":-1,\"hidden\":true,\"tint\":\"#FFD449\"}]";
    private static final String BURNED = "[{\"rider\":\"Alex\",\"month\":\"2026-12\",\"calories\":\"9925\",\"at\":1800000000000},{\"rider\":\"Sam\",\"month\":\"2026-12\",\"calories\":\"7619\",\"at\":1800000000001}]";
    private static final String SENT = "{\"home\":\"58ec372d-bceb-4d67-9e8c-edb002632167\",\"revision\":1800000000000,\"whole\":1800000000000,\"goals\":{\"p11111111111111111111111111111111\":90}," +
            "\"rides\":{\"p11111111111111111111111111111111\":{\"r1\":\"c3e9b0fe465e0da7\"}}}";

    private static HomeSeed example() throws java.io.IOException {
        return HomeSeed.parse(new String(Files.readAllBytes(Paths.get("household.example.json")), StandardCharsets.UTF_8));
    }
    @After public void nobody() {
        Household.initialize(new MemoryPrefs(), HomeSeed.NONE);
        Homes.zone();
    }

    @Test public void theExampleOfAHomesOwnFileIsWhatTheAppReads() throws Exception {
        HomeSeed seed = example();
        assertEquals(Homes.RIDERS, seed.ids());
        assertEquals("America/New_York", seed.timeZone);
        assertEquals(seed.address, HomeClient.address(seed.address));
        assertEquals(64, seed.certificate.length());
        assertEquals(Homes.RIDERS, seed.race.riders);
        assertEquals(90, seed.race.at(YearMonth.of(2030, 4)).percent("Alex"));
        assertTrue(seed.race.moves() && seed.race.prizes());
        assertNotNull(seed.race.challengesFrom);
        RiderProfiles riders = seed.profiles();
        assertEquals("Alex", riders.wearer(0));
        assertEquals("Sam", riders.wearer(1));
        assertNotEquals(riders.tint("Alex"), riders.tint("Sam"));
    }

    @Test public void aNewBikeOfAnybodyBeginsWithNothing() {
        MemoryPrefs p = new MemoryPrefs();
        Household.initialize(p, HomeSeed.NONE);
        assertTrue(Household.profiles().all.isEmpty());
        assertFalse(Household.race().any());
        assertTrue(Household.own().isEmpty());
        assertEquals("[]", p.getString("rider-profiles-v1", null));
    }

    @Test public void aBikeOfItsOwnHomeKeepsEverything() throws Exception {
        MemoryPrefs p = new MemoryPrefs().with("rider-profiles-v1", ROSTER).with("rider-profiles-v1-backup", ROSTER).with("rider", "Sam").with("race-calories", BURNED)
                .with("prize-start", "2026-10").with("fund-name:Sam", "A Trip").with("fund-target:Sam", 1200L).with("weekly-goal:Alex", 120L).with("resistance-ceiling:Alex", 65)
                .with("health-max-heart:Alex", 186).with("max-heart:Sam", 190).with("history", "[]");
        Map<String, Object> before = new TreeMap<>(p.all);
        Household.initialize(p, example());
        assertEquals("starting writes nothing", before, p.all);
        assertEquals(ROSTER, Household.profiles().encode());
        assertEquals(Homes.RIDERS, Household.own());
        assertEquals("Sam", Household.current(p));
        assertEquals(Homes.RIDERS, Household.racers());
        assertEquals("the month its iPhones agreed on", YearMonth.of(2026, 10), Household.race().rules.get(0).from);
        Household h = new Household(p);
        assertEquals("A Trip", h.fundName("Sam"));
        assertEquals(1200, h.fundTarget("Sam"));
        assertEquals(120, h.goalMinutes("Alex"));
        assertEquals(65, h.resistanceCeiling("Alex"));
        assertEquals(186, h.zoneMaxHeart("Alex"));
        assertEquals("only Apple Health sets those", 0, h.zoneMaxHeart("Sam"));
        assertEquals(9925, h.calorieRace().total("Alex", Homes.DECEMBER).calories);
        assertEquals(BURNED, h.calorieRace().encode());
    }

    @Test public void aBikeFromBeforeItHadProfilesGetsItsHomesRiders() throws Exception {
        MemoryPrefs p = new MemoryPrefs().with("rider", "Sam").with("history", "[]").with("fund-name:Alex", "Already Chosen");
        Household.initialize(p, example());
        assertEquals(Homes.RIDERS, Household.riders());
        assertEquals("Already Chosen", p.getString("fund-name:Alex", ""));
        assertNotNull(p.getString("fund-name:Sam", null));
        assertEquals(Household.profiles().encode(), p.getString("rider-profiles-v1", ""));
        MemoryPrefs unused = new MemoryPrefs();
        Household.initialize(unused, example());
        assertTrue("a bike nobody has used yet asks who rides", Household.riders().isEmpty());
    }

    @Test public void aTypedMaxHeartOfTheFirstPublicAppIsKept() throws Exception {
        MemoryPrefs p = new MemoryPrefs().with("rider-profiles-v1", ROSTER).with("max-heart:Alex", 186).with("max-heart:p0123456789abcdef0123456789abcdef", 171);
        Household.initialize(p, HomeSeed.NONE);
        Household h = new Household(p);
        assertEquals(186, h.typedMaxHeart("Alex"));
        h.setTypedMaxHeart("Alex", 180);
        assertEquals(180, h.typedMaxHeart("Alex"));
        h.setTypedMaxHeart("Alex", 0);
        assertEquals("taken away for good", 0, h.typedMaxHeart("Alex"));
        Household.initialize(p, example());
        assertEquals("a build with a household of its own never used it, its guests neither", 0, h.typedMaxHeart("p0123456789abcdef0123456789abcdef"));
    }

    @Test public void theFirstPublicAppsPauseAndTimeZoneAreKept() {
        MemoryPrefs p = new MemoryPrefs().with("rider-profiles-v1", ROSTER).with("watch-delay:Alex", 10).with("gym-zone", "Asia/Tokyo");
        Household.initialize(p, HomeSeed.NONE);
        Household h = new Household(p);
        assertEquals(10, h.watchGrace("Alex"));
        assertEquals(5, h.watchGrace("Sam"));
        h.setWatch("Alex", 70, 0, 3);
        assertEquals(3, h.watchGrace("Alex"));
        assertEquals("Asia/Tokyo", HomeTime.zone().getId());
        assertFalse("its server says the same", h.setZone("Asia/Tokyo"));
        assertTrue(h.setZone("Europe/London"));
        Household.initialize(p, HomeSeed.NONE);
        assertEquals("Europe/London", HomeTime.zone().getId());
    }

    @Test public void theDeletionsItStillHadToSendAreTakenOverOnce() {
        MemoryPrefs p = new MemoryPrefs().with("rider-profiles-v1", ROSTER).with("gym-deleted:home", Set.of("p1:r1")).with("gym-deleted:other", Set.of("p1:r2"));
        Household h = new Household(p);
        assertEquals(Set.of("p1:r1"), h.owedDeletions("home"));
        assertTrue(h.tookDeletions("home", Set.of("r1")));
        assertTrue(h.owedDeletions("home").isEmpty());
        assertEquals("another home's stay", Set.of("p1:r2"), h.owedDeletions("other"));
    }

    @Test public void aBikeWithoutAServerKeepsTheRaceItsRidersChose() {
        MemoryPrefs p = new MemoryPrefs().with("rider-profiles-v1", RiderProfiles.decode(Homes.strangers(2).encode()).encode()).with("race-counts", "points").with("race-challenges", true);
        Household.initialize(p, HomeSeed.NONE);
        assertTrue(Household.race().same(Race.of("points", true)));
        assertEquals("for every month so far", Leaderboard.Metric.POINTS, Household.race().at(YearMonth.of(2020, 1)).counts);
        new Household(p).setRace(Household.race().choose(Leaderboard.Metric.TIME, false, YearMonth.now(HomeTime.zone())));
        Household.initialize(p, HomeSeed.NONE);
        assertEquals("the months before keep their rule", Leaderboard.Metric.POINTS, Household.race().at(YearMonth.of(2020, 1)).counts);
        assertEquals(Leaderboard.Metric.TIME, Household.rule().counts);
        assertEquals("an older version still reads this month's", "time", p.getString("race-counts", ""));
    }

    @Test public void aDamagedRosterComesBackFromItsCopy() throws Exception {
        MemoryPrefs p = new MemoryPrefs().with("rider-profiles-v1", "[{").with("rider-profiles-v1-backup", ROSTER);
        Household.initialize(p, example());
        assertEquals(4, Household.profiles().all.size());
        MemoryPrefs lost = new MemoryPrefs().with("rider-profiles-v1", "[{").with("rider", "Alex");
        Household.initialize(lost, example());
        assertEquals(Homes.RIDERS, Household.riders());
        assertEquals("left for somebody to look at", "[{", lost.getString("rider-profiles-v1", ""));
    }

    @Test public void whatTheServerHasIsRememberedAcrossTheUpdate() {
        Map<String, Object> r = new HashMap<>();
        r.put("id", "r1"); r.put("rider", "Alex"); r.put("title", "Free ride"); r.put("mode", "free"); r.put("duration_ms", 1_800_000L); r.put("completed_at_ms", NOW);
        r.put("measured_ms", 1_800_000.0); r.put("work_joules", 300_000.0); r.put("distance_m", 14_000.0); r.put("max_watts", 310.0); r.put("average_cadence", 84.0);
        r.put("average_heart", 141L); r.put("max_heart", 168L); r.put("zone_max_heart", 186L); r.put("zone_ms", Arrays.asList(60_000L, 600_000L, 700_000L, 400_000L, 40_000L)); r.put("heart_ms", 1_790_000L);
        Map<String, String> people = Map.of("Alex", "p11111111111111111111111111111111");
        List<Function<String, Object>> history = List.of(r::get);
        HomeOutbox box = HomeOutbox.decode(SENT, "58ec372d-bceb-4d67-9e8c-edb002632167");
        assertTrue("the same server isn't told again", box.due(people, history, Set.of(), Map.of("Alex", 90L), NOW).isEmpty());
        List<HomeOutbox.Change> modern = box.due(people, history, Set.of(), Map.of("Alex", 90L), Map.of(), true, NOW);
        assertEquals("one that keeps more of a ride is, once", 1, modern.size());
        assertEquals("items", modern.get(0).list);
        assertEquals("a deletion still goes", "deleted", box.due(people, List.of(), Set.of("r1"), Map.of("Alex", 90L), NOW).get(0).list);
    }
}
