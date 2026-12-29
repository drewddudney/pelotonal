package app.homegym.bike;

import static org.junit.Assert.*;
import org.junit.Test;

/** History: what kind of ride it was, and a month that ends above whatever floats over the dock. */
public final class HistoryPageTest {
    @Test public void aGameAndAShowAreCalledWhatTheyAre(){
        assertEquals("Game",HistoryScreen.modeLabel("game"));
        assertEquals("Show",HistoryScreen.modeLabel("watch"));
        assertEquals("Scenic Ride",HistoryScreen.modeLabel("scenic"));
        assertEquals("Class",HistoryScreen.modeLabel("class"));
        assertEquals("Class",HistoryScreen.modeLabel("well"));
        assertEquals("Free Ride",HistoryScreen.modeLabel("free"));
    }
    @Test public void aMonthEndsAboveWhatFloatsHoweverManyWeeksItHas(){
        for(int weeks=4;weeks<=6;weeks++){
            float free=HistoryScreen.monthEnds(weeks,false),low=HistoryScreen.monthEnds(weeks,true);
            assertTrue(weeks+" weeks end at "+free+", the dock begins at 956",free<940);
            assertTrue(weeks+" weeks end at "+low+", Manual and Auto begin at 858 during a ride",low<850);
        }
    }
    @Test public void aNumberHasItsCommaFromAThousandOn(){
        assertEquals("999",HistoryScreen.whole(999.4));
        assertEquals("1,040",HistoryScreen.whole(1040));
        assertEquals("1 ride",HistoryScreen.count(1));
        assertEquals("1,204 rides",HistoryScreen.count(1204));
        assertEquals("46 min",HistoryScreen.hours(46*60000L));
        assertEquals("1,003 h 20 min",HistoryScreen.hours((1003*60+20)*60000L));
        assertEquals("+38",RideDetailScreen.signed(37.6));
        assertEquals("−2,913",RideDetailScreen.signed(-2913));
        assertEquals("0",RideDetailScreen.signed(-.4));
    }
}
