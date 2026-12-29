package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** A ride ended on the rider's watch: every full-screen page hears of it once, and never of one from before it opened. */
public class WatchEndTest {
    private final WatchEnd end=new WatchEnd();
    @Test public void whatHappenedBeforeThePageOpenedIsNoNews(){
        end.from(3,1,2);assertNull(end.news(3,1,2));
    }
    @Test public void eachEndIsSaidOnce(){
        end.from(3,1,0);
        assertEquals("Ride saved from the watch",end.news(4,1,0));assertNull(end.news(4,1,0));
        assertEquals("Ride discarded from the watch",end.news(4,2,0));assertNull(end.news(4,2,0));
        assertEquals("Ride saved from the watch",end.news(5,2,0));
    }
    @Test public void anEndThatCouldNotBeWrittenIsSaidEachTime(){
        end.from(0,0,1);
        assertEquals("Ride not ended. It’s still paused.",end.news(0,0,2));assertNull(end.news(0,0,2));
        assertEquals(WatchEnd.FAILED,end.news(0,0,3));
        assertEquals("then there was room for it","Ride saved from the watch",end.news(1,0,3));assertNull(end.news(1,0,3));
    }
    @Test public void aPageThatComesBackStartsAfresh(){
        end.from(0,0,0);assertNotNull(end.news(1,0,0));
        end.from(2,0,0);assertNull("ended while the page was away",end.news(2,0,0));
    }
}
