package app.homegym.bike;

import org.junit.Test;
import java.util.*;
import java.util.function.Function;
import static org.junit.Assert.*;

/** Rides that come back from the home's server: another bike's, and one's own on a bike that lost them. */
public class HomeFeedTest {
    private static final String A = "p11111111111111111111111111111111", B = "p22222222222222222222222222222222";
    private static final Map<String, String> PEOPLE = Map.of(A, "Alex", B, "Sam");
    private static final long END = 1_800_000_000_000L;

    private static Map<String, Object> ride() {
        Map<String, Object> r = new HashMap<>();
        r.put("id", "r1"); r.put("rider", "Alex"); r.put("title", "Free ride"); r.put("mode", "free"); r.put("duration_ms", 1_800_000L); r.put("completed_at_ms", END);
        r.put("measured_ms", 1_790_000.0); r.put("work_joules", 300_000.0); r.put("distance_m", 14_000.0); r.put("max_watts", 310.0); r.put("average_cadence", 84.0);
        r.put("pedaling_ms", 1_700_000L); r.put("heart_ms", 1_780_000L); r.put("average_heart", 141L); r.put("max_heart", 168L); r.put("zone_max_heart", 186L);
        r.put("zone_ms", Arrays.asList(60_000L, 600_000L, 700_000L, 400_000L, 20_000L));
        return r;
    }
    private static Map<?, ?> sent(Map<String, Object> ride, String person, long revision, String... more) {
        Map<String, Object> row = new LinkedHashMap<>(HomeRide.session(ride::get, person, true));
        row.put("revision", revision);
        row.put("deleted", false);
        row.put("trace", false);
        for (int i = 0; i < more.length; i += 2) row.put(more[i], Json.parse(more[i + 1]));
        return (Map<?, ?>)Json.parse(Json.stringify(row));
    }
    private static HomeFeed.Change plan(Map<String, Map<String, Object>> here, Set<String> dead, Map<?, ?>... items) {
        return HomeFeed.plan(Arrays.asList(items), PEOPLE, id -> here.containsKey(id) ? here.get(id)::get : null, dead);
    }

    @Test public void aRideComesBackAsItWas() {
        Map<String, Object> mine = ride();
        Map<String, Object> back = HomeRide.saved(sent(mine, A, 5), "Alex");
        for (String field : new String[]{"id", "rider", "duration_ms", "completed_at_ms", "work_joules", "distance_m", "max_watts", "average_cadence", "pedaling_ms", "heart_ms", "average_heart", "max_heart", "zone_ms", "zone_max_heart"})
            assertEquals(field, mine.get(field), back.get(field));
        assertEquals(1_790_000L, back.get("measured_ms"));
        assertEquals(300_000.0 * 1000 / 1_790_000, (Double)back.get("average_watts"), 1e-9);
        assertEquals(true, back.get(HomeRide.FROM_HOME));
        assertNull(back.get(HomeRide.CHART));
        assertEquals("and would go out unchanged", Json.stringify(HomeRide.session(mine::get, A, true).get("metrics")), Json.stringify(HomeRide.session(back::get, A, true).get("metrics")));
    }

    @Test public void onlyWhatBelongsInARideGoesOut() {
        Map<String, Object> mine = ride();
        mine.put("resistance_diagnostics", "private");
        mine.put("trace_file", "private");
        mine.put("class_url", "https://private.example/?token=abc");
        assertFalse(Json.stringify(HomeRide.session(mine::get, A, true)).contains("private"));
        Object old = HomeRide.session(mine::get, A, false).get("metrics");
        assertFalse("an older server gets what it always got", Json.stringify(old).contains("heartMs") || Json.stringify(old).contains("pedalingMs"));
    }

    @Test public void whatCannotBeTrueIsLeftOut() {
        Map<?, ?> good = sent(ride(), A, 1);
        Map<String, Object> odd = HomeRide.saved((Map<?, ?>)Json.parse("{\"id\":\"x\",\"endedAtMs\":5000,\"durationMs\":60000,\"title\":7,\"metrics\":{\"measuredMs\":90000,\"workJoules\":1,\"distanceMeters\":99999999," +
                "\"averageHeart\":400,\"zoneMs\":[60000,60000,60000,0,0],\"zoneMax\":190,\"maxWatts\":-4}}"), "Alex");
        assertEquals("Free ride", odd.get("title"));
        assertEquals(0.0, odd.get("distance_m"));
        assertEquals(0.0, odd.get("work_joules"));
        for (String field : new String[]{"average_heart", "zone_ms", "max_watts"}) assertFalse(field, odd.containsKey(field));
        for (String bad : new String[]{"{}", "{\"id\":\"../x\",\"endedAtMs\":5,\"durationMs\":60000}", "{\"id\":\"x\",\"endedAtMs\":5,\"durationMs\":10}", "{\"id\":\"x\",\"endedAtMs\":\"5\",\"durationMs\":60000}"})
            assertNull(bad, HomeRide.saved((Map<?, ?>)Json.parse(bad), "Alex"));
        assertNotNull(HomeRide.saved(good, "Alex"));
    }

