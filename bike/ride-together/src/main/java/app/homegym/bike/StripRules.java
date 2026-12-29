package app.homegym.bike;

import java.util.function.IntUnaryOperator;

/** What the strips under the riding page show ({@link RideStrip}): the last five minutes, one value every five seconds. Pure Java, unit-tested. */
final class StripRules {
    private StripRules(){}
    static final int SLOTS=(int)(300_000L/RideTrace.STEP_MS);
    /** The bike and a strap are written down once a second: so long a step that has just begun may be without a value of its own. */
    static final long BEGUN_MS=2000;
    /**
     * Fills {@code values} with the newest steps of the ride and returns how many there are. One that has just begun shows the one
     * before it until its own value comes: else the end of a strip would go away for a second in every five, and stay away through a
     * pause that begins in that second. After that a gap is a gap.
     */
    static int read(long rideMs,IntUnaryOperator from,int[] values){
        int last=(int)Math.min(RideTrace.MAX_POINTS-1,rideMs/RideTrace.STEP_MS),count=Math.min(values.length,last+1);
        for(int i=0;i<count;i++)values[i]=from.applyAsInt(last-count+1+i);
        if(count>1 && values[count-1]==RideTrace.MISSING && rideMs%RideTrace.STEP_MS<BEGUN_MS)values[count-1]=values[count-2];
        return count;
    }
}
