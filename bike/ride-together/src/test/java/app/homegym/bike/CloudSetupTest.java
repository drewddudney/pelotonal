package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** iCloud without this version's record types: pictures and charts ask again after hours, whatever words the rider reads. */
public class CloudSetupTest {
    @Test public void theRidersSentenceStillCountsAsASetupThatIsMissing() {
        assertTrue(PhotoRecords.missingType(CloudSync.NOT_READY));
        assertEquals(TraceSync.SCHEMA_BACKOFF_MS, TraceSync.backoff(CloudSync.NOT_READY));
        assertFalse("words for riders", CloudSync.NOT_READY.toLowerCase(java.util.Locale.US).contains("schema"));
    }

    @Test public void iCloudsOwnWordsForItStillCount() {
        for (String reason : new String[]{"iCloud error 400: BAD_REQUEST Did not find record type: RiderPhoto",
                "iCloud error 400: BAD_REQUEST Field 'updatedAt' is not marked sortable"}) {
            assertTrue(reason, PhotoRecords.missingType(reason));
            assertEquals(reason, TraceSync.SCHEMA_BACKOFF_MS, TraceSync.backoff(reason));
        }
    }

    @Test public void anythingElseIsTriedAgainSoon() {
        for (String reason : new String[]{null, "", "iCloud error 503: SERVICE_UNAVAILABLE", "timeout"}) {
            assertFalse(PhotoRecords.missingType(reason));
            assertEquals(TraceSync.ERROR_BACKOFF_MS, TraceSync.backoff(reason));
        }
    }
}
