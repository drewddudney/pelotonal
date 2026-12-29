package app.homegym;

import static org.junit.Assert.*;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.TimeUnit;
import org.junit.Test;

public class PictureQueueTest {
    /** A grid of 388 movements flies by. Every tile either gets its picture or hears that it has to ask again, and the last ones are served. */
    @Test public void nobodyWaitsForAPictureThatNeverComes() throws Exception {
        ExecutorService queue=PictureQueue.of(1,64);
        CountDownLatch slow=new CountDownLatch(1);
        List<Integer> done=Collections.synchronizedList(new ArrayList<>()),dropped=Collections.synchronizedList(new ArrayList<>());
        for(int i=0;i<388;i++) {
            int tile=i;
            queue.execute(PictureQueue.wish(()->{
                try {slow.await();}catch(InterruptedException stopped){return;}
                done.add(tile);
            },()->dropped.add(tile)));
        }
        assertEquals("one is being loaded, 64 wait",388-65,dropped.size());
        for(int i=1;i<dropped.size();i++)assertTrue("the oldest goes first",dropped.get(i-1)<dropped.get(i));
        slow.countDown();
        queue.shutdown();
        assertTrue(queue.awaitTermination(10,TimeUnit.SECONDS));
        assertEquals(65,done.size());
        assertEquals("what is on the screen now comes first",java.util.Arrays.asList(0,387,386,385),done.subList(0,4));
        assertTrue(done.contains(324));
        assertTrue(Collections.disjoint(done,dropped));
    }
    @Test public void aWishWithoutATileIsJustDropped() throws Exception {
        ExecutorService queue=PictureQueue.of(1,1);
        CountDownLatch slow=new CountDownLatch(1);
        List<Integer> done=Collections.synchronizedList(new ArrayList<>());
        for(int i=0;i<4;i++) {
            int n=i;
            queue.execute(()->{try {slow.await();}catch(InterruptedException stopped){return;}done.add(n);});
        }
        slow.countDown();queue.shutdown();
        assertTrue(queue.awaitTermination(10,TimeUnit.SECONDS));
        assertEquals(java.util.Arrays.asList(0,3),done);
        queue.execute(()->done.add(9));                        // after the end nothing happens, and nothing breaks
        assertEquals(2,done.size());
    }
}