    @Test public void aNewBikeGetsEveryRideAndOneItRecordedItselfNeverChanges() {
        HomeFeed.Change all = plan(Map.of(), Set.of(), sent(ride(), A, 5), sent(ride(), "p99999999999999999999999999999999", 5, "id", "\"other\""));
        assertEquals("nobody this bike knows", Set.of("r1"), all.put.keySet());
        Map<String, Object> own = ride();
        own.put("title", "Renamed here");
        HomeFeed.Change known = plan(Map.of("r1", own), Set.of(), sent(ride(), A, 99, "trace", "true"));
        assertFalse(known.any());
        assertEquals("its chart needn't go again", Map.of("r1", true), known.own);
        assertTrue("it can be deleted by this bike itself", known.foreign.isEmpty());
    }

    @Test public void anotherBikesRideIsKeptUpToDate() {
        Map<String, Object> saved = HomeRide.saved(sent(ride(), A, 5), "Alex");
        assertFalse(plan(Map.of("r1", saved), Set.of(), sent(ride(), A, 5)).any());
        assertTrue("its chart arrived", plan(Map.of("r1", saved), Set.of(), sent(ride(), A, 5, "trace", "true")).any());
        HomeFeed.Change newer = plan(Map.of("r1", saved), Set.of(), sent(ride(), A, 6, "title", "\"A Class\""));
        assertEquals("A Class", newer.put.get("r1").get("title"));
        assertEquals(Map.of("r1", A), newer.foreign);
    }

    @Test public void aDeletionGoesBothWays() {
        Map<?, ?> gone = (Map<?, ?>)Json.parse("{\"id\":\"r1\",\"person\":\"" + A + "\",\"deleted\":true,\"revision\":7}");
        assertEquals("also a ride of this bike", Set.of("r1"), plan(Map.of("r1", ride()), Set.of(), gone).remove);
        assertFalse("not here at all", plan(Map.of(), Set.of(), gone).any());
        HomeFeed.Change deleted = plan(Map.of(), Set.of("r1"), sent(ride(), A, 5));
        assertFalse("deleted here, so it stays away", deleted.any());
        assertEquals("and the server is to hear of it", Map.of("r1", A), deleted.foreign);
        HomeFeed.Change both = plan(Map.of(), Set.of(), sent(ride(), A, 5), gone);
        assertFalse(both.any());
        assertEquals(Map.of("r1", A), both.gone);
        assertTrue("saved once more after it was deleted", plan(Map.of(), Set.of(), gone, sent(ride(), A, 8)).gone.isEmpty());
        Map<String, Object> handed = ride();
        handed.put("rider", "Sam");
        assertFalse("it's somebody else's here", plan(Map.of("r1", handed), Set.of(), gone).any());
    }

    @Test public void aPageSaysWhereTheNextOneBegins() {
        HomeFeed.Page page = new HomeFeed.Page((Map<?, ?>)Json.parse("{\"items\":[{},7],\"next\":40,\"more\":true}"), 12);
        assertEquals(1, page.items.size());
        assertEquals(40, page.next);
        assertTrue(page.more);
        assertFalse("no use asking the same again", new HomeFeed.Page((Map<?, ?>)Json.parse("{\"items\":[],\"next\":40,\"more\":true}"), 40).more);
        for (String odd : new String[]{"{}", "{\"items\":[]}", "{\"items\":[],\"next\":3}", "{\"items\":{},\"next\":40}"})
            assertThrows(odd, IllegalArgumentException.class, () -> new HomeFeed.Page((Map<?, ?>)Json.parse(odd), 12));
    }

    @Test public void ridesOfAnotherBikeNeverGoOutAndADeletionOfThemOnlyOnce() throws java.io.IOException {
        HomeOutbox box = new HomeOutbox("home");
        Map<String, Object> theirs = HomeRide.saved(sent(ride(), A, 5), "Alex");
        List<Function<String, Object>> history = List.of(theirs::get);
        assertTrue(box.due(Map.of("Alex", A), history, Set.of(), Map.of("Alex", 0L), Map.of(), true, END).stream().noneMatch(c -> c.list.equals("items")));
        box.foreign(A, "r1");
        assertFalse(box.has(A, "r1"));
        List<HomeOutbox.Change> due = box.due(Map.of("Alex", A), List.of(), Set.of("r1"), Map.of(), Map.of(), true, END);
        assertEquals("deleted", due.get(0).list);
        // The bike that recorded it is still in the gym: only that one may take it away.
        box.send(due, changes -> { if (changes.containsKey("deleted")) throw new HomeClient.Refused(409); }, () -> {}, () -> true, END);
        box.due(Map.of("Alex", A), List.of(), Set.of("r1"), Map.of(), Map.of(), true, END + 1);
        assertFalse("nothing waits on this bike", box.holds());
        box.again(END + 2);
        assertEquals("still another bike's", 1, box.due(Map.of("Alex", A), List.of(), Set.of("r1"), Map.of(), Map.of(), true, END + 2).stream().filter(c -> c.list.equals("deleted")).count());
    }

