package app.homegym.bike;

/**
 * When the bike counts as left alone (pure Java, so it's tested): nobody pedaling, touching the screen or using a phone
 * controller for a while. The screen then goes dark (ScreenSleep) and a ride still counting is paused (RideService).
 */
final class IdleRules {
    /** Ordinary screens, a paused ride and the games. */
    static final long PLAIN_MS=10*60000L;
    /** A show or a scenic ride is playing: someone may be watching between efforts. */
    static final long SHOW_MS=30*60000L;
    /** A class is playing (some have long stretches off the pedals), or a ride whose bike readings are missing, so pedaling can't be seen. */
    static final long CLASS_MS=120*60000L;
    /** Under this the pedals count as still. */
    static final double MIN_RPM=10;

    static long limit(boolean classPlaying,boolean showPlaying,boolean riding,boolean readings){
        if(classPlaying || riding && !readings)return CLASS_MS;
        return showPlaying?SHOW_MS:PLAIN_MS;
    }
    static boolean pedaling(boolean fresh,double cadence){return fresh && Double.isFinite(cadence) && cadence>=MIN_RPM;}
    static boolean idle(long lastUsed,long now,long limit){return now-lastUsed>=limit;}
    private IdleRules(){}
}
