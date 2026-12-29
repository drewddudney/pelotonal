package app.homegym.bike;

import org.junit.After;
import org.junit.Test;
import java.time.*;
import static org.junit.Assert.*;

/** Days and months begin when they do at home, wherever the bike thinks it is. */
public class HomeTimeTest {
    @After public void home() { Homes.zone(); }

    @Test public void aMonthEndsWhenItEndsAtHome() {
        long at = Instant.parse("2030-04-30T23:30:00Z").toEpochMilli();
        HomeTime.use("Europe/Berlin");
        assertEquals(YearMonth.of(2030, 5), HomeTime.month(at));
        assertEquals(LocalDate.of(2030, 5, 1), HomeTime.day(at));
        HomeTime.use("Asia/Kolkata");
        assertEquals(Instant.parse("2030-04-30T18:30:00Z").toEpochMilli(), HomeTime.start(YearMonth.of(2030, 5)));
        assertTrue(CalorieRace.Total.of("Alex", "2030-04", "500", Instant.parse("2030-05-01T00:30:00Z").toEpochMilli()).isFinal());
        HomeTime.use("America/New_York");
        assertEquals(YearMonth.of(2030, 4), HomeTime.month(at));
        assertFalse("six hours after the month there", CalorieRace.Total.of("Alex", "2030-04", "500", Instant.parse("2030-05-01T09:59:59Z").toEpochMilli()).isFinal());
        assertTrue(CalorieRace.Total.of("Alex", "2030-04", "500", Instant.parse("2030-05-01T10:00:00Z").toEpochMilli()).isFinal());
    }

    @Test public void withoutOneItIsTheBikesOwn() {
        for (String none : new String[]{null, "", "Mars/Base", "nonsense"}) {
            HomeTime.use(none);
            assertEquals(ZoneId.systemDefault(), HomeTime.zone());
        }
    }
}
