package app.homegym.bike;

import java.util.List;
import org.junit.Test;
import static org.junit.Assert.*;

public class JsonNumberTest {
    @Test public void wholeNumbersRetainTheirExactSignedValue() {
        for (long n : new long[]{0, -1, 1, -128, 1800000000000L, 9007199254740993L,
                999999999999999999L, -1000000000000000000L, Long.MIN_VALUE, Long.MAX_VALUE}) {
            assertEquals(n, Json.parse(Long.toString(n)));
        }
        assertEquals(0L, Json.parse("-0"));
    }

    @Test public void decimalExponentAndOversizedValuesRemainDoubles() {
        for (String text : List.of("-0.0", "0.01", "123.4e-2", "-12E+2", "4e0", "9223372036854775808",
                "-9223372036854775809", "123456789012345678901234567890.25")) {
            assertEquals(Double.valueOf(text), Json.parse(text));
        }
    }

    @Test public void invalidNumbersAreRejectedInsideArrays() {
        for (String token : List.of("01", "-01", "--1", "-", "+1", ".5", "1.", "1.e2", "1e", "1e+-2",
                "1e-", "1E+","1e9999", "NaN", "Infinity", "1٢")) {
            assertThrows(token, IllegalArgumentException.class, () -> Json.parse("[1," + token + ",2]"));
        }
    }
}
