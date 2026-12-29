package app.homegym.bike;

import org.junit.Test;
import java.io.IOException;
import java.time.LocalDate;
import java.util.*;
import java.util.function.Function;
import static org.junit.Assert.*;

/** The rules of the bike's line to the home's own server, against answers shaped like the service's. All people are made up. */
public class HomeServerTest {
    static final String HOME = "58ec372d-bceb-4d67-9e8c-edb002632167";
    static final String FIRST = "p11111111111111111111111111111111", SECOND = "p22222222222222222222222222222222", THIRD = "p33333333333333333333333333333333";
    static final long NOW = 1_800_000_000_000L;

    // ---- Reading the answer

    private static String person(String key, String name, String color, String icloud, String photo) {
        return "{\"key\":\"" + key + "\",\"name\":\"" + name + "\",\"initials\":\"X\",\"color\":\"" + color + "\",\"photo\":" + photo +
                (icloud == null ? "" : ",\"icloud\":\"" + icloud + "\"") + "}";
    }

    private static String answer(String people) {
        return "{\"version\":1,\"home\":\"" + HOME + "\",\"machine\":{\"id\":\"m1\",\"kind\":\"peloton-bike\",\"name\":\"Peloton Bike+\"},\"people\":[" + people +
                "],\"palette\":[],\"kinds\":{},\"machines\":[{\"kind\":\"tonal\",\"name\":\"Tonal\",\"line\":\"Ready\"}],\"weeks\":{},\"somethingNew\":[1]}";
    }

    @Test public void peopleAreMatchedByTheIdOfTheHouseholdsICloudAndNeverByName() {
        HomeAnswer a = HomeAnswer.read(answer(person(FIRST, "Ana", "#DCFF31", "Alex", "null") + "," +
                person(SECOND, "Alex", "#38ef97", null, "null") + "," + person(THIRD, "Cleo", "#FFA416", "Somebody", "null")));
        Map<String, HomeAnswer.Person> here = HomeRiders.match(a, Homes.pair(), Homes.RIDERS);
        assertEquals(Collections.singleton("Alex"), here.keySet());
        assertEquals(FIRST, here.get("Alex").key);
        assertEquals(0xffdcff31, here.get("Alex").color);
        assertEquals("Tonal", a.machines.get(0).name);
        assertTrue("another household has nobody to match", HomeRiders.match(a, RiderProfiles.empty(), Collections.emptySet()).isEmpty());
    }

    @Test public void theServerSaysAsWhatItKnowsThisBike() {
        String one = answer(person(FIRST, "Ana", "#DCFF31", "Alex", "null"));
        assertEquals(HomeClient.KIND, HomeAnswer.read(one).kind);
        assertEquals("rower", HomeAnswer.read(one.replace("\"kind\":\"peloton-bike\"", "\"kind\":\"rower\"")).kind);
        for (String odd : new String[]{"\"machine\":null", "\"machine\":[]", "\"machine\":{\"kind\":7}"})
            assertEquals(odd, "", HomeAnswer.read(one.replace("\"machine\":{\"id\":\"m1\",\"kind\":\"peloton-bike\",\"name\":\"Peloton Bike+\"}", odd)).kind);
    }

    @Test public void aBikeThatStandsTwiceInTheGymIsSeen() {
        String one = answer(person(FIRST, "Ana", "#DCFF31", "Alex", "null")), bike = "{\"kind\":\"peloton-bike\",\"name\":\"Peloton Bike+\",\"line\":\"On now\"},";
        assertEquals("only the Tonal", 0, HomeAnswer.read(one).alike());
        assertEquals(1, HomeAnswer.read(one.replace("\"machines\":[", "\"machines\":[" + bike)).alike());
        assertEquals(2, HomeAnswer.read(one.replace("\"machines\":[", "\"machines\":[" + bike + bike)).alike());
    }

    @Test public void aPictureIsThereOrTakenAwayOrNeverWas() {
        List<HomeAnswer.Person> all = HomeAnswer.read(answer(person(FIRST, "Ana", "#DCFF31", null, "{\"etag\":\"abc\",\"bytes\":9,\"updatedAt\":5}") + "," +
                person(SECOND, "Ben", "#38EF97", null, "{\"etag\":null,\"updatedAt\":7}") + "," + person(THIRD, "Cleo", "#FFA416", null, "null"))).people;
        assertEquals(new PhotoRecords.Stored(PhotoRecords.HOME, "abc", 5, false), all.get(0).picture);
        assertEquals(new PhotoRecords.Stored(PhotoRecords.HOME, "", 7, true), all.get(1).picture);
        assertNull(all.get(2).picture);
    }

    @Test public void aMachineSaysInWordsHowItStands() {
        String one = answer(person(FIRST, "Ana", "#DCFF31", "Alex", "null"));
        Function<String, HomeAnswer.Machine> machine = line -> HomeAnswer.read(one.replace("\"line\":\"Ready\"", line)).machines.get(0);
        for (String line : new String[]{"Ready", "Ready · Ana lifted today", "On now · Ana rode today"})
            assertTrue(line, machine.apply("\"line\":\"" + line + "\"").ready() && !machine.apply("\"line\":\"" + line + "\"").gone());
        for (String line : new String[]{"Does not answer", "Last seen yesterday"})
            assertTrue(line, machine.apply("\"line\":\"" + line + "\"").gone() && !machine.apply("\"line\":\"" + line + "\"").ready());
        for (String line : new String[]{"\"line\":\"No workouts yet\"", "\"line\":\"Waiting for its code\"", "\"line\":\"\"", "\"line\":null", "\"room\":\"Garage\""})
            assertFalse(line, machine.apply(line).ready() || machine.apply(line).gone());
    }

