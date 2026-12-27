package app.homegym.bike;

/** When to ask who's riding, how long the auto-start banner stays, and when handing a ride over needs a confirmation. Pure Java, unit-tested. */
final class RiderRules {
    private RiderRules(){}
    static final long IDLE_MS=20*60000L, BANNER_MS=8000, CONFIRM_MS=60000, RESUME_MS=60000;
    /**
     * "Who's riding?" is due on a cold start (lastUsed &lt; 0) or after 20 minutes with no ride and no screen in front
     * (the app in the background or the screen off). Never while a ride is unfinished.
     */
    static boolean pickerDue(boolean unfinished,long lastUsed,long now){return !unfinished && (lastUsed<0 || now-lastUsed>=IDLE_MS);}
    /** Milliseconds left of the "Riding as" banner for an auto-start at {@code at}; 0 once it's over (or for none). */
    static long bannerLeft(long at,long now){return at<=0 || now<at?0:Math.max(0,BANNER_MS-(now-at));}
    /** Pedaling announces "Riding as" for a new ride, or one picked up after a minute or more paused (someone else may have got on); not after a moment's pause. */
    static boolean announce(boolean newRide,long pausedForMs){return newRide || pausedForMs>=RESUME_MS;}
    /** A ride that's been going a minute or more is only handed to the other rider after they confirm. */
    static boolean confirmSwitch(long durationMs){return durationMs>=CONFIRM_MS;}
}
