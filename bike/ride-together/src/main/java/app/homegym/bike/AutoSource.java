package app.homegym.bike;

/**
 * What Auto follows: the track of a game, the cues of a downloaded class, or the rider (a level they hold, or their intervals). A
 * game or a class counts only while it's really there: once the game has ended, the class is over or its video plays on in the box,
 * Auto is the rider's own again in the same ride. Auto goes off together with what it followed, and never turns into something the
 * rider didn't switch it on for; only a track takes along the Auto that was on before the game. Pure Java, so every change is tested.
 */
enum AutoSource {
    OWN, LESSON, TRACK,
    /** A game that only reads the bike (a game without a track): the knob is the rider's. */
    NONE;
    /**
     * {@code ride} is what the ride is recorded as, {@code screen} what a ride started on the screen in front would be
     * ({@link RideService#armedMode}); {@code track}: a game with a track is running, {@code lesson}: a class's player is attached
     * and the class isn't over.
     */
    static AutoSource of(String ride,String screen,boolean track,boolean lesson){
        boolean playing="game".equals(screen);
        if(track && (playing || "game".equals(ride)))return TRACK;
        return playing?NONE:lesson?LESSON:OWN;
    }
    /** Whether an Auto that's on goes on when {@code next} is what it follows. */
    boolean carries(AutoSource next){return next==this || this==OWN && next==TRACK;}
    /**
     * Brings the policy in line when Auto follows {@code next} from here on. What it followed is gone: Auto goes off, unless it was the
     * rider's own and a track takes it along. A knob turn ends with what it was made in, whatever comes next: the rider was told to tap
     * Auto, so nothing brings it back by itself. A fault stays until somebody taps Auto or Manual.
     */
    void handOver(AutoResistance p,AutoSource next){
        if(next!=this && AutoWords.who(p)==AutoWords.Who.KNOB || next==NONE && this!=NONE)p.manual();
        else if(!carries(next))p.stopSource("Activity changed · Auto stopped");
        p.profile=next.program(p.profile);
    }
    /**
     * Auto needs one of Pelotonal's screens in front, because only they have a Manual. Another app may cover everything, and Android lets some
     * of them hide what floats over them without a word; and a dark screen shows nothing at all.
     */
    static final class Sight {
        /** Between two of Pelotonal's own screens there's none in front for a moment, on the bike for a second or so. */
        static final long AWAY_MS=3000;
        private long away=-1;
        /** Nobody has been able to see a Manual for that long: Auto ends now, and so does the knob's promise that it comes back. */
        boolean lost(boolean front,AutoWords.Who who,long now){
            if(front){away=-1;return false;}
            if(away<0)away=now;
            return now-away>=AWAY_MS && (who==AutoWords.Who.AUTO || who==AutoWords.Who.KNOB);
        }
    }
    /** The policy's program for it; {@code now} is the one it has, kept while it's one of the rider's. */
    String program(String now){return this==TRACK?"game":this==LESSON?"class":"intervals".equals(now)?"intervals":"hold";}
}
