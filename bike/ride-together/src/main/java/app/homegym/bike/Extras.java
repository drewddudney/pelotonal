package app.homegym.bike;

import android.content.Context;
import android.view.View;
import android.widget.FrameLayout;
import java.io.*;
import java.net.Socket;
import java.util.Map;

/**
 * What a build may bring along beside the app itself: games, a library of classes, pictures and marks. The app asks here and
 * carries on without: {@link #NONE} is the app as it's published. Which one a build has is decided in build.gradle.kts.
 */
interface Extras {
    Extras NONE=new Extras(){};

    // ---------------------------------------------------------------- Start
    /** The process has started; the web engine has started. */
    default void started(Context c){}
    default void web(Context c,org.mozilla.geckoview.GeckoRuntime runtime){}
    /** Sites (with their subdomains) that never open in the bike's web screens. */
    default String[] closedSites(){return new String[0];}

    // ---------------------------------------------------------------- Pages
    /** The page of games, and whether there is one. */
    default boolean games(){return false;}
    default View gamesPage(MainActivity a){return new View(a);}
    /** The page of classes, and whether this bike has (or can have) a library of them. */
    default boolean classes(Context c){return false;}
    default View classesPage(MainActivity a){return new View(a);}
    /** Somebody sent the bike the address and the code of a class library. */
    default void library(MainActivity a,String address,String code){}
    /** A phone as the bike's keyboard: what opens it, or null. */
    default Runnable phoneKeyboard(MainActivity a){return null;}
    /** QA builds: a class in its player, without a library. */
    default Runnable classPreview(MainActivity a){return null;}
    /** QA builds: an intent for a screen of the extras' own; true when it was one. */
    default boolean preview(android.app.Activity from,android.content.Intent intent){return false;}
    /** Whether an activity is a player of classes, or a game. */
    default boolean player(String activity){return false;}
    default boolean game(String activity){return false;}

    // ---------------------------------------------------------------- Games
    /** What the games need of the ride service, or null. */
    default GameHost host(RideService ride){return null;}
    /** The game that's open, by name, or null. */
    default String openGame(){return null;}
    default Map<String,Object> performance(){return null;}
    /** What could be dropped to make room on the bike, in words, or "". */
    default String roomTip(){return "";}
    /** The paired Mac asks for {@code path}: the one method it takes, or null when it's nothing of the extras'. */
    default String method(String path,String asked){return null;}
    default void answer(UpdateLink link,UpdateRules.Request r,Socket s,UpdateLink.Timed timed,InputStream in,OutputStream out,byte[] from)throws IOException{}
    /** What the extras add to the bike's status for the paired Mac. */
    default void status(Context c,Map<String,Object> status){}

    // ---------------------------------------------------------------- Pictures, marks and speed
    /** A picture for this scene, or 0: the app draws one ({@link Scenery}). */
    default int picture(Scene scene){return 0;}
    /** Puts a service's own mark in the middle of its tile; false: the app writes its name. */
    default boolean mark(Ui u,FrameLayout tile,String service,float scale){return false;}
    /** Speed on the road for this power. */
    default double milesPerHour(double watts){return RoadSpeed.mph(watts);}
}
