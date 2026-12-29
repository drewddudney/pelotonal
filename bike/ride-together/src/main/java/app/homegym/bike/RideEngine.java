package app.homegym.bike;

/** Monotonic ride clock and measured work. UI/video lifetimes do not own this state. */
final class RideEngine {
    static final long FRESH_MS=2500;
    static final double METERS_PER_MILE=1609.344, MPH_TO_MPS=0.44704;
    boolean active;
    long durationMs,measuredMs,pedalingMs;
    double workJoules,cadenceIntegral,maxWatts,distanceMeters;
    // Heart rate (from a watch or strap): time heard, bpm·s integral, peak and time in each zone.
    long heartMs;double heartIntegral,maxHeart;final long[] zoneMs=new long[5];
    /** The rider's max heart rate for zones; 0 when not set (zones are then not counted). */
    int maxHeartRate;
    private long cursor,sampleAt=-1,heartAt=-1;
    private double watts,cadence,bpm;
    /** The bike has no wheel to measure: speed and distance are worked out from the power. */
    static double speedMph(double power) {return BuildFlags.EXTRAS.milesPerHour(power);}
    void resume(long now) { if(!active){active=true;cursor=now;sampleAt=-1;heartAt=-1;} }
    void pause(long now) { advance(now);active=false;sampleAt=-1;heartAt=-1; }
    void sample(long now,double w,double rpm) {
        advance(now);
        if(!Double.isFinite(w) || !Double.isFinite(rpm) || w<0 || w>2500 || rpm<0 || rpm>250) {sampleAt=-1;return;}
        watts=w;cadence=rpm;sampleAt=now;
        if(active)maxWatts=Math.max(maxWatts,w);
    }
    void clearSample(long now) { advance(now);sampleAt=-1; }
    /** A heart-rate reading. Implausible values end the current reading instead of being stored. */
    void heart(long now,double value) {
        advance(now);
        if(!Effort.validHeart(value)){heartAt=-1;return;}
        bpm=value;heartAt=now;
        if(active)maxHeart=Math.max(maxHeart,value);
    }
    void clearHeart(long now) { advance(now);heartAt=-1; }
    /** Forgets the ride's heart totals (it changed hands, so those beats were someone else's). Time and bike totals stay. */
    void clearHeartTotals() { heartAt=-1;heartMs=0;heartIntegral=0;maxHeart=0;java.util.Arrays.fill(zoneMs,0); }
    void advance(long now) {
        if(!active)return;
        if(now<cursor){sampleAt=-1;cursor=now;return;}
        long delta=now-cursor;durationMs+=delta;
        long known=sampleAt<0?0:Math.max(0,Math.min(now,sampleAt+FRESH_MS)-Math.max(cursor,sampleAt));
        if(known>0) {
            measuredMs+=known;workJoules+=watts*known/1000.0;
            cadenceIntegral+=cadence*known/1000.0;
            distanceMeters+=speedMph(watts)*MPH_TO_MPS*known/1000.0;
            if(cadence>0)pedalingMs+=known;
        }
        long heard=heartAt<0?0:Math.max(0,Math.min(now,heartAt+Effort.HEART_FRESH_MS)-Math.max(cursor,heartAt));
        if(heard>0) {
            heartMs+=heard;heartIntegral+=bpm*heard/1000.0;
            int z=Effort.zone(bpm,maxHeartRate);if(z>0)zoneMs[z-1]+=heard;
        }
        cursor=now;
    }
    double averageWatts() {return measuredMs>0?workJoules*1000/measuredMs:0;}
    double averageCadence() {return measuredMs>0?cadenceIntegral*1000/measuredMs:0;}
    double averageHeart() {return heartMs>0?heartIntegral*1000/heartMs:0;}
    double calories() {return Effort.calories(workJoules);}
    /** Upper bound for derived distance: the 2,500 W reading cap's speed over measured time. */
    static double maxDistance(double measuredMs) {return measuredMs/1000.0*FASTEST;}
    /** No bike of a home measures more than this, whichever way it works out speed; a home's server holds to it too. Meters a second. */
    private static final double FASTEST=35.6;
    void restore(long duration,long measured,long pedaled,double work,double integral,double peak,double distance) {
        active=false;cursor=0;sampleAt=-1;heartAt=-1;
        heartMs=0;heartIntegral=0;maxHeart=0;java.util.Arrays.fill(zoneMs,0);
        durationMs=Math.max(0,duration);measuredMs=Math.max(0,Math.min(durationMs,measured));
        pedalingMs=Math.max(0,Math.min(measuredMs,pedaled));
        workJoules=Double.isFinite(work)?Math.max(0,Math.min(work,measuredMs/1000.0*2500)):0;
        cadenceIntegral=Double.isFinite(integral)?Math.max(0,Math.min(integral,measuredMs/1000.0*250)):0;
        maxWatts=Double.isFinite(peak)?Math.max(0,Math.min(2500,peak)):0;
        distanceMeters=Double.isFinite(distance)?Math.max(0,Math.min(distance,maxDistance(measuredMs))):0;
    }
    /** Restores heart totals from a checkpoint, bounded by the restored ride time. Call after {@link #restore}. */
    void restoreHeart(long heard,double integral,double peak,long[] zones) {
        heartMs=Math.max(0,Math.min(durationMs,heard));
        heartIntegral=Double.isFinite(integral)?Math.max(0,Math.min(integral,heartMs/1000.0*230)):0;
        maxHeart=Effort.validHeart(peak) && heartMs>0?peak:0;
        long left=heartMs;
        for(int i=0;i<zoneMs.length;i++){zoneMs[i]=zones!=null && i<zones.length?Math.max(0,Math.min(left,zones[i])):0;left-=zoneMs[i];}
    }
    void reset() {restore(0,0,0,0,0,0,0);}
}
