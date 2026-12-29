package app.homegym.bike;

import java.util.List;
import java.util.Map;

/** Recovery rules use the bike's boot identity and monotonic clock; wall-clock changes never add workout time. */
final class RideRecovery {
    static final long MAX_RESUME_GAP_MS=120000;
    private RideRecovery(){}

    static boolean resumeIfRecent(RideEngine engine,boolean wasActive,boolean manuallyPaused,
                                  int savedBoot,long savedAt,int currentBoot,long now){
        if(engine.active || !wasActive || manuallyPaused || savedBoot<0 || currentBoot!=savedBoot || savedAt<0 || now<savedAt)return false;
        long gap=now-savedAt;
        if(gap>MAX_RESUME_GAP_MS || engine.durationMs>Long.MAX_VALUE-gap)return false;
        // The session clock kept running during the interruption. Output and heart totals only include observed readings.
        engine.durationMs+=gap;engine.resume(now);return true;
    }

    static boolean wasSaved(String session,String history){
        if(session==null || session.isEmpty() || history==null)return false;
        // An interrupted ride normally isn't in history. A generated ID can only be spelled
        // literally or with Unicode escapes, even when class URLs contain escaped slashes.
        // Never accept a substring as proof of a save: validate the entire document on any
        // possible match, including escaped or legacy IDs and malformed trailing records.
        if(RideId.plain(session) && !history.contains(session) && !history.contains("\\u"))return false;
        try{
            Object decoded=Json.parse(history);if(!(decoded instanceof List))return false;
            for(Object row:(List<?>)decoded)if(row instanceof Map && session.equals(((Map<?,?>)row).get("id")))return true;
        }catch(IllegalArgumentException ignored){/* Keep the recoverable checkpoint when history is unreadable. */}
        return false;
    }
}
