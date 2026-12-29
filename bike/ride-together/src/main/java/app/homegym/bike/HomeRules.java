package app.homegym.bike;

import java.util.*;

/**
 * Ride Together as the bike's home screen, the parts that are plain Java (unit-tested): what Other apps lists, and when waking
 * the bike brings Ride Together back over Peloton's activation screen. WakeWatcher and BikeHome do the Android side.
 */
final class HomeRules {
    private HomeRules(){}
    /** Peloton's own app opens its activation screen as the screen comes on; coming back once that has settled keeps us on top. */
    static final long WAKE_DELAY_MS=2500;

    /** One wake of the screen. The come-back is weighed once and never retried; a touch elsewhere since the wake calls it off. */
    static final class Wake {
        private boolean begun,touched;
        /** The screen came on. Behind a locked keyguard it waits for USER_PRESENT. True when this wake's countdown starts now. */
        boolean screenOn(boolean locked){return !locked && begin();}
        /** The keyguard went away (Android also sends this on wake when there's no lock screen). */
        boolean userPresent(){return begin();}
        private boolean begin(){if(begun)return false;begun=true;touched=false;return true;}
        /** Someone touched another app, or pressed Home or Recents. Outside a wake it means nothing. */
        void touched(){if(begun)touched=true;}
        boolean touchedSinceWake(){return touched;}
        /** The screen went off: the next screen-on is a new wake. */
        void screenOff(){begun=false;touched=false;}
    }
    /** Why Ride Together stays where it is this wake, or null to bring it back. Asked once, when the countdown ends. */
    static String skip(boolean enabled,boolean allowed,boolean inFront,boolean touched){
        if(!enabled)return "the wake setting is off";
        if(!allowed)return "Display over other apps isn't allowed";
        if(inFront)return "Pelotonal is already in front";
        if(touched)return "someone is using another app";
        return null;
    }

    /** An app Other apps opens: a launcher entry, or a home screen such as Lawnchair or Peloton's. */
    static final class App {
        final String pkg,cls,label;
        App(String pkg,String cls,String label){this.pkg=pkg;this.cls=cls;this.label=label==null || label.trim().isEmpty()?pkg:label.trim();}
    }
    /**
     * Every launcher app plus the home screens of packages with no launcher entry, without Ride Together, sorted by name.
     * A package with both is listed once (Lawnchair); Settings' FallbackHome (the boot placeholder) never shows.
     */
    static List<App> apps(List<App> launchers,List<App> homes,String self){
        HashSet<String> launcherPackages=new HashSet<>();LinkedHashMap<String,App> out=new LinkedHashMap<>();
        for(App a:launchers)if(!a.pkg.equals(self)){launcherPackages.add(a.pkg);out.putIfAbsent(a.pkg+"/"+a.cls,a);}
        for(App h:homes)if(!h.pkg.equals(self) && !launcherPackages.contains(h.pkg))out.putIfAbsent(h.pkg+"/"+h.cls,h);
        ArrayList<App> list=new ArrayList<>(out.values());
        list.sort((x,y)->{int c=x.label.compareToIgnoreCase(y.label);return c!=0?c:(x.pkg+"/"+x.cls).compareTo(y.pkg+"/"+y.cls);});
        return list;
    }
}
