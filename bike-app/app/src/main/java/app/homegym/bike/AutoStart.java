package app.homegym.bike;

/**
 * Starts a ride when the rider actually starts pedaling, not when a screen opens: cadence must be held for a couple
 * of seconds so a nudge of the pedals doesn't count. After a ride ends the pedals are usually still turning (the rider
 * taps End mid-stroke, the flywheel spins down), so the next ride waits until they have stopped. Pure Java so the rule is
 * unit-tested.
 */
final class AutoStart {
    static final double MIN_RPM=20;
    static final long HOLD_MS=2000;
    /** How long the pedals must be still (or the bike silent) after a ride ends before pedaling starts another. */
    static final long STOPPED_MS=2000;
    private long since=-1,stoppedSince=-1,lastReading=-1;
    private boolean waitForStop;
    /** Forgets pedaling in progress (a screen changed); a wait for the pedals to stop stays. */
    void reset(){since=-1;}
    /** A ride just ended: no ride starts by itself until the pedals have stopped. */
    void rideEnded(){waitForStop=true;since=-1;stoppedSince=-1;}
    boolean waitingForStop(){return waitForStop;}
    /**
     * True once pedaling has been held for {@link #HOLD_MS}. Missing or stale readings never count as pedaling. After a
     * ride ends, pedaling counts only once cadence has stayed under {@link #MIN_RPM} for {@link #STOPPED_MS}, or no
     * reading came for that long (the bike only passes on fresh ones).
     */
    boolean update(long now,boolean fresh,double cadence){return read(now,fresh,cadence,true);}
    /**
     * A reading while no ride can start by itself (one is under way, or no screen is armed). Nothing starts, but the
     * wait for the pedals to stop still follows it, and a gap in readings is measured from it.
     */
    void watch(long now,boolean fresh,double cadence){read(now,fresh,cadence,false);}
    private boolean read(long now,boolean fresh,double cadence,boolean canStart){
        boolean pedaling=fresh && Double.isFinite(cadence) && cadence>=MIN_RPM;
        boolean silent=lastReading>=0 && now-lastReading>=STOPPED_MS;
        lastReading=now;
        if(waitForStop){
            since=-1;
            if(silent){waitForStop=false;stoppedSince=-1;}
            else if(pedaling){stoppedSince=-1;return false;}
            else{if(stoppedSince<0)stoppedSince=now;if(now-stoppedSince<STOPPED_MS)return false;waitForStop=false;stoppedSince=-1;}
        }
        if(!pedaling || !canStart){since=-1;return false;}
        if(since<0)since=now;
        return now-since>=HOLD_MS;
    }
}
