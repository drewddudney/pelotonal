package app.homegym.bike;

import java.util.function.IntUnaryOperator;
import org.junit.Test;
import static org.junit.Assert.*;

/** The two strips of the riding page, second by second as the ride's clock goes on. */
public class StripRulesTest {
    private static final int NONE=RideTrace.MISSING;
    /** A heart that is written down {@code late} ms into every step, 140 in the first one, 141 in the next. */
    private static IntUnaryOperator heart(long rideMs,long late){return step->step*RideTrace.STEP_MS+late<=rideMs?140+step:NONE;}
    private static int[] at(long rideMs,IntUnaryOperator from){
        int[] all=new int[StripRules.SLOTS];int n=StripRules.read(rideMs,from,all);return java.util.Arrays.copyOf(all,n);
    }

    @Test public void theNewestEndNeverBlinks(){
        for(long ms=1000;ms<900_000;ms+=1000){
            int[] all=at(ms,heart(ms,1000));
            assertTrue(ms+" ms",all[all.length-1]!=NONE);
        }
        assertArrayEquals("a step without its own value yet",new int[]{140,140},at(5000,heart(5000,1000)));
        assertArrayEquals("and with it",new int[]{140,141},at(6000,heart(6000,1000)));
    }
    @Test public void aPauseInTheFirstSecondOfAStepKeepsTheEnd(){
        // The clock stands still, so nobody looks again: what stood there at that moment stays.
        for(long ms:new long[]{35_000,35_400,36_999})assertEquals(146,at(ms,step->step<7?140+step:NONE)[7]);
    }
    @Test public void aReadingThatStaysAwayIsAGap(){
        assertEquals(NONE,at(37_000,step->step<7?140+step:NONE)[7]);
        assertEquals("nothing is made up from further back",NONE,at(40_500,step->step<7?140+step:NONE)[8]);
    }
    @Test public void withoutAReadingNothingIsThere(){
        assertArrayEquals(new int[]{NONE},at(400,step->NONE));
        assertArrayEquals(new int[]{NONE,NONE},at(5400,step->NONE));
    }
    @Test public void onlyTheLastFiveMinutesStay(){
        int[] all=at(612_500,step->step);
        assertEquals(60,all.length);assertEquals(63,all[0]);assertEquals(122,all[59]);
    }
}
