package app.homegym.bike;

import java.util.Collections;
import java.util.Set;
import org.junit.Test;
import static org.junit.Assert.*;

public class ChartPendingTest {
    @Test public void coversEveryCombinationOfLocalFileUploadAndRestoreMarkers(){
        String id="ride";
        for(int mask=0;mask<16;mask++){
            boolean sent=(mask&1)!=0, restored=(mask&2)!=0, lookedUp=(mask&4)!=0, local=(mask&8)!=0;
            Set<String> uploaded=sent?Collections.singleton(id):Collections.emptySet();
            Set<String> checked=lookedUp?Collections.singleton(id):Collections.emptySet();
            int[] probes={0};
            boolean pending=TraceSync.pendingChart(id,restored,uploaded,checked,key->{
                assertEquals(id,key);
                probes[0]++;
                return local;
            });
            assertEquals("pending: "+mask,(local && !sent) || (!local && restored && !lookedUp),pending);
            boolean ifPresent=!sent, ifMissing=restored && !lookedUp;
            assertEquals("disk probes: "+mask,ifPresent==ifMissing?0:1,probes[0]);
        }
    }
}
