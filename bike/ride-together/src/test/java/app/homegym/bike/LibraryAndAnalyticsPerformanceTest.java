package app.homegym.bike;

import org.junit.Test;
import java.util.*;
import static org.junit.Assert.*;

public class LibraryAndAnalyticsPerformanceTest {
    @Test public void lowerHexPreservesLeadingZeroesAndSignedBytes() {
        byte[] digest = {0, 1, 15, 16, (byte) 128, (byte) 255};
        assertEquals("00010f1080ff", RideHex.prefix(digest, digest.length));
        assertEquals("00010f", RideHex.prefix(digest, 3));
    }

    @Test public void completedPrizeMonthsKeepPerMonthDuplicateRules() {
        List<String> riders = Arrays.asList("Alex", "Sam");
        long oct = Homes.midnight("2026-10-01");
        long nov = Homes.midnight("2026-11-01");
        long now = Homes.midnight("2026-12-01");
        List<Leaderboard.Ride> rides = Arrays.asList(
                new Leaderboard.Ride("same", "Alex", 60000, 0, 0, oct, 0),
                new Leaderboard.Ride("same", "Alex", 60000, 0, 60000, oct + 1, 320),
                new Leaderboard.Ride("same", "Alex", 60000, 0, 60000, nov, 320));
        List<Prize.Month> months = Prize.completed(rides, riders, now, Homes.POINTS, null, null);
        assertEquals(Arrays.asList("Alex"), months.get(0).winners);
        assertEquals(Collections.emptyList(), months.get(1).winners);
    }
}
