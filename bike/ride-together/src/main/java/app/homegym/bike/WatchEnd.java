package app.homegym.bike;

/**
 * Whether the rider's Apple Watch has just ended the ride. RideService counts the rides it saved and threw away for the watch, and those it
 * couldn't write; every full-screen page keeps where the counts stood when it connected, so that it hears of each once and never of an old one.
 */
final class WatchEnd {
    static final String FAILED="Ride not ended. It’s still paused.";
    private int saved,discarded,failed;
    /** The counts as the screen connects: what happened before that is not its business. */
    void from(int savedNow,int discardedNow,int failedNow){saved=savedNow;discarded=discardedNow;failed=failedNow;}
    /** What to say about a ride the watch has ended since the last look, or couldn't end; null when there's nothing new. */
    String news(int savedNow,int discardedNow,int failedNow){
        boolean kept=savedNow!=saved,gone=discardedNow!=discarded,stuck=failedNow!=failed;from(savedNow,discardedNow,failedNow);
        return kept?"Ride saved from the watch":gone?"Ride discarded from the watch":stuck?FAILED:null;
    }
}
