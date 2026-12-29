package app.homegym.bike;

import java.time.*;
import java.util.*;

/** Made-up homes for the tests: Alex and Sam, what their months went by, and people of no home at all. */
final class Homes {
    private Homes() {}

    static final ZoneId ZONE = ZoneId.of("America/New_York");
    static final List<String> RIDERS = Collections.unmodifiableList(Arrays.asList("Alex", "Sam"));
    static final YearMonth OCTOBER = YearMonth.of(2026, 10), DECEMBER = YearMonth.of(2026, 12);
    static { zone(); }
    /** Miles from October on and their Move rings since December: $100 a month, and 90 percent of what Alex burns. */
    static final Race MOVE = race(new Race.Rule(OCTOBER, Leaderboard.Metric.DISTANCE, true, 100, Collections.emptyMap()),
            new Race.Rule(DECEMBER, Leaderboard.Metric.CALORIES, true, 100, Collections.singletonMap("Alex", 90)));
    /** Miles from October on, time in heart zones since December. */
    static final Race POINTS = race(new Race.Rule(OCTOBER, Leaderboard.Metric.DISTANCE, true, 100, Collections.emptyMap()),
            new Race.Rule(DECEMBER, Leaderboard.Metric.POINTS, true, 100, Collections.emptyMap()));

    static Race race(Race.Rule... rules) { return new Race(Arrays.asList(rules), RIDERS, null, true); }

    /** The time zone is the whole app's. Every test that asks for a day goes through here first. */
    static void zone() { HomeTime.use("America/New_York"); }
    static long at(String time) { return LocalDateTime.parse(time).atZone(ZONE).toInstant().toEpochMilli(); }
    static long midnight(String date) { return at(date + "T00:00"); }

    /** Alex and Sam with ids an older app of theirs stored. */
    static RiderProfiles pair() {
        return new RiderProfiles(Arrays.asList(new RiderProfiles.Profile("Alex", "Alex", 0, 0, false), new RiderProfiles.Profile("Sam", "Sam", 1, 1, false)));
    }
    /** A bike without a server. */
    static RiderProfiles strangers(int riders) {
        List<RiderProfiles.Profile> all = new ArrayList<>();
        for (int i = 0; i < riders; i++) all.add(new RiderProfiles.Profile(String.format("p%032x", i + 1), "Rider " + (i + 1), i, RiderProfiles.NO_SLOT, false));
        return new RiderProfiles(all);
    }
}
