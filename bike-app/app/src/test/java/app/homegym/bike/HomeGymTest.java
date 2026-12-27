package app.homegym.bike;

import org.junit.Test;
import java.util.*;
import static org.junit.Assert.*;

public class HomeGymTest {
    static final String A = "p11111111111111111111111111111111";
    static final String B = "p22222222222222222222222222222222";
    static final String HOME = "11111111-2222-4333-8444-555555555555";

    private GymDirectory directory(String rows) {
        return new GymDirectory((Map<?, ?>)Json.parse("{\"version\":1,\"householdId\":\""+HOME+
                "\",\"timeZone\":\"Europe/London\",\"settings\":{\"monthlyDollars\":75,\"prizeStartMonth\":\"2026-12\"},\"profiles\":["+rows+"]}"));
    }

    private String profile(String key, String name, int slot) {
        return "{\"key\":\""+key+"\",\"name\":\""+name+"\",\"color\":\"#47c9b2\",\"bikeSlot\":"+slot+"}";
    }

    @Test public void pairingNeverClaimsHistoryByNamePositionOrAnIdSuppliedByTheServer() {
        RiderProfiles local = RiderProfiles.empty().with(new RiderProfiles.Profile(A,"Alex",1,1,false));
        GymDirectory directory = directory(profile(A,"Alex",1)+","+profile(B,"Lane",0));
        RiderProfiles joined = directory.merge(local, Collections.emptyMap());
        assertEquals(3, joined.active.size());
        assertNotEquals(A, joined.gym.get(A));
        assertEquals(A, joined.current(A));
        assertEquals(-1, joined.slot(A));
        assertEquals("Alex (2)", joined.name(joined.wearer(1)));
        assertEquals("Lane", joined.name(joined.wearer(0)));
        assertEquals(2, joined.color(joined.wearer(0)));
        assertEquals(Arrays.asList(joined.wearer(1), joined.wearer(0)), joined.pair());
        assertEquals(Leaderboard.Metric.POINTS, joined.raceMetric(joined.wearer(1)));
        assertThrows(IllegalArgumentException.class, () -> directory.merge(local, Map.of(A,A,B,A)));
    }

    @Test public void matchingIsExplicitAndStableThroughRenamesSlotSwapAndDisconnect() {
        RiderProfiles local = RiderProfiles.empty().with(new RiderProfiles.Profile(B,"First",0,-1,false));
        GymDirectory d = directory(profile(A,"Alex",1)+","+profile(B,"Lane",0));
        RiderProfiles paired = RiderProfiles.decode(d.merge(local, Map.of(A,B)).encode());
        assertEquals(B, paired.wearer(1));
        String second = paired.wearer(0);
        assertNotEquals(B, second);
        GymDirectory updated = directory(profile(B,"River",1)+","+profile(A,"Renamed",0));
        RiderProfiles refresh = updated.merge(paired, paired.gym);
        assertEquals(B, refresh.wearer(0));
        assertEquals("River", refresh.name(second));
        assertEquals(second, refresh.wearer(1));
        assertTrue(BlePackets.watchBelongsToRider(0, refresh.slot(B)));
        assertFalse(BlePackets.watchBelongsToRider(1, refresh.slot(B)));
        RiderProfiles unpaired = GymDirectory.detach(refresh);
        assertTrue(unpaired.gym.isEmpty());
        assertEquals(-1, unpaired.slot(B));
        assertEquals(2, unpaired.active.size());
        assertEquals(refresh.all.keySet(), unpaired.all.keySet());
    }

    @Test public void theServerMayNameTheTimeZoneButDoesNotHaveTo() {
        assertEquals("Europe/London", directory(profile(A,"Alex",0)).zone);
        Map<String, Object> reply = new LinkedHashMap<>();
        for (Map.Entry<?, ?> e : ((Map<?, ?>)Json.parse("{\"version\":1,\"householdId\":\""+HOME+"\",\"timeZone\":\"Nowhere/Here\"," +
                "\"settings\":{\"monthlyDollars\":0},\"profiles\":["+profile(A,"Alex",0)+"]}")).entrySet())
            reply.put((String)e.getKey(), e.getValue());
        assertNull(new GymDirectory(reply).zone);
        reply.remove("timeZone");
        assertNull(new GymDirectory(reply).zone);
    }

    @Test public void malformedWatchMapsAreRejectedBeforeTheyReplaceALiveRoster() {
        assertThrows(IllegalArgumentException.class, () -> directory(profile(A,"One",1)+","+profile(A,"Two",0)));
        assertThrows(IllegalArgumentException.class, () -> directory(profile(A,"One",0)+","+profile(B,"Two",0)));
        assertThrows(IllegalArgumentException.class, () -> directory(profile(A,"One",2)));
        assertThrows(IllegalArgumentException.class, () -> directory(profile("Guest","Guest",1)));
    }

    @Test public void noInsecureServerAddressesOrRedirectTargets() {
        assertEquals("https://gym.example:8443/home", GymClient.address(" https://gym.example:8443/home/ "));
        for (String invalid : new String[]{"http://gym.example", "https://me:pass@gym",
                "https://gym.example/a/../b", "https://gym.example/%2e%2e", "https://gym.example//evil",
                "https://gym.example?a=b", "https://gym.example#me", "https://gym.example:98765"}) {
            assertThrows(invalid, IllegalArgumentException.class, () -> GymClient.address(invalid));
        }
    }

    @Test public void uploadsHaveAnAllowListAndNeverContainLocalFilesOrTestRides() {
        Map<String, Object> stored = new LinkedHashMap<>();
        stored.put("id", "ride-15");
        stored.put("rider", "Local");
        stored.put("completed_at_ms", 1700000000123L);
        stored.put("duration_ms", 400000L);
        stored.put("measured_ms", 395000.0);
        stored.put("work_joules", 65000.5);
        stored.put("zone_ms", Arrays.asList(1000L, 21000L, 250000L, 60000L, 30000L));
        stored.put("zone_max_heart", 186L);
        stored.put("average_heart", 149L);
        stored.put("max_heart", 171L);
        stored.put("resistance_diagnostics", "private");
        stored.put("trace_file", "private");
        Map<String, Object> value = GymRide.summary(stored::get, A);
        assertEquals(A, value.get("rider"));
        assertEquals(395000L, value.get("measuredMs"));
        assertEquals(186L, value.get("zoneMax"));
        assertEquals(171L, value.get("maxHeart"));
        assertEquals(stored.get("zone_ms"), value.get("zoneMs"));
        assertFalse(Json.stringify(value).contains("private"));
        stored.put("simulated", true);
        assertNull(GymRide.summary(stored::get, A));
    }
}