    @Test public void anOddAnswerIsRefusedAsAWhole() {
        String good = person(FIRST, "Ana", "#DCFF31", "Alex", "{\"etag\":\"abc\",\"bytes\":9,\"updatedAt\":5}");
        HomeAnswer.read(answer(good));
        for (String bad : new String[]{"", "[]", "{", answer(""), answer(good).replace("\"version\":1", "\"version\":2"),
                answer(good + "," + person(FIRST, "Ben", "#38EF97", null, "null")), answer(good + "," + person(SECOND, "Ben", "#38EF97", "Alex", "null")),
                answer(person("x", "Ana", "#DCFF31", null, "null")), answer(person(FIRST, "", "#DCFF31", null, "null")),
                answer(person(FIRST, "Ana", "yellow", null, "null")), answer(person(FIRST, "Ana", "#DCFF31", null, "{\"etag\":\"abc\"}")),
                answer(good).replace("\"machines\":[", "\"machines\":[7,")})
            assertThrows(bad, IllegalArgumentException.class, () -> HomeAnswer.read(bad));
    }

    @Test public void namesAndExactColorsComeInAndNothingElseOfAProfileMoves() {
        RiderProfiles before = Homes.pair().with(new RiderProfiles.Profile(THIRD, "Guest", 2, -1, true));
        HomeAnswer answer = HomeAnswer.read(answer(person(FIRST, "Ana", "#4DA3FF", "Alex", "null") + "," +
                person(SECOND, "Sam", "#12AB34", "Sam", "null") + "," + person("p44444444444444444444444444444444", "Newcomer", "#12AB34", null, "null")));
        RiderProfiles after = HomeRiders.dress(before, answer, HomeRiders.match(answer, before, Collections.emptySet()));
        assertEquals("Ana", after.name("Alex"));
        assertEquals(0xff4da3ff, after.tint("Alex"));
        assertEquals(0xff12ab34, after.tint("Sam"));
        assertEquals(before.all.keySet(), after.all.keySet());
        assertEquals(before.active, after.active);
        assertEquals(0, after.slot("Alex"));
        assertEquals(1, after.slot("Sam"));
        assertEquals(before.tint(THIRD), after.tint(THIRD));
        assertTrue(after.gym.isEmpty());
        assertSame("nothing new changes nothing", after, HomeRiders.dress(after, answer, HomeRiders.match(answer, before, Collections.emptySet())));
        assertEquals(after.encode(), RiderProfiles.decode(after.encode()).encode());
    }

    @Test public void aNameThatDoesntFitThisBikeCostsNobodyTheirColor() {
        RiderProfiles before = Homes.pair().with(new RiderProfiles.Profile(THIRD, "Ana", 2, -1, false));
        RiderProfiles taken = dressed(before, answer(person(FIRST, "ana", "#FF4D49", "Alex", "null")));
        assertEquals("Alex", taken.name("Alex"));
        assertEquals(0xffff4d49, taken.tint("Alex"));
        RiderProfiles longer = dressed(before, answer(person(FIRST, "Alexandria Montgomery-Fitzgerald", "#FF4D49", "Alex", "null")));
        assertEquals("Alexandria Montgomery-Fi", longer.name("Alex"));
        RiderProfiles odd = dressed(before, answer(person(FIRST, "\\u202eAna", "#FF4D49", "Alex", "null")));
        assertEquals("Alex", odd.name("Alex"));
    }

    /** By a server that sends no settings: it only says how the riders look. */
    private static RiderProfiles dressed(RiderProfiles before, String answer) {
        HomeAnswer read = HomeAnswer.read(answer);
        return HomeRiders.dress(before, read, HomeRiders.match(read, before, Collections.emptySet()));
    }

    private static String names(RiderProfiles before, String first, String second) {
        RiderProfiles after = dressed(before, answer(person(FIRST, first, "#4DA3FF", "Alex", "null") + "," +
                person(SECOND, second, "#12AB34", "Sam", "null")));
        return after.name("Alex") + ", " + after.name("Sam");
    }

    @Test public void whoseNameIsTakenKeepsTheirOldOneAndNobodyElseDoes() {
        RiderProfiles before = Homes.pair().with(new RiderProfiles.Profile(THIRD, "Kai", 2, -1, false));
        assertEquals("Alexa, sam", names(before, "Alexa", "sam"));
        assertEquals("Alex, Mia", names(before, "Kai", "Mia"));
        assertEquals("the two may swap", "Sam, Alex", names(before, "Sam", "Alex"));
        assertEquals("one goes back to a name the other was to get", "Alex, Sam", names(before, "Sam", "Kai"));
        assertEquals("the same new name for both", "Alex, Sam", names(before, "Kim", "KIM"));
        assertEquals("another way to write the old one", "alex, Mia", names(before, "alex", "Mia"));
    }

    // ---- What a week looks like

    private static Object week(String days, String recent, String figure) {
        return Json.parse("{\"marks\":{\"tonal\":\"lift\",\"peloton-bike\":\"ride\",\"walking-pad\":\"walk\"},\"figures\":[{\"text\":\"" + figure +
                "\",\"kind\":\"tonal\"}],\"days\":[" + days + "],\"recent\":[" + recent + "]}");
    }
    private static String day(String date, String kinds) { return "{\"date\":\"" + date + "\",\"kinds\":[" + kinds + "],\"minutes\":40}"; }
    private static String workout(String kind, String at) { return "{\"kind\":\"" + kind + "\",\"id\":\"1\",\"title\":\"X\",\"at\":\"" + at + "\"}"; }
    private static String marks(boolean[] week) { StringBuilder b = new StringBuilder(); for (boolean on : week) b.append(on ? 'x' : '-'); return b.toString(); }

