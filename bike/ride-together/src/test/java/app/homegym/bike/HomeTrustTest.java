package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** The number that stands on the bike and beside the code, and the addresses a bike will talk to. */
public class HomeTrustTest {
    @Test public void theCheckNumberIsTheSameOnEveryDevice() {
        assertEquals(64, HomeTrust.print(new byte[0]).length());
        assertEquals("SHA-256 of nothing begins with e3b0c44298", "09779 2322 8312", HomeTrust.check(new byte[0]));
        assertEquals("small ones are filled up", "00000 0000 0001", HomeTrust.check("0000000001" + "00".repeat(27)));
        assertEquals("the largest has 13 digits", "10995 1162 7775", HomeTrust.check("ff".repeat(32)));
    }

    @Test public void onlySafeAddresses() {
        assertEquals("https://gym.example:8443/home", HomeClient.address(" https://gym.example:8443/home/ "));
        assertEquals("nobody types that", "https://gym.example.org", HomeClient.address("gym.example.org"));
        for (String invalid : new String[]{"", "http://gym.example", "ftp://gym.example", "https://me:pass@gym.example", "https://gym.example/a/../b", "https://gym.example/%2e%2e",
                "https://gym.example//evil", "https://gym.example?a=b", "https://gym.example#me", "https://gym.example:98765", "https://"})
            assertThrows(invalid, IllegalArgumentException.class, () -> HomeClient.address(invalid));
    }
}
