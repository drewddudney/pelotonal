package app.homegym.bike;

/**
 * When the bike counts as left alone (pure Java, so it's tested): nobody pedaling or touching the screen for
 * a while. The screen then goes dark (ScreenSleep) and a ride still counting is paused (RideService).
 */
final class IdleRules {
    /** Ordinary screens and a paused ride. */
    static final long PLAIN_MS=10*60000L;
    /** A show or a scenic ride is playing: someone may be watching between efforts. */
    static final long SHOW_MS=30*60000L;
    /** A ride whose bike readings are missing: pedaling can't be seen. */
    static final long BLIND_MS=120*60000L;
    /** Under this the pedals count as still. */
    static final double MIN_RPM=10;

    static long limit(boolean showPlaying,boolean riding,boolean readings){
        if(riding && !readings)return BLIND_MS;
        return showPlaying?SHOW_MS:PLAIN_MS;
    }
    static boolean pedaling(boolean fresh,double cadence){return fresh && Double.isFinite(cadence) && cadence>=MIN_RPM;}
    static boolean idle(long lastUsed,long now,long limit){return now-lastUsed>=limit;}
    private IdleRules(){}
}