    @Test public void everyWorkoutElsewhereIsADotAndARideIsNot() {
        HomeLifts lifts = new HomeLifts();
        LocalDate monday = LocalDate.of(2026, 12, 28);
        assertTrue(lifts.learn("Alex", week(day("2026-12-28", "\"tonal\",\"peloton-bike\"") + "," + day("2026-12-29", "\"peloton-bike\"") + "," +
                day("2026-12-30", "\"walking-pad\"") + "," + day("2026-12-31", ""), workout("tonal", "2026-12-28T06:40:00-06:00") + "," +
                workout("peloton-bike", "2026-12-26T09:00:00-06:00") + "," + workout("tonal", "2026-12-24T23:30:00-06:00") + "," + workout("tonal", "2026-12-21"), "8.6K")));
        assertEquals("x-x----", marks(lifts.week("Alex", monday)));
        assertEquals("x--x---", marks(lifts.week("Alex", monday.minusWeeks(1))));
        assertEquals("-------", marks(lifts.week("Sam", monday)));
        assertEquals("x-x----", marks(HomeLifts.decode(lifts.encode()).week("Alex", monday)));
    }

    @Test public void thisWeekIsExactlyWhatTheServerSaysAndEarlierDaysStay() {
        HomeLifts lifts = new HomeLifts();
        LocalDate monday = LocalDate.of(2026, 12, 28);
        lifts.learn("Alex", week(day("2026-12-28", "\"tonal\"") + "," + day("2026-12-29", "\"tonal\""), "", "2"));
        assertFalse("a server that doesn't know the lifts takes none away", lifts.learn("Alex", week(day("2026-12-28", "") + "," + day("2026-12-29", ""), "", "—")));
        assertTrue(lifts.learn("Alex", week(day("2026-12-28", "\"tonal\"") + "," + day("2026-12-29", ""), "", "1")));
        assertEquals("x------", marks(lifts.week("Alex", monday)));
        assertFalse(lifts.learn("Alex", week(day("2027-01-04", ""), "", "0")));
        assertEquals("x------", marks(lifts.week("Alex", monday)));
        for (Object odd : new Object[]{null, "x", Json.parse("{}"), week("7," + day("soon", "\"tonal\""), workout("tonal", "x"), "1")}) assertFalse(lifts.learn("Alex", odd));
        assertEquals("-------", marks(HomeLifts.decode("nonsense").week("Alex", monday)));
    }

    // ---- What goes out

    private static Map<String, Object> ride(String id, String rider, long at) {
        Map<String, Object> r = new HashMap<>();
        r.put("id", id); r.put("rider", rider); r.put("title", "Free ride"); r.put("mode", "free"); r.put("duration_ms", 1_800_000L); r.put("completed_at_ms", at);
        r.put("measured_ms", 1_800_000.0); r.put("work_joules", 300_000.0); r.put("distance_m", 14_000.0); r.put("max_watts", 310.0); r.put("average_cadence", 84.0);
        r.put("average_heart", 141L); r.put("max_heart", 168L); r.put("zone_max_heart", 186L); r.put("zone_ms", Arrays.asList(60_000L, 600_000L, 700_000L, 400_000L, 40_000L));
        return r;
    }
    private static List<Function<String, Object>> rows(List<Map<String, Object>> rides) {
        List<Function<String, Object>> out = new ArrayList<>();
        for (Map<String, Object> r : rides) out.add(r::get);
        return out;
    }
    private static Map<String, String> people() {
        Map<String, String> out = new LinkedHashMap<>();
        out.put("Alex", FIRST); out.put("Sam", SECOND);
        return out;
    }
    /** A server that keeps what it's sent, as the service does, and may refuse. */
    private static final class Server implements HomeOutbox.Door {
        final Map<String, Map<?, ?>> rides = new TreeMap<>();
        final Map<Object, Object> goals = new HashMap<>();
        final Set<String> gone = new HashSet<>(), refuses = new HashSet<>();
        int requests, down, refusal = 400;
        @Override public void put(Map<String, Object> changes) throws IOException {
            requests++;
            int all = 0;
            for (Object list : changes.values()) all += ((List<?>)list).size();
            assertTrue(all > 0 && all <= HomeOutbox.BATCH);
            for (Object row : (List<?>)changes.getOrDefault("items", Collections.emptyList()))
                if (refuses.contains(((Map<?, ?>)row).get("id"))) throw new HomeClient.Refused(refusal);
            for (Object o : (List<?>)changes.getOrDefault("items", Collections.emptyList())) {
                Map<?, ?> row = (Map<?, ?>)o, old = rides.get(row.get("id"));
                if (gone.contains(row.get("id"))) continue;
                if (old == null || (Long)old.get("revision") < (Long)row.get("revision")) rides.put((String)row.get("id"), row);
            }
            for (Object row : (List<?>)changes.getOrDefault("deleted", Collections.emptyList())) { String id = (String)((Map<?, ?>)row).get("id"); rides.remove(id); gone.add(id); }
            for (Object row : (List<?>)changes.getOrDefault("goals", Collections.emptyList())) goals.put(((Map<?, ?>)row).get("person"), ((Map<?, ?>)row).get("minutes"));
            if (down-- > 0) throw new IOException("the answer got lost");
        }
    }
    private static void send(HomeOutbox box, Server server, List<Map<String, Object>> rides, Set<String> deleted, Map<String, Long> goals, long now) throws IOException {
        box.send(box.due(people(), rows(rides), deleted, goals, now), server, () -> {}, () -> true, now);
    }

