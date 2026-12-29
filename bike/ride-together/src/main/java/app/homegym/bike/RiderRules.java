package app.homegym.bike;

/** When to ask who's riding, how long the auto-start banner stays, when handing a ride over needs a confirmation, and what may take a ride over. Pure Java, unit-tested. */
final class RiderRules {
    private RiderRules(){}
    static final long IDLE_MS=20*60000L, BANNER_MS=8000, CONFIRM_MS=60000, RESUME_MS=60000, LOOK_MS=60000;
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
    /** A class that was open for less than a minute of the ride (since {@code from}, -1 when unknown) was only looked at: the ride keeps the name it had. */
    static boolean onlyLooked(long from,long durationMs){return from>=0 && durationMs-from<LOOK_MS;}
    /**
     * Whether a class takes its name away with it when its player goes ({@code closing} is the player's class, {@code riding} the
     * ride's). Never another class's name, and not while a second player shows the same one. Without a ride the next one isn't the
     * class's. A ride that is going is called again what it was before, if the class was closed and had only been looked at.
     */
    static boolean classGoes(String closing,String riding,boolean shownElsewhere,boolean ride,boolean closed,long from,long durationMs){
        return !closing.isEmpty() && closing.equals(riding) && !shownElsewhere && (!ride || closed && onlyLooked(from,durationMs));
    }
    /**
     * What has to be finished before another app's show, a scenic route, a game or a class may take the ride over ("" when it may): the
     * ride takes the newcomer's name, and a class or a game would be gone from History. A show and a scenic route may follow one another,
     * and a game or a class goes on as itself.
     * {@code mode}, {@code title} and {@code classUrl} are the ride's, {@code over} says that its class has played to the end; {@code next}
     * and {@code name} are the newcomer's ("watch", "scenic", "game", or "class", which is known by its link).
     */
    static String finishFirst(boolean unfinished,String mode,String title,String classUrl,boolean over,String next,String name){
        if(!unfinished)return "";
        if("class".equals(mode) || !classUrl.isEmpty())return "class".equals(next) && classUrl.equals(name)?"":over?"End your ride first.":"Finish your class first.";
        return "game".equals(mode) && !("game".equals(next) && title.equals(name))?"Finish your game first.":"";
    }
}
