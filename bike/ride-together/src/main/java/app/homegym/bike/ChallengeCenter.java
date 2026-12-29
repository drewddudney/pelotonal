package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import org.json.*;
import java.lang.ref.WeakReference;
import java.time.YearMonth;
import java.util.*;

/**
 * The bike's side of the weekly challenges (CHALLENGES-DESIGN.md): it feeds ChallengeRules (pure, tested) with the saved
 * rides, and hands the answers to Home, the Challenges sheet, the monthly race (Prize.Bonus) and the iCloud Event writer.
 *
 * Only saved rides count. QA-simulated rides never do; labelled QA sample rides count only in the QA package (which never syncs).
 * Nothing here writes ride history or touches the motor.
 */
final class ChallengeCenter {
    private ChallengeCenter(){}
    /** Household prefs: challenge Event record names already in iCloud. */
    static final String EVENTS_DONE="challenge-events-done";
    private static volatile Snapshot cached;

    /** QA sample rides count only in the QA package. */
    static boolean samples(){return BuildFlags.QA;}

    /** Keep the bonus cache with the rides it scores. An older sync can finish after a new save. */
    static final class Snapshot implements Prize.Bonus {
        private final WeakReference<String> source;
        final List<ChallengeRules.Ride> rides;
        /** The two who race here, or nobody. Which weeks have challenges, and what they add to, is up to the race. */
        final List<String> pair = Household.profiles().pair(Household.race());
        final Race race = Household.race();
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
            if(pair.size()!=2)return Collections.emptyMap();
            String key = month + "@" + (now / 60000);
            synchronized (bonuses) {
                Map<String, Long> hit = bonuses.get(key);
                if (hit != null) return hit;
            }
            Map<String, Long> result = ChallengeRules.bonus(rides, pair, month, now, race, samples());
            synchronized (bonuses) {
                if (bonuses.size() >= 64) bonuses.clear();
                bonuses.put(key, result);
            }
            return result;
        }
    }

    static Snapshot snapshot(String saved) {
        Snapshot current = cached;
        if (current != null && current.source.get() == saved && current.race == Household.race()
                && current.pair.equals(Household.profiles().pair(current.race))) return current;
        Snapshot result = new Snapshot(saved);
        cached = result;
        return result;
    }

    private static Snapshot snapshot(Context c) {
        return snapshot(c.getSharedPreferences("household", Context.MODE_PRIVATE).getString("history", "[]"));
    }

    static List<ChallengeRules.Ride> rides(Context c) {
        return snapshot(c).rides;
    }

    /** One saved ride, whatever its mode (old "game" rides too); null for a QA-simulated one (never counts, in any build). */
    static ChallengeRules.Ride ride(JSONObject r){
        if(r.optBoolean("qa_simulated",false) || r.optString("title").startsWith("QA simulated"))return null;
        boolean sample=r.optBoolean("qa_sample",false) || r.optString("title").startsWith("QA sample");
        long[] zones=null;JSONArray z=r.optJSONArray("zone_ms");
        if(z!=null && z.length()==5){zones=new long[5];for(int k=0;k<5;k++)zones[k]=z.optLong(k,-1);}
        String id=r.optString("id");
        return new ChallengeRules.Ride(id,r.optString("rider"),r.optString("mode","free"),r.optLong("duration_ms"),(long)r.optDouble("measured_ms",0),
            r.optDouble("distance_m",0),r.optLong("completed_at_ms",0),zones,sample);
    }

    static ChallengeRules.Result current(Context c,long now){Snapshot s=snapshot(c);return ChallengeRules.current(s.rides,s.pair,now,s.race,samples());}
    static List<ChallengeRules.Result> past(Context c,long now,int max){
        Snapshot s=snapshot(c);return ChallengeRules.past(s.rides,s.pair,now,max,s.race,samples());
    }

    /** The monthly race's challenge bonus (Prize.Bonus): hundredths of a mile per rider, as earned by `now`. */
    static Prize.Bonus bonus(Context c) {
        return snapshot(c);
    }
    /** This month's bonus per rider, hundredths of a mile. */
    static Map<String,Long> monthBonus(Context c,long now){return bonus(c).hundredths(HomeTime.month(now),now);}

    // ---------------------------------------------------------------- iCloud: Event records (kind "challenge")

    /** Challenge notifications due now (this week's and last week's), as Event records for CloudSync to create. */
    static List<EventRules.Event> events(Context c,Snapshot snapshot,long now,long since){
        if(BuildFlags.QA || snapshot.pair.isEmpty() || !Household.own().containsAll(snapshot.pair))return Collections.emptyList();
        SharedPreferences prefs=c.getSharedPreferences("household",Context.MODE_PRIVATE);
        Set<String> done=strings(prefs.getString(EVENTS_DONE,"[]"));
        List<ChallengeRules.Ride> rides=snapshot.rides;java.time.LocalDate monday=ChallengeRules.mondayOf(now);
        ArrayList<ChallengeRules.Note> notes=new ArrayList<>();
        notes.addAll(ChallengeRules.notes(monday.minusWeeks(1),rides,snapshot.pair,now,snapshot.race,false));
        notes.addAll(ChallengeRules.notes(monday,rides,snapshot.pair,now,snapshot.race,false));
        ArrayList<EventRules.Event> out=new ArrayList<>();
        for(ChallengeRules.Note n:ChallengeRules.due(notes,now,since,done))
            out.add(new EventRules.Event(n.recordName,ChallengeRules.EVENT_KIND,n.rider,n.title,n.body,n.at,n.rideId));
        return out;
    }
    /** After a sync: remember which challenge events now exist (keeps the newest 200 names). */
    static void posted(Context c,Set<String> created){
        if(created.isEmpty())return;
        SharedPreferences prefs=c.getSharedPreferences("household",Context.MODE_PRIVATE);
        ArrayList<String> list=new ArrayList<>(strings(prefs.getString(EVENTS_DONE,"[]")));boolean changed=false;
        for(String n:created)if(n.startsWith("event-challenge-") && !list.contains(n)){list.add(n);changed=true;}
        while(list.size()>200)list.remove(0);
        if(changed)prefs.edit().putString(EVENTS_DONE,new JSONArray(list).toString()).apply();
    }
    private static Set<String> strings(String json){
        LinkedHashSet<String> out=new LinkedHashSet<>();
        try{JSONArray a=new JSONArray(json);for(int i=0;i<a.length();i++)out.add(a.optString(i));}catch(JSONException ignored){}
        return out;
    }
}
