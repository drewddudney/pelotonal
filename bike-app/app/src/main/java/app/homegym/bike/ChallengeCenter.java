package app.homegym.bike;

import android.content.Context;
import org.json.*;
import java.lang.ref.WeakReference;
import java.time.YearMonth;
import java.util.*;

/**
 * Feeds the weekly challenges (ChallengeRules) with the saved rides, and hands the answers to Home, the Challenges sheet and the
 * monthly race. Only saved rides count, and simulated ones never do. Nothing here writes ride history or touches the motor.
 */
final class ChallengeCenter {
    private ChallengeCenter(){}
    private static volatile Snapshot cached;

    /** Keep the bonus cache with the rides it scores. */
    static final class Snapshot implements Prize.Bonus {
        private final WeakReference<String> source;
        final List<ChallengeRules.Ride> rides;
        final List<String> pair = Household.pair();
        private final Map<String, Map<String, Long>> bonuses = new HashMap<>();

        private Snapshot(String saved) {
            source = new WeakReference<>(saved);
            JSONArray rows = Household.shared(saved);
            List<ChallengeRules.Ride> result = new ArrayList<>(rows.length());
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.optJSONObject(i);
                if (row == null) continue;
                ChallengeRules.Ride item = ride(row);
                if (item != null) result.add(item);
            }
            rides = Collections.unmodifiableList(result);
        }

        @Override public Map<String, Long> hundredths(YearMonth month, long now) {
            if (pair.size() != 2) return Collections.emptyMap();
            String key = month + "@" + (now / 60000) + HomeTime.zone();
            synchronized (bonuses) {
                Map<String, Long> hit = bonuses.get(key);
                if (hit != null) return hit;
            }
            Map<String, Long> result = ChallengeRules.bonus(rides, pair, month, now);
            synchronized (bonuses) {
                if (bonuses.size() >= 64) bonuses.clear();
                bonuses.put(key, result);
            }
            return result;
        }
    }

    static Snapshot snapshot(String saved) {
        Snapshot current = cached;
        if (current != null && current.source.get() == saved && current.pair.equals(Household.pair())) return current;
        Snapshot result = new Snapshot(saved);
        cached = result;
        return result;
    }

    private static Snapshot snapshot(Context c) {
        return snapshot(c.getSharedPreferences("household", Context.MODE_PRIVATE).getString("history", "[]"));
    }

    /** One saved ride, whatever its mode; null for a simulated one. */
    static ChallengeRules.Ride ride(JSONObject r){
        if(r.optBoolean("simulated",false))return null;
        return new ChallengeRules.Ride(r.optString("id"),r.optString("rider"),r.optLong("duration_ms"),(long)r.optDouble("measured_ms",0),
            r.optDouble("distance_m",0),r.optLong("completed_at_ms",0),Household.zoneMs(r));
    }

    static ChallengeRules.Result current(Context c,long now){return ChallengeRules.current(snapshot(c).rides,Household.pair(),now);}
    static List<ChallengeRules.Result> past(Context c,long now,int max){return ChallengeRules.past(snapshot(c).rides,Household.pair(),now,max);}

    /** The monthly race's challenge bonus: hundredths of a point per rider, as earned by `now`. */
    static Prize.Bonus bonus(Context c) { return snapshot(c); }
    static Map<String,Long> monthBonus(Context c,long now){return bonus(c).hundredths(HomeTime.month(now),now);}
}
