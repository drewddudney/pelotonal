package app.homegym.bike;

/** When the shell ({@link MainActivity}) makes the page in front anew by itself, and which second tap it doesn't hear. Pure Java, unit-tested. */
final class ShellRules {
    private ShellRules(){}
    /** How the ride is: there is none, it goes on, it's paused. */
    static final int NONE=0, GOING=1, PAUSED=2;
    static int ride(boolean active,long rideMs){return active?GOING:rideMs>0?PAUSED:NONE;}
    /** Home and Watch are other pages with a ride than without one. A pause only changes words and marks on them, and those follow by themselves. */
    static boolean turned(int before,int now){return (before==NONE)!=(now==NONE);}
    /** Newer calories open the Board again, during a ride too: it's about nothing else. Home only before one; the riding page counts along by itself. */
    static boolean showsCalories(MainActivity.Screen page,boolean riding){return page==MainActivity.Screen.BOARD || page==MainActivity.Screen.HOME && !riding;}

    /** Two taps at once open one screen, not one on top of the other. */
    static final class Once {
        static final long MS=1000;
        private String last="";private long at;
        /** Whether a screen of this kind may open now: not within a second of the one before. */
        boolean may(String kind,long now){
            if(kind.equals(last) && now-at<MS)return false;
            last=kind;at=now;return true;
        }
    }
}