    @Test public void whatTheServerSaysIsDeletedIsNotToldBackToIt() throws java.io.IOException {
        HomeOutbox box = new HomeOutbox("home");
        Map<String, Object> mine = ride();
        mine.put("id", "r2");
        assertTrue(box.send(box.due(Map.of("Alex", A), List.of(mine::get), Set.of(), Map.of("Alex", 0L), Map.of(), true, END), changes -> {}, () -> {}, () -> true, END));
        box.foreign(A, "r1");
        assertEquals("deleted here", 2, box.due(Map.of("Alex", A), List.of(), Set.of("r1", "r2"), Map.of(), Map.of(), true, END).stream().filter(c -> c.list.equals("deleted")).count());
        box.gone(A, "r1");
        box.gone(A, "r2");
        box.gone(B, "r3");
        assertTrue("deleted elsewhere", box.due(Map.of("Alex", A), List.of(), Set.of("r1", "r2"), Map.of(), Map.of(), true, END).stream().noneMatch(c -> c.list.equals("deleted")));
        box.again(END + 1);
        assertEquals("a server put back from a copy may have this bike's ride again", List.of("r2"),
            box.due(Map.of("Alex", A), List.of(), Set.of("r1", "r2"), Map.of(), Map.of(), true, END + 1).stream().filter(c -> c.list.equals("deleted")).map(c -> c.id).toList());
    }

    @Test public void savingsAndGoalsTheServerHasLostGoThereAgain() throws java.io.IOException {
        HomeOutbox box = new HomeOutbox("home");
        Map<String, HomeOutbox.Fund> saving = Map.of("Alex", new HomeOutbox.Fund("New Shoes", 120));
        java.util.function.Supplier<List<HomeOutbox.Change>> due = () -> box.due(Map.of("Alex", A), List.of(), Set.of(), Map.of("Alex", 90L), saving, true, END);
        assertEquals(2, due.get().size());
        assertTrue(box.send(due.get(), changes -> {}, () -> {}, () -> true, END));
        assertTrue(due.get().isEmpty());
        box.lacks(A, false, true);
        assertEquals(List.of("funds"), due.get().stream().map(c -> c.list).toList());
        box.lacks(A, true, false);
        assertEquals(List.of("goals", "funds"), due.get().stream().map(c -> c.list).toList());
    }

    @Test public void savingsAndGoalsGoWhenTheyChangeAndTheServersOwnAreKnown() throws java.io.IOException {
        HomeOutbox box = new HomeOutbox("home");
        Map<String, HomeOutbox.Fund> saving = Map.of("Alex", new HomeOutbox.Fund("New Shoes", 120));
        List<Map<String, Object>> sent = new ArrayList<>();
        box.send(box.due(Map.of("Alex", A), List.of(), Set.of(), Map.of("Alex", 90L), saving, true, END), sent::add, () -> {}, () -> true, END);
        assertEquals("[{\"goals\":[{\"person\":\"" + A + "\",\"minutes\":90}],\"funds\":[{\"person\":\"" + A + "\",\"name\":\"New Shoes\",\"target\":120}]}]", Json.stringify(sent));
        HomeOutbox later = HomeOutbox.decode(box.encode(), "home");
        assertTrue(later.due(Map.of("Alex", A), List.of(), Set.of(), Map.of("Alex", 90L), saving, true, END).isEmpty());
        later.knows(A, 60L, HomeOutbox.Fund.NONE);
        assertTrue(later.due(Map.of("Alex", A), List.of(), Set.of(), Map.of("Alex", 60L), Map.of("Alex", HomeOutbox.Fund.NONE), true, END).isEmpty());
        assertEquals("back to what it was", 2, later.due(Map.of("Alex", A), List.of(), Set.of(), Map.of("Alex", 90L), saving, true, END).size());
        assertTrue(HomeOutbox.confirmed(sent.get(0), (Map<?, ?>)Json.parse("{\"accepted\":0,\"goals\":1,\"funds\":1}")));
        assertFalse("an older server knows no savings", HomeOutbox.confirmed(sent.get(0), (Map<?, ?>)Json.parse("{\"accepted\":0,\"goals\":1}")));
    }
}
