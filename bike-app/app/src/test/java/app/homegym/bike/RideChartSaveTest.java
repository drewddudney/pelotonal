package app.homegym.bike;

import java.util.ArrayDeque;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.Test;
import static org.junit.Assert.*;

public class RideChartSaveTest {
    @Test public void confirmedWriteDoesNotWaitForCleanupAndLaterJobsCannotOvertakeIt()throws Exception{
        ArrayDeque<Runnable> disk=new ArrayDeque<>();
        StringBuilder order=new StringBuilder();
        AtomicReference<Future<Boolean>> handle=new AtomicReference<>();
        handle.set(RideTraceKeeper.submitSave(disk::add,()->{
            assertFalse(handle.get().isDone());
            order.append("write ");
            return true;
        },()->{
            assertTrue(handle.get().isDone());
            order.append("prune ");
        }));
        disk.add(()->order.append("next"));
        assertFalse(handle.get().isDone());
        while(!disk.isEmpty())disk.remove().run();
        assertTrue(handle.get().get());
        assertEquals("write prune next",order.toString());
    }

    @Test public void failedWriteNeverPrunesOrClaimsSuccess()throws Exception{
        Runnable unexpected=()->fail("pruned without a durable chart");
        assertFalse(RideTraceKeeper.submitSave(Runnable::run,()->false,unexpected).get());
        RuntimeException error=new IllegalStateException("disk unavailable");
        Future<Boolean> failed=RideTraceKeeper.submitSave(Runnable::run,()->{throw error;},unexpected);
        try{failed.get();fail("lost failure");}
        catch(ExecutionException expected){assertSame(error,expected.getCause());}
    }

    @Test public void traceNamesMatchExistingFilesForPlainAndLegacyIds(){
        assertEquals("",RideId.fileStem(null));
        for(String id:new String[]{"","abc.DEF-89_1","a/b","…","\\path","a b","🗺/class","a\n\tb"})
            assertEquals(id.replaceAll("[^A-Za-z0-9._-]","_"),RideId.fileStem(id));
    }
}
