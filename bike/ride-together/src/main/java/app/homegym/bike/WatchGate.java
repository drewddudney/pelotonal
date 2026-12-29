package app.homegym.bike;

/**
 * Watch mode's effort gate: shows keep playing while the rider holds their own minimum cadence and/or power.
 * Dropping below for longer than the grace period pauses; holding the minimum again for a moment resumes.
 * No fresh bike reading counts as below the minimum: nothing is assumed.
 */
final class WatchGate {
    enum State {PLAYING,WARNING,PAUSED}
    static final long RESUME_MS=1500;
    int minRpm,minWatts;long graceMs;
    private State state=State.PAUSED;
    private long belowSince=-1,aboveSince=-1;
    WatchGate(int minRpm,int minWatts,int graceSeconds){retune(minRpm,minWatts,graceSeconds);}
    /** Changes the minimum mid-show; the next update applies it from the current state. */
    void retune(int minRpm,int minWatts,int graceSeconds){
        this.minRpm=Math.max(0,minRpm);this.minWatts=Math.max(0,minWatts);this.graceMs=Math.max(0,graceSeconds)*1000L;
    }
    /** Pauses at once, e.g. while the workout itself is paused; the minimum must then be held again to resume. */
    void hold(){state=State.PAUSED;belowSince=-1;aboveSince=-1;}
    /** Starts from playing (a show that's already on, moving into the video box): the next reading below the minimum warns first. */
    void carryOn(){state=State.PLAYING;belowSince=-1;aboveSince=-1;}
    /** Cadence and power both Off: nothing pauses on its own (only the rider's own pause), whatever the bike reads. */
    boolean off(){return minRpm==0 && minWatts==0;}
    boolean meets(boolean fresh,double cadence,double watts){
        if(off())return true;
        if(!fresh || !Double.isFinite(cadence) || !Double.isFinite(watts))return false;
        return cadence>=minRpm && watts>=minWatts;
    }
    /** Advances the gate. {@code now} is a monotonic clock in milliseconds. With the minimum Off it always plays, at once. */
    State update(long now,boolean fresh,double cadence,double watts){
        if(off()){state=State.PLAYING;belowSince=-1;aboveSince=-1;return state;}
        boolean ok=meets(fresh,cadence,watts);
        if(ok){
            belowSince=-1;
            if(state==State.WARNING)state=State.PLAYING;
            else if(state==State.PAUSED){if(aboveSince<0)aboveSince=now;if(now-aboveSince>=RESUME_MS){state=State.PLAYING;aboveSince=-1;}}
        }else{
            aboveSince=-1;
            if(state==State.PLAYING){belowSince=now;state=graceMs==0?State.PAUSED:State.WARNING;}
            else if(state==State.WARNING && now-belowSince>=graceMs)state=State.PAUSED;
        }
        return state;
    }
    State state(){return state;}
    boolean playing(){return state!=State.PAUSED;}
    /** Seconds left before a pause while warning, rounded up; 0 otherwise. */
    int secondsLeft(long now){return state==State.WARNING?(int)Math.max(1,(graceMs-(now-belowSince)+999)/1000):0;}
    static final String OFF="Off · never pauses";
    String requirement(){
        if(minRpm>0 && minWatts>0)return minRpm+" rpm and "+minWatts+" W";
        if(minRpm>0)return minRpm+" rpm";
        if(minWatts>0)return minWatts+" W";
        return OFF;
    }
}