    @Test public void aRideIsSentAsTheServerWantsIt() {
        Map<String, Object> row = HomeRide.session(ride("r1", "Alex", NOW)::get, FIRST, false);
        assertEquals("{\"id\":\"r1\",\"person\":\"" + FIRST + "\",\"endedAtMs\":" + NOW + ",\"durationMs\":1800000,\"title\":\"Free Ride\",\"mode\":\"free\"," + // the name a page shows
                "\"metrics\":{\"measuredMs\":1800000,\"workJoules\":300000.0,\"distanceMeters\":14000.0,\"maxWatts\":310.0,\"averageCadence\":84.0," +
                "\"averageHeart\":141,\"maxHeart\":168,\"zoneMax\":186,\"zoneMs\":[60000,600000,700000,400000,40000]}}", Json.stringify(row));
        Map<String, Object> made = ride("r2", "Alex", NOW);
        made.put("qa_simulated", true);
        assertNull(HomeRide.session(made::get, FIRST, true));
    }

    @Test public void theWholeHistoryGoesOnceNewestFirstInBatches() throws IOException {
        List<Map<String, Object>> rides = new ArrayList<>();
        for (int i = 0; i < 130; i++) rides.add(ride("r" + i, i % 3 == 0 ? "Sam" : "Alex", NOW - i * 3_600_000L));
        rides.add(ride("other", "p99999999999999999999999999999999", NOW)); // a guest of this bike
        rides.add(ride("r1", "Alex", NOW - 5));                              // the same ride twice in the history
        rides.add(ride("tomorrow", "Alex", NOW + 86_400_000L));
        HomeOutbox box = new HomeOutbox(HOME);
        List<HomeOutbox.Change> due = box.due(people(), rows(rides), Collections.emptySet(), Collections.singletonMap("Alex", 120L), NOW);
        assertEquals("r0", due.get(0).id);
        assertEquals(132, due.size());
        Server server = new Server();
        send(box, server, rides, Collections.emptySet(), Collections.singletonMap("Alex", 120L), NOW);
        assertEquals(3, server.requests);
        assertEquals(130, server.rides.size());
        assertEquals(SECOND, server.rides.get("r0").get("person"));
        assertEquals(120L, server.goals.get(FIRST));
        assertEquals("no goal is told too", 0L, server.goals.get(SECOND));
        HomeOutbox later = HomeOutbox.decode(box.encode(), HOME);
        assertTrue("nothing goes twice", later.due(people(), rows(rides), Collections.emptySet(), Collections.singletonMap("Alex", 120L), NOW + 9).isEmpty());
        assertEquals("another home starts from nothing", 133, HomeOutbox.decode(box.encode(), "another").due(people(), rows(rides), Collections.emptySet(), Collections.emptyMap(), NOW + 86_400_000L).size());
    }

