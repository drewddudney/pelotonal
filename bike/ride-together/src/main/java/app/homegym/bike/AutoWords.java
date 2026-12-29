package app.homegym.bike;

/**
 * Who has the resistance, and what Auto is doing about it, in the rider's words. The policy's own reasons
 * ({@link AutoResistance#why}) are written for the ride's log and never reach a screen: which part of the bike didn't answer is no
 * use to somebody who's pedalling, what to do is. Pure Java, so every sentence is tested.
 */
final class AutoWords {
    private AutoWords(){}
    /** Auto took over again by itself: said wherever Auto is shown, for as long as {@link RideService#autoJustResumed}. */
    static final String RESUMED="Auto resumed";
    static final String AGAIN="Auto stopped. Tap Auto to try again.";
    /** The one reason that isn't the bike's: another app was in front ({@link AutoSource.Sight}). What the log says, the page afterwards, and a note over that app. */
    static final String AWAY="Pelotonal away · Auto stopped",AWAY_SAID="Auto stopped while Pelotonal was away. Tap Auto to go on.",AWAY_NOW="Pelotonal · Auto stopped, the resistance stays where it is";
    /** Trying again is no use here: the app only speaks to a bike service it knows ({@link AutoResistance#CHECKED_VERSION}). */
    static final String UPDATED="Peloton updated this bike. Auto stays off until it’s checked again.";
    static final String UNREAD="No bike readings",NO_CUES="This class has no checked cues. Use the knob.",NO_TRACK="This game only reads the bike. Use the knob.";
    /** The rider's hand, Auto, the rider's hand after Auto (a turn of the knob), or Auto stopped by a fault. */
    enum Who {MANUAL, AUTO, KNOB, STOPPED}
    static Who who(AutoResistance p){
        return p==null?Who.MANUAL:p.enabled?Who.AUTO:"manual_override".equals(p.mode)?Who.KNOB:p.locked()?Who.STOPPED:Who.MANUAL;
    }
    private static boolean game(AutoResistance p){return "game".equals(p.profile);}
    private static boolean lesson(AutoResistance p){return "class".equals(p.profile);}
    /** Whether − and + mean something: Auto holds a level the rider chose, not a class's or a track's. */
    static boolean chosen(AutoResistance p){return p!=null && !game(p) && !lesson(p);}
    static String range(int lo,int hi){return lo==hi?Integer.toString(lo):lo+"–"+hi;}

    /**
     * One line under the dial. {@code reading} is the bike's resistance now (-1 without one) and {@code cadence} the rider's,
     * {@code goal} where Auto is heading (what the rider has just chosen with − and + counts at once), {@code resumed} whether Auto
     * has only just taken over again.
     */
    static String line(AutoResistance p,long rideMs,int reading,long cadence,int goal,boolean resumed){
        boolean slow=p!=null && p.why.startsWith("Holding · pedal") && cadence<50;
        switch(who(p)){
            case MANUAL:return "";
            case STOPPED:return p.why.startsWith("Peloton update")?UPDATED:p.why.equals(AWAY)?AWAY_SAID:AGAIN;
            case KNOB:
                if(game(p))return "You turned the knob. Auto picks up from here.";
                // Never a level above the rider's own limit: Auto wouldn't go on there. And nobody is sent where the knob already is: the class
                // has come to it, and Auto waits for a tap.
                int top=Math.min(p.hi,p.ceiling);
                if(lesson(p) && p.lo>=0 && p.lo<=top && (reading<p.lo || reading>top || p.comingBack()))return "You turned the knob. Turn it back to "+range(p.lo,top)+", or tap Auto.";
                if(!lesson(p) && reading>p.ceiling)return "You turned the knob. That’s above your limit of "+p.ceiling+".";
                return "hold".equals(p.profile)?"You turned the knob. Tap Auto to hold it here.":"You turned the knob. Tap Auto to go on.";
            default:
        }
        if("off".equals(p.mode))switch(p.why){
            case "Ride paused · no commands":return rideMs==0?"Auto starts with the ride":"Auto waits while the ride is paused";
            case "Pedal to resume Auto resistance":return "Auto goes on when you pedal";
            case "Above rider limit · turn the knob down":return "Above your limit of "+p.ceiling+". Turn the knob down.";
            case "Waiting for game target":return "Waiting for the track";
            case "Waiting for advancing class video":case "Waiting for playback target":return "Waiting for the class";
            case "Targets changed":break;
            default:return "Auto is waiting";
        }
        String back=resumed?"Auto is back · ":"";
        if(game(p) || lesson(p)){
            if(p.lo<0)return game(p)?"Waiting for the track":"Waiting for the class";
            String with=(game(p)?"With the track · ":"With the instructor · ")+range(p.lo,p.hi);
            if(p.why.startsWith("Warmup"))return with+" after 2:00";
            if(slow)return with+" at a steady 50 rpm";
            return back+with+(p.ceiling<p.hi?" · your limit "+p.ceiling:"");
        }
        if(goal<0)return "Auto is waiting";
        if("intervals".equals(p.profile)){
            if(rideMs<120000)return back+"First push after 2:00 · "+Math.min(p.ceiling,p.work);
            String left=RideText.time(120000-(rideMs-120000)%120000);
            if(slow && (reading<0?p.pushing(rideMs):reading<goal))return "Goes up to "+goal+" at a steady 50 rpm";
            return back+(p.pushing(rideMs)?"Push":"Easy")+" · "+goal+" for "+left;
        }
        if(reading>=0 && reading<goal){
            if(rideMs<120000)return "Goes up to "+goal+" after 2:00";
            if(slow)return "Goes up to "+goal+" at a steady 50 rpm";
        }
        return back+(reading<0 || reading==goal?"Holding "+goal:"Going to "+goal)+(goal==p.ceiling?" · your limit":"");
    }
    /** The one or two words in the small dial's opening; "" while there's nothing to say beyond what the dial shows. */
    static String foot(AutoResistance p,int reading,long cadence,int goal,boolean resumed){
        switch(who(p)){
            case KNOB:return "Knob";
            case STOPPED:return "Stopped";
            case MANUAL:return "";
            default:
        }
        if("off".equals(p.mode) && !"Targets changed".equals(p.why))return tooHigh(p)?"Too high":"Waiting";
        if(p.why.startsWith("Warmup"))return "After 2:00";
        if(p.why.startsWith("Holding · pedal") && cadence<50)return "50+ rpm";
        if(resumed)return "Resumed";
        return chosen(p) && goal>=0 && reading>=0 && goal!=reading?"To "+goal:"";
    }
    /** Auto is on, but the resistance stands above the rider's own limit: it waits for the knob. */
    private static boolean tooHigh(AutoResistance p){return "off".equals(p.mode) && p.why.startsWith("Above rider limit");}
    /** The same in two or three words, for the ride menu and what floats over a page. */
    static String brief(AutoResistance p,int goal){
        switch(who(p)){
            case AUTO:return tooHigh(p)?"Too high":!chosen(p)?p.lo<0?"Auto · waiting":"Auto · "+range(p.lo,p.hi):goal<0?"Auto":"Auto · "+goal;
            case KNOB:return "Manual · knob";
            case STOPPED:return "Auto stopped";
            default:return "Manual";
        }
    }
}
