package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class IdleRulesTest {
    @Test public void aBikeLeftAloneSleepsAfterTenMinutes(){
        long limit=IdleRules.limit(false,false,true);
        assertFalse(IdleRules.idle(1000,1000+limit-1,limit));
        assertTrue(IdleRules.idle(1000,1000+limit,limit));
        assertEquals(10*60000L,limit);
        assertEquals("a ride left counting is no different",limit,IdleRules.limit(false,true,true));
        assertEquals("no ride: missing readings don't matter",limit,IdleRules.limit(false,false,false));
    }
    @Test public void aShowGetsLonger(){
        assertEquals(IdleRules.SHOW_MS,IdleRules.limit(true,true,true));
        assertTrue(IdleRules.SHOW_MS>IdleRules.PLAIN_MS);
    }
    @Test public void aRideWithoutReadingsIsNotCutShort(){
        assertEquals("the rider may well be pedaling",IdleRules.BLIND_MS,IdleRules.limit(false,true,false));
        assertEquals(IdleRules.BLIND_MS,IdleRules.limit(true,true,false));
    }
    @Test public void onlyFreshCadenceIsPedaling(){
        assertTrue(IdleRules.pedaling(true,60));
        assertFalse(IdleRules.pedaling(false,60));
        assertFalse(IdleRules.pedaling(true,0));
        assertFalse(IdleRules.pedaling(true,Double.NaN));
    }
}
