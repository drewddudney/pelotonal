package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** Pedaling starts a ride; pedaling through the end of one doesn't start the next. */
public class AutoStartTest {
    /** Feeds a reading every 250 ms (the bike's rate is faster; the rule only cares about time) and says whether it started. */
    private static boolean ride(AutoStart a,long from,long to,double rpm){
        boolean started=false;for(long t=from;t<=to;t+=250)started|=a.update(t,true,rpm);return started;
    }

    @Test public void heldPedalingStartsARide(){
        AutoStart a=new AutoStart();
        assertFalse("a nudge isn't a ride",ride(a,0,1500,60));
        assertTrue(ride(a,1750,4000,60));
    }
    @Test public void staleOrSlowReadingsNeverStartOne(){
        AutoStart a=new AutoStart();
        for(long t=0;t<=5000;t+=250)assertFalse(a.update(t,false,90));
        assertFalse(ride(a,5250,10000,AutoStart.MIN_RPM-1));
        assertFalse(a.update(10250,true,Double.NaN));
    }
    @Test public void pedalingThroughTheEndDoesntStartANewRide(){
        AutoStart a=new AutoStart();
        a.rideEnded();
        assertFalse("still pedaling after End: no new ride",ride(a,0,30000,85));
        assertTrue(a.waitingForStop());
    }
    @Test public void stoppingThenPedalingStartsTheNextRide(){
        AutoStart a=new AutoStart();
        a.rideEnded();
        assertFalse(ride(a,0,5000,85));
        assertFalse("a moment under 20 rpm isn't a stop",ride(a,5250,6000,5));
        assertTrue(a.waitingForStop());
        assertFalse(ride(a,6250,6750,85));
        assertFalse(ride(a,7000,9500,0));
        assertFalse("stopped",a.waitingForStop());
        assertTrue("the next ride starts as usual",ride(a,9750,12500,70));
    }
    @Test public void aSilentBikeCountsAsStopped(){
        AutoStart a=new AutoStart();
        a.update(0,true,80);a.rideEnded();
        assertFalse(a.update(250,true,80));
        // The bike passes on fresh readings only: none for a minute means nobody was pedaling.
        assertFalse(a.update(60000,true,80));
        assertFalse(a.waitingForStop());
        assertTrue(ride(a,60250,62500,80));
    }
    @Test public void theRideBeforeKeepsTheClockSoEndingIsntASilence(){
        AutoStart a=new AutoStart();
        for(long t=0;t<=600000;t+=250)a.watch(t,true,85); // ten minutes of riding: nothing starts during a ride
        a.rideEnded();
        assertFalse(ride(a,600250,620000,85));
        assertTrue(a.waitingForStop());
    }
    @Test public void readingsDuringARideNeverStartOne(){
        AutoStart a=new AutoStart();
        for(long t=0;t<=10000;t+=250)a.watch(t,true,90);
        assertFalse("pedaling seen only while a ride ran doesn't count as held",a.update(10250,true,90));
    }
    @Test public void aScreenChangeKeepsTheWait(){
        AutoStart a=new AutoStart();
        a.rideEnded();a.reset();
        assertTrue(a.waitingForStop());
        assertFalse(ride(a,0,5000,90));
    }
}
