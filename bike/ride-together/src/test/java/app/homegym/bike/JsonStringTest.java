package app.homegym.bike;

import java.util.List;
import org.junit.Test;
import static org.junit.Assert.*;

public class JsonStringTest {
    @Test public void escapedAndUnescapedRunsRoundTrip(){
        List<String> strings=List.of("","ride-1","Résumé · 🚲","a".repeat(8000),
            "\\","\"","a\\\"b", "first\nmiddle\tlast", "\b\f\n\r\t", "\u0001x\u001f");
        assertEquals(strings,Json.parse(Json.stringify(strings)));
        assertEquals("A/🗺B",Json.parse("\"\\u0041\\/\\uD83D\\uDDFAB\""));
        assertEquals("a\tb\nc",Json.parse("\"a\\tb\\nc\""));
    }

    @Test public void malformedStringsAndDuplicateDecodedKeysStillFail(){
        for(String text:List.of("\"","\"bad\nline\"","\"bad\\q\"","\"unterminated\\","\"\\u1\"",
                               "\"bad\\u12X4\"","{\"id\":1,\"\\u0069d\":2}","[\"ok\",\"missing]")){
            try{Json.parse(text);fail("Invalid JSON accepted: "+text);}
            catch(IllegalArgumentException expected){/* invalid, never a successful match */}
        }
    }
}