    @Test public void aChangedRideGoesAgainWithALaterRevisionEvenWhenTheClockWentBack() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        Map<String, Object> r = ride("r1", "Alex", NOW - 1000);
        send(box, server, List.of(r), Collections.emptySet(), Collections.emptyMap(), NOW);
        r.put("title", "A Class");
        box = HomeOutbox.decode(box.encode(), HOME);
        send(box, server, List.of(r), Collections.emptySet(), Collections.emptyMap(), NOW - 900);
        assertEquals("A Class", server.rides.get("r1").get("title"));
        r.put("revision", 7L); // iCloud's own counter says nothing about what's in the ride
        assertTrue(box.due(people(), rows(List.of(r)), Collections.emptySet(), Collections.emptyMap(), NOW).isEmpty());
    }

    @Test public void onlyADeletionThatWasWrittenDownDeletes() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        List<Map<String, Object>> rides = new ArrayList<>(List.of(ride("r1", "Alex", NOW), ride("r2", "Sam", NOW), ride("r3", "Alex", NOW)));
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW);
        send(box, server, Collections.emptyList(), Collections.emptySet(), Collections.emptyMap(), NOW); // the bike's storage was lost
        assertEquals(3, server.rides.size());
        send(box, server, rides, Set.of("r2", "never sent"), Collections.emptyMap(), NOW);              // still in the list, but deleted on a phone
        assertEquals(Set.of("r1", "r3"), server.rides.keySet());
        assertEquals(Set.of("r2"), server.gone);
        assertTrue(box.due(people(), rows(rides), Set.of("r2", "never sent"), Collections.emptyMap(), NOW).isEmpty());
    }

    @Test public void whatTheFirstPublicAppDeletedAndCouldntSayAnyMoreIsDeletedThereToo() throws IOException {
        Server server = new Server();
        send(new HomeOutbox(HOME), server, List.of(ride("r1", "Alex", NOW), ride("r2", "Sam", NOW)), Collections.emptySet(), Collections.emptyMap(), NOW);
        HomeOutbox box = new HomeOutbox(HOME); // the update knows nothing of what went before it
        Set<String> gone = box.owes(Set.of(FIRST + ":r1", "odd", ":r2", FIRST + ":"));
        assertEquals(Set.of("r1"), gone);
        send(HomeOutbox.decode(box.encode(), HOME), server, List.of(ride("r2", "Sam", NOW)), gone, Collections.emptyMap(), NOW);
        assertEquals(Set.of("r2"), server.rides.keySet());
        assertEquals(Set.of("r1"), server.gone);
    }

    @Test public void aRideWhoseAnswerGotLostCanStillBeDeleted() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        String[] saved = {""};
        server.down = 1;
        assertThrows(IOException.class, () -> box.send(box.due(people(), rows(List.of(ride("r1", "Alex", NOW))), Collections.emptySet(), Collections.emptyMap(), NOW),
                server, () -> saved[0] = box.encode(), () -> true, NOW));
        HomeOutbox after = HomeOutbox.decode(saved[0], HOME);
        assertEquals("sent again", 1, after.due(people(), rows(List.of(ride("r1", "Alex", NOW))), Collections.emptySet(), Collections.emptyMap(), NOW).stream().filter(c -> c.id.equals("r1")).count());
        send(after, server, Collections.emptyList(), Set.of("r1"), Collections.emptyMap(), NOW);
        assertTrue(server.rides.isEmpty());
    }

    @Test public void whatIsSetBackAfterALostAnswerGoesOnceMore() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        Map<String, Object> r = ride("r1", "Alex", NOW - 9000);
        send(box, server, List.of(r), Collections.emptySet(), Map.of("Alex", 90L), NOW);
        r.put("title", "A Class");
        String[] saved = {""};
        server.down = 1;
        assertThrows(IOException.class, () -> box.send(box.due(people(), rows(List.of(r)), Collections.emptySet(), Map.of("Alex", 120L), NOW + 1),
                server, () -> saved[0] = box.encode(), () -> true, NOW + 1));
        assertEquals("it did arrive", 120L, server.goals.get(FIRST));
        r.put("title", "Free ride");
        HomeOutbox after = HomeOutbox.decode(saved[0], HOME); // the app was closed in between
        send(after, server, List.of(r), Collections.emptySet(), Map.of("Alex", 90L), NOW + 2);
        assertEquals(90L, server.goals.get(FIRST));
        assertEquals("Free Ride", server.rides.get("r1").get("title"));
        assertTrue(after.due(people(), rows(List.of(r)), Collections.emptySet(), Map.of("Alex", 90L), NOW + 3).isEmpty());
    }

    @Test public void aRefusedBatchIsNotTakenApartWhileSomebodyRides() throws IOException {
        List<Map<String, Object>> rides = new ArrayList<>();
        for (int i = 0; i < 8; i++) rides.add(ride("r" + i, "Alex", NOW - i));
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        server.refuses.add("r5");
        assertFalse(box.send(box.due(people(), rows(rides), Collections.emptySet(), Collections.emptyMap(), NOW), server, () -> {}, () -> server.requests < 2, NOW));
        assertEquals("all of them, then the first half", 2, server.requests);
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW);
        assertEquals("the rest after the ride", 7, server.rides.size());
        assertEquals(0L, server.goals.get(SECOND));
    }

    @Test public void oneBadRideHoldsUpNothing() throws IOException {
        List<Map<String, Object>> rides = new ArrayList<>();
        for (int i = 0; i < 60; i++) rides.add(ride("r" + i, "Alex", NOW - i));
        for (int refusal : new int[]{400, 409, 413}) {
            HomeOutbox box = new HomeOutbox(HOME);
            Server server = new Server();
            server.refuses.add("r41");
            server.refusal = refusal;
            send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW);
            assertEquals(59, server.rides.size());
            assertEquals(0L, server.goals.get(FIRST));
            assertTrue(box.due(people(), rows(rides), Collections.emptySet(), Collections.emptyMap(), NOW + 1).isEmpty());
            assertEquals("tried again later", 1, box.due(people(), rows(rides), Collections.emptySet(), Collections.emptyMap(), NOW + HomeOutbox.LATER + 1).size());
        }
        // A server that refuses everything isn't asked about every single ride.
        HomeOutbox other = new HomeOutbox(HOME);
        Server never = new Server();
        for (Map<String, Object> r : rides) never.refuses.add((String)r.get("id"));
        assertThrows(HomeClient.Refused.class, () -> send(other, never, rides, Collections.emptySet(), Collections.emptyMap(), NOW));
        assertTrue(never.requests < 40);
    }

    @Test public void aRefusalOfTheBikeItselfStopsAtOnceAndARideStopsBetweenBatches() throws IOException {
        List<Map<String, Object>> rides = new ArrayList<>();
        for (int i = 0; i < 130; i++) rides.add(ride("r" + i, "Alex", NOW - i));
        HomeOutbox box = new HomeOutbox(HOME);
        int[] asked = {0};
        HomeClient.Refused ended = assertThrows(HomeClient.Refused.class, () -> box.send(box.due(people(), rows(rides), Collections.emptySet(), Collections.emptyMap(), NOW),
                changes -> { asked[0]++; throw new HomeClient.Refused(401); }, () -> {}, () -> true, NOW));
        assertEquals(401, ended.status);
        assertEquals(1, asked[0]);
        Server server = new Server();
        assertFalse(box.send(box.due(people(), rows(rides), Collections.emptySet(), Collections.emptyMap(), NOW), server, () -> {}, () -> server.requests < 1, NOW));
        assertEquals(60, server.rides.size());
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW);
        assertEquals(130, server.rides.size());
    }

    @Test public void connectingAnewSendsEverythingAgainAndAGoalOnlyWhenItChanged() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        send(box, server, List.of(ride("r1", "Alex", NOW)), Collections.emptySet(), Collections.singletonMap("Alex", 150L), NOW);
        assertTrue(box.due(people(), rows(List.of(ride("r1", "Alex", NOW))), Collections.emptySet(), Collections.singletonMap("Alex", 150L), NOW).isEmpty());
        send(box, server, List.of(ride("r1", "Alex", NOW)), Collections.emptySet(), Collections.singletonMap("Alex", 10_081L), NOW); // more than a week has
        assertEquals(150L, server.goals.get(FIRST));
        send(box, server, List.of(ride("r1", "Alex", NOW)), Collections.emptySet(), Collections.emptyMap(), NOW);
        assertEquals(0L, server.goals.get(FIRST));
        box.again(NOW);
        assertEquals(3, box.due(people(), rows(List.of(ride("r1", "Alex", NOW))), Collections.emptySet(), Collections.emptyMap(), NOW).size());
        send(box, server, Collections.emptyList(), Set.of("r1"), Collections.emptyMap(), NOW);
        assertEquals("what was sent before the new code can still be deleted", Set.of("r1"), server.gone);
    }

    @Test public void aServerPutBackFromLastNightsCopyGetsWhatItLacksWithinADay() throws IOException {
        long day = 86_400_000L;
        List<Map<String, Object>> rides = List.of(ride("r1", "Alex", NOW), ride("r2", "Sam", NOW));
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        box.again(NOW);
        send(box, server, rides, Collections.emptySet(), Map.of("Alex", 150L), NOW);
        server.rides.remove("r2");
        server.goals.clear();
        box = HomeOutbox.decode(box.encode(), HOME);
        box.daily(NOW + day);
        assertTrue("not yet", box.due(people(), rows(rides), Collections.emptySet(), Map.of("Alex", 150L), NOW + day).isEmpty());
        box.daily(NOW + day + 1);
        send(box, server, rides, Collections.emptySet(), Map.of("Alex", 150L), NOW + day + 1);
        assertEquals(Set.of("r1", "r2"), server.rides.keySet());
        assertEquals(150L, server.goals.get(FIRST));
        box.daily(NOW + day + 2);
        assertTrue("once a day", box.due(people(), rows(rides), Collections.emptySet(), Map.of("Alex", 150L), NOW + day + 2).isEmpty());
        box.daily(NOW); // the clock was ahead
        assertEquals(4, box.due(people(), rows(rides), Collections.emptySet(), Map.of("Alex", 150L), NOW).size());
    }

    @Test public void aRestoredServerAlsoGetsTheDeletionsItHadAlreadyConfirmed() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        box.again(NOW);
        send(box, server, List.of(ride("r1", "Sam", NOW)), Set.of(), Map.of(), NOW);
        Map<String, Map<?, ?>> backup = new TreeMap<>(server.rides);
        Set<String> removed = Set.of("r1", "never on this bike");
        send(box, server, List.of(), removed, Map.of(), NOW);
        assertEquals(Set.of("r1"), server.gone);
        box = HomeOutbox.decode(box.encode(), HOME);
        assertTrue(box.due(people(), List.of(), removed, Map.of(), NOW).isEmpty());

        server.gone.clear();
        server.rides.putAll(backup);
        long tomorrow = NOW + 86_400_001L;
        box.daily(tomorrow);
        List<HomeOutbox.Change> due = box.due(people(), List.of(), removed, Map.of(), tomorrow);
        assertEquals("deleted", due.get(0).list);
        assertEquals(SECOND, due.get(0).person);
        box.send(due, server, () -> {}, () -> true, tomorrow);
        assertTrue(server.rides.isEmpty());
        assertEquals(Set.of("r1"), server.gone);
        assertTrue(box.due(people(), List.of(), removed, Map.of(), tomorrow).isEmpty());
        HomeOutbox other = HomeOutbox.decode(box.encode(), "another home");
        assertTrue(other.due(people(), List.of(), removed, Map.of(), tomorrow).stream().noneMatch(c -> c.list.equals("deleted")));
    }

    @Test public void whatTheServerRefusedIsHeldUntilItTakesItOrItIsGone() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        server.refuses.add("r2");
        List<Map<String, Object>> rides = List.of(ride("r1", "Alex", NOW), ride("r2", "Alex", NOW - 1));
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW);
        assertTrue("just now", box.holds());
        assertEquals("one ride", 1, box.lone());
        assertTrue(box.due(people(), rows(rides), Collections.emptySet(), Collections.emptyMap(), NOW + 1).isEmpty());
        assertTrue("before", box.holds());
        assertEquals("still that one", 1, box.lone());
        send(box, server, rides, Set.of("r2"), Collections.emptyMap(), NOW + 2);
        assertFalse("the rider deleted it", box.holds());
        assertEquals(0, box.lone());
        server.refuses.clear();
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW + HomeOutbox.LATER + 1);
        assertFalse(box.holds());
        assertEquals(Set.of("r1"), server.rides.keySet());
    }

    /** The same bike added a second time: its older entry has the rides until somebody removes it. */
    @Test public void whatTheOlderEntryOfThisBikeHadGoesAsSoonAsItIsRemoved() throws IOException {
        HomeOutbox box = new HomeOutbox(HOME);
        Server server = new Server();
        server.refusal = 409;
        List<Map<String, Object>> rides = new ArrayList<>();
        for (int i = 0; i < 4; i++) { rides.add(ride("r" + i, "Alex", NOW - i)); server.refuses.add("r" + i); }
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW);
        rides.add(0, ride("new", "Alex", NOW + 1));
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW + 1);
        assertEquals("a new one is its own", Set.of("new"), server.rides.keySet());
        assertEquals(4, box.lone());
        server.refuses.clear();
        server.requests = 0;
        box.retry();
        send(box, server, rides, Collections.emptySet(), Collections.emptyMap(), NOW + 2);
        assertEquals("all at once", 1, server.requests);
        assertEquals(5, server.rides.size());
        assertFalse(box.holds());
    }

    // ---- Which picture is newer

    private static PhotoRecords.Stored picture(String from, String tag, long at) { return new PhotoRecords.Stored(from, tag, at, false); }
    private static PhotoRecords.Stored gone(String from, long at) { return new PhotoRecords.Stored(from, "", at, true); }
    private static PhotoRecords.Photo cloud(String record, String tag, long at, boolean removed) { return new PhotoRecords.Photo("Alex", record, tag, "https://x", at, removed); }

    @Test public void theLaterPictureWinsBetweenTheBikeAndTheServer() {
        PhotoRecords.Stored there = picture(PhotoRecords.HOME, "abc", 200);
        assertEquals(PhotoRecords.Exchange.NONE, PhotoRecords.exchange(null, null));
        assertEquals(PhotoRecords.Exchange.TAKE, PhotoRecords.exchange(there, null));
        assertEquals(PhotoRecords.Exchange.TAKE, PhotoRecords.exchange(there, picture("record", "t", 100)));
        assertEquals(PhotoRecords.Exchange.NONE, PhotoRecords.exchange(there, picture("record", "t", 200)));
        assertEquals(PhotoRecords.Exchange.GIVE, PhotoRecords.exchange(there, picture("record", "t", 300)));
        assertEquals(PhotoRecords.Exchange.GIVE, PhotoRecords.exchange(null, picture("record", "t", 300)));
        assertEquals("nobody knows when it was chosen", PhotoRecords.Exchange.NONE, PhotoRecords.exchange(null, picture("record", "t", 0)));
        assertEquals(PhotoRecords.Exchange.REMOVE, PhotoRecords.exchange(gone(PhotoRecords.HOME, 300), picture("record", "t", 200)));
        assertEquals(PhotoRecords.Exchange.GIVE, PhotoRecords.exchange(there, gone("record", 300)));
        // Taken away counts as well where there's no picture, or an older one from iCloud would come back until the next visit.
        assertEquals(PhotoRecords.Exchange.REMOVE, PhotoRecords.exchange(gone(PhotoRecords.HOME, 300), gone("record", 200)));
        assertEquals(PhotoRecords.Exchange.REMOVE, PhotoRecords.exchange(gone(PhotoRecords.HOME, 100), null));
        assertEquals(PhotoRecords.Exchange.GIVE, PhotoRecords.exchange(gone(PhotoRecords.HOME, 100), gone("record", 200)));
        assertEquals(PhotoRecords.Exchange.GIVE, PhotoRecords.exchange(null, gone("record", 200)));
        assertEquals(PhotoRecords.Exchange.NONE, PhotoRecords.exchange(gone(PhotoRecords.HOME, 200), gone("record", 200)));
        assertEquals(PhotoRecords.Action.NONE, PhotoRecords.plan(cloud("record", "t", 100, false), gone(PhotoRecords.HOME, 100)));
    }

    @Test public void aPictureOfThisBikeGoesOnceAndAgainToAServerThatLostIt() {
        PhotoRecords.Stored ours = picture("record", "t", 300), before = picture(PhotoRecords.HOME, "abc", 100);
        assertFalse("never yet", PhotoRecords.gave(0, 0, before, ours));
        assertTrue("it has it", PhotoRecords.gave(300, 300, picture(PhotoRecords.HOME, "ours", 300), ours));
        assertTrue("its clock is behind the bike's", PhotoRecords.gave(300, 250, picture(PhotoRecords.HOME, "ours", 250), ours));
        assertTrue("it didn't want it and still has the old one", PhotoRecords.gave(300, 100, before, ours));
        assertTrue("it didn't want it and never had one", PhotoRecords.gave(300, 0, null, ours));
        assertFalse("another one was chosen", PhotoRecords.gave(200, 200, before, ours));
        assertFalse("put back from yesterday's copy", PhotoRecords.gave(300, 300, before, ours));
        assertFalse("from one of before there was any", PhotoRecords.gave(300, 250, null, ours));
        assertFalse("so does a picture that was taken away", PhotoRecords.gave(300, 300, before, gone("record", 300)));
        assertTrue("as it was before this was written down", PhotoRecords.gave(300, 0, before, ours));
    }

    @Test public void aDamagedPictureIsSeen() throws Exception {
        byte[] jpeg = {(byte)0xff, (byte)0xd8, (byte)0xff, 7, 8, 9, (byte)0xff, (byte)0xd9};
        String tag = RideHex.prefix(java.security.MessageDigest.getInstance("SHA-256").digest(jpeg), 32);
        assertTrue(PhotoRecords.sound(jpeg, tag));
        byte[] other = jpeg.clone();
        other[4] ^= 1;
        assertFalse("not the one it's named after", PhotoRecords.sound(other, tag));
        for (int n = 0; n < jpeg.length; n++) {
            byte[] part = Arrays.copyOf(jpeg, n);
            assertFalse("only " + n + " bytes of it", PhotoRecords.sound(part, RideHex.prefix(java.security.MessageDigest.getInstance("SHA-256").digest(part), 32)));
        }
    }

    @Test public void iCloudReplacesAPictureOfTheServerOnlyWithALaterOne() {
        PhotoRecords.Stored here = picture(PhotoRecords.HOME, "abc", 200);
        assertEquals(PhotoRecords.Action.NONE, PhotoRecords.plan(cloud("record", "t", 100, false), here));
        assertEquals(PhotoRecords.Action.NONE, PhotoRecords.plan(cloud("record", "t", 200, false), here));
        assertEquals(PhotoRecords.Action.NONE, PhotoRecords.plan(cloud("record", "t", 200, true), here));
        assertEquals(PhotoRecords.Action.DOWNLOAD, PhotoRecords.plan(cloud("record", "t", 201, false), here));
        assertEquals(PhotoRecords.Action.REMOVE, PhotoRecords.plan(cloud("record", "t", 201, true), here));
        assertEquals(PhotoRecords.Action.NONE, PhotoRecords.plan(cloud("record", "t", 100, false), gone(PhotoRecords.HOME, 200)));
        // Without the home's server everything is as it was: the record and its tag decide.
        assertEquals(PhotoRecords.Action.NONE, PhotoRecords.plan(cloud("record", "t", 300, false), picture("record", "t", 200)));
        assertEquals(PhotoRecords.Action.DOWNLOAD, PhotoRecords.plan(cloud("record", "u", 200, false), picture("record", "t", 200)));
        assertEquals(PhotoRecords.Action.DOWNLOAD, PhotoRecords.plan(cloud("another", "t", 100, false), picture("record", "t", 200)));
        assertEquals(PhotoRecords.Action.DOWNLOAD, PhotoRecords.plan(cloud("record", "t", 100, false), null));
        assertEquals(PhotoRecords.Action.REMOVE, PhotoRecords.plan(cloud("record", "u", 100, true), picture("record", "t", 200)));
        assertEquals(PhotoRecords.Action.NONE, PhotoRecords.plan(null, here));
    }

    // ---- How the line stands

    @Test public void theStateIsSaidInPlainWords() {
        assertEquals("Not connected", HomeLink.words(HomeLink.state(false, false, false, true, false), null));
        assertEquals("Connect again", HomeLink.words(HomeLink.state(false, true, false, false, true), "2 h ago"));
        assertEquals("Connected", HomeLink.words(HomeLink.state(true, false, false, false, true), "just now"));
        assertEquals("Last seen 2 h ago", HomeLink.words(HomeLink.state(true, false, false, true, true), "2 h ago"));
        assertEquals("Doesn’t answer", HomeLink.words(HomeLink.state(true, false, false, true, true), null));
        assertEquals("Certificate not trusted", HomeLink.words(HomeLink.state(true, false, true, true, true), "2 h ago"));
        assertEquals("Certificate not trusted", HomeLink.words(HomeLink.state(false, false, true, true, false), null));
        assertEquals(HomeLink.State.UNMATCHED, HomeLink.state(true, false, false, false, false));
        assertEquals("", HomeLink.more(HomeLink.State.HERE, false, 0, false));
        assertEquals("Your rides wait on this bike", HomeLink.more(HomeLink.State.HERE, true, 0, false));
        assertEquals("Your rides wait on this bike", HomeLink.more(HomeLink.State.AWAY, false, 0, false));
        assertEquals("My Gym doesn’t say who rides here", HomeLink.more(HomeLink.State.UNMATCHED, true, 0, false));
        assertEquals("one it doesn't take", "1 ride is only on this bike", HomeLink.more(HomeLink.State.HERE, false, 1, false));
        assertEquals("3 rides are only on this bike", HomeLink.more(HomeLink.State.HERE, false, 3, false));
        assertEquals("others are still to come", "Your rides wait on this bike", HomeLink.more(HomeLink.State.HERE, true, 1, false));
        assertEquals("Your rides wait on this bike", HomeLink.more(HomeLink.State.AWAY, false, 1, false));
        assertEquals("Is this bike here twice? Remove the older one in My Gym.", HomeLink.more(HomeLink.State.HERE, true, 10, true));
        assertEquals("Your rides wait on this bike", HomeLink.more(HomeLink.State.AWAY, true, 10, true));
        assertEquals("Needs an update", HomeLink.words(HomeLink.State.OLDER, null));
        assertEquals("Your rides wait on this bike", HomeLink.more(HomeLink.State.OLDER, false, 0, false));
        assertFalse(HomeLink.State.HERE.trouble() || HomeLink.State.NONE.trouble());
        assertTrue(HomeLink.State.AWAY.trouble() && HomeLink.State.ENDED.trouble());
    }

    @Test public void aServerFromBeforeMyGymIsToldFromOneThatRefusesTheBike() {
        assertTrue(HomeLink.older(new HomeClient.Refused(403), false));
        assertFalse("it was a newer one before", HomeLink.older(new HomeClient.Refused(403), true));
        assertFalse(HomeLink.older(new HomeClient.Refused(502), false));
        assertFalse(HomeLink.older(new IOException(), false));
    }

    @Test public void aBikeThatWasConnectedOnceGetsANewCodeAndNoSecondEntry() {
        assertEquals("Open My Gym on your phone, add this bike and type its code here.", HomeLink.ask(HomeLink.State.NONE, false));
        assertEquals("Open this bike in My Gym on your phone, tap New Code and type it here.", HomeLink.ask(HomeLink.State.NONE, true));
        assertEquals("This bike isn’t in My Gym any more. Get a new code there.", HomeLink.ask(HomeLink.State.ENDED, true));
    }

    @Test public void itAsksEveryFiveMinutesAndSoonAfterAFailure() {
        assertEquals(300_000, HomeLink.rest(0));
        assertEquals(15_000, HomeLink.rest(1));
        assertEquals(60_000, HomeLink.rest(3));
        assertEquals(300_000, HomeLink.rest(6));
        assertEquals(300_000, HomeLink.rest(65));
    }

    @Test public void aCertificateIsTheReasonOnlyWhenItIs() {
        Exception chain = new java.security.cert.CertificateException("Trust anchor for certification path not found.");
        assertTrue(HomeLink.untrusted(new javax.net.ssl.SSLHandshakeException("x").initCause(chain)));
        assertTrue(HomeLink.untrusted(new javax.net.ssl.SSLPeerUnverifiedException("Hostname not verified")));
        assertFalse(HomeLink.untrusted(new java.net.ConnectException("refused")));
        assertFalse(HomeLink.untrusted(new javax.net.ssl.SSLHandshakeException("connection closed")));
        assertFalse(HomeLink.untrusted(new HomeClient.Refused(401)));
    }

    @Test public void whyACodeDidntConnectIsSaidAsItIs() {
        assertEquals("That code is wrong or has expired", HomeLink.why(new HomeClient.Refused(401)));
        assertEquals("That code is for another machine", HomeLink.why(new HomeClient.Refused(409)));
        assertEquals("My Gym isn’t ready yet. Try again in a minute.", HomeLink.why(new HomeClient.Refused(503)));
        assertEquals("My Gym refused this bike (403)", HomeLink.why(new HomeClient.Refused(403)));
        assertEquals("My Gym doesn’t answer", HomeLink.why(new java.net.SocketTimeoutException("timeout")));
        assertEquals("Certificate not trusted", HomeLink.why(new javax.net.ssl.SSLPeerUnverifiedException("Hostname not verified")));
        assertEquals("This version of Pelotonal doesn’t understand My Gym", HomeLink.why(assertThrows(IllegalArgumentException.class, () -> HomeAnswer.read("{}"))));
        assertEquals("This bike couldn’t save the connection. Try again.", HomeLink.why(new java.security.GeneralSecurityException("keystore")));
    }
}
