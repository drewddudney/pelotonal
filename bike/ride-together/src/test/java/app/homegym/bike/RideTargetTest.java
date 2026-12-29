package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** Whether a tap on Start, Pause, Resume or End still means what the button said when the finger came down. */
public class RideTargetTest {
    @Test public void aTapMeansTheRideItWasMadeOn(){
        assertTrue(RideTarget.same("ride-1","Alex","ride-1","Alex"));
        assertFalse("the watch ended it and another one began",RideTarget.same("ride-1","Alex","ride-2","Alex"));
        assertFalse("handed to somebody else",RideTarget.same("ride-1","Alex","ride-1","Sam"));
        assertFalse("ended: no ride any more",RideTarget.same("ride-1","Alex","","Alex"));
    }
    @Test public void startPauseAndResumeMeanWhatTheySaid(){
        assertTrue("Start, and nothing has begun",RideTarget.still(false,false,false,0));
        assertFalse("Start, but the pedals or the watch were quicker",RideTarget.still(false,false,true,0));
        assertTrue("Pause, and it goes on",RideTarget.still(true,true,true,61_000));
        assertFalse("Pause, but the watch has just paused it: the tap would resume",RideTarget.still(true,true,false,61_000));
        assertTrue("Resume, and it's still paused",RideTarget.still(false,true,false,61_000));
        assertFalse("Resume, but the pedals already did",RideTarget.still(false,true,true,61_000));
        assertFalse("Resume, but the ride is gone: the tap would start a new one",RideTarget.still(false,true,false,0));
    }
}
