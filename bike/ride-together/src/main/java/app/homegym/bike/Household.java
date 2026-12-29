package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import org.json.*;
import java.util.*;

/** This bike's storage. Keys are unchanged since 0.2.0 so history, favorites, goals and resume points carry over. */
final class Household {
    private static final String ROSTER = "rider-profiles-v1";
    /** What the month goes by now, as versions before the race had months read it. */
    private static final String COUNTS = "race-counts", CHALLENGES = "race-challenges";
    /** The race with all its rules (Race.encode), once somebody on this bike or the home's server has set one. */
    private static final String RACE = "race-months";
    /** The time zone the home's server named last. It stays when the bike is taken off that server. */
    private static final String ZONE = "home-time-zone";
    private static volatile HomeSeed seed = HomeSeed.NONE;
    private static volatile RiderProfiles profiles = RiderProfiles.empty();
    private static volatile Race race = Race.OFF;

    // Run before receivers, the ride service and CloudSync. A new bike starts without a rider.
    static void initialize(Context app) { initialize(app.getSharedPreferences("household", Context.MODE_PRIVATE), HomeSeed.load(app)); }
    static void initialize(SharedPreferences p, HomeSeed of) {
        seed = of;
        profiles = RiderProfiles.empty();
        HomeTime.use(savedZone(p));
        roster(p);
        race = savedRace(p);
    }

    // A home's own bike from before it had profiles gets its riders in place. No ride, journal, photo or per-rider key is rewritten.
    private static void roster(SharedPreferences p) {
        String saved = p.getString(ROSTER, null);
        if (saved != null) {
            try {
                profiles = RiderProfiles.decode(saved);
                return;
            } catch (RuntimeException invalid) {
                android.util.Log.w("RideProfiles", "Unreadable roster. Recovering the last saved profiles.");
                try {
                    profiles = RiderProfiles.decode(p.getString(ROSTER + "-backup", ""));
                    return;
                } catch (RuntimeException missing) {
                    // Preserve the bad value for recovery instead of replacing it on launch.
                }
            }
        }
        boolean existing = !seed.riders.isEmpty() && (seed.ids().contains(p.getString("rider", "")) ||
                (saved == null && (p.contains("history") || p.contains("checkpoint") || p.contains("settings-updated-at"))));
        if (saved != null) {
            profiles = existing ? seed.profiles() : RiderProfiles.empty();
            return;
        }
        if (existing) restoreOriginal(p);
        else p.edit().putString(ROSTER, profiles.encode()).apply();
    }

    /** "gym-zone" is where the first public app kept it. */
    private static String savedZone(SharedPreferences p) { return p.getString(ZONE, p.getString("gym-zone", seed.timeZone)); }

    private static Race savedRace(SharedPreferences p) {
        String saved = p.getString(RACE, null);
        if (saved != null) return Race.decode(saved);
        if (own().isEmpty()) return Race.of(p.getString(COUNTS, null), p.getBoolean(CHALLENGES, false));
        // The home's iPhones can have agreed on another first month than its seed.
        try { return seed.race.startingIn(java.time.YearMonth.parse(p.getString(PRIZE_START, ""))); }
        catch (RuntimeException unset) { return seed.race; }
    }

    /** The riders of the home this build belongs to, on a bike that has none yet. */
    static void restoreOriginal(Context app) { restoreOriginal(app.getSharedPreferences("household", Context.MODE_PRIVATE)); }
    private static void restoreOriginal(SharedPreferences p) {
        if (!profiles.all.isEmpty() || seed.riders.isEmpty()) return;
        SharedPreferences.Editor migration = p.edit();
        profiles = seed.profiles();
        for (HomeSeed.Rider rider : seed.riders) {
            if (rider.maxResistance > 0 && !p.contains("resistance-ceiling:" + rider.id)) migration.putInt("resistance-ceiling:" + rider.id, rider.maxResistance);
            if (!rider.fund.isEmpty() && !p.contains("fund-name:" + rider.id)) migration.putString("fund-name:" + rider.id, rider.fund);
        }
        migration.putString(ROSTER, profiles.encode()).putString(ROSTER + "-backup", profiles.encode()).apply();
        race = savedRace(p);
    }

    static HomeSeed seed() { return seed; }
    static RiderProfiles profiles() { return profiles; }
    static List<String> riders() { return profiles.active; }
    /** The riders this build's own home has in its iCloud; nobody in a build without a home of its own. */
    static List<String> own() {
        if (seed.riders.isEmpty()) return Collections.emptyList();
        List<String> own = seed.ids();
        own.retainAll(profiles.all.keySet());
        return own;
    }
    static Race race() { return race; }
    /** The rule of this month. */
    static Race.Rule rule() { return race.at(System.currentTimeMillis()); }
    static List<String> racers() { return profiles.racers(race); }
    static boolean racing(String rider) { return profiles.racing(race, rider, System.currentTimeMillis()); }
    static Leaderboard.Metric raceMetric(String rider, long at) { return profiles.raceMetric(race, rider, at); }
    static boolean earnsPoints(String rider, long at) { return profiles.earnsPoints(race, rider, at); }
    static boolean board(String rider) { return profiles.board(race, rider, System.currentTimeMillis()); }
    /** Whose months this rider sees: with a Board everybody's on it, otherwise only their own. */
    static List<String> boardFor(String rider) {
        return !board(rider) ? Collections.singletonList(rider) : race.guests ? profiles.active : racers();
    }
    /** The two of this week's challenges, or nobody. */
    static List<String> pair() {
        return race.challenges(ChallengeRules.mondayOf(System.currentTimeMillis())) ? profiles.pair(race) : Collections.emptyList();
    }
    static boolean syncs(String id) { return own().contains(id); }
    static String current(SharedPreferences prefs) { return profiles.current(prefs.getString("rider", "")); }

    /** Profile edits happen on the main thread. Save before offering a new key to the ride service. */
    boolean saveProfiles(RiderProfiles next) {
        return saveProfiles(next, prefs.edit());
    }
    boolean saveProfiles(RiderProfiles next, SharedPreferences.Editor changes) { return save(next, null, changes); }
    boolean setRace(Race next) { return save(profiles, next, prefs.edit()); }
    /** The riders and their race together, so that neither is ever read without the other. Without {@code rules} the race stays. */
    boolean save(RiderProfiles next, Race rules, SharedPreferences.Editor changes) {
        String encoded = next.encode();
        if (rules != null) {
            Race.Rule now = rules.at(System.currentTimeMillis());
            changes.putString(RACE, rules.encode());
            if (now.on()) changes.putString(COUNTS, Race.key(now.counts)).putBoolean(CHALLENGES, now.challenges);
            else changes.remove(COUNTS).remove(CHALLENGES);
        }
        if (!changes.putString(ROSTER, encoded).putString(ROSTER + "-backup", encoded).commit()) return false;
        profiles = next;
        race = rules != null ? rules : savedRace(prefs);
        return true;
    }
    static void readRace(SharedPreferences prefs) { race = savedRace(prefs); }
    /** The home's time zone as its server names it. */
    boolean setZone(String id) {
        if (HomeTime.parse(id) == null || id.equals(savedZone(prefs))) return false;
        prefs.edit().putString(ZONE, id).apply();
        HomeTime.use(id);
        return true;
    }
    /** Guards read-modify-write of the saved ride list (ride service, deletion and iCloud sync). */
    static final Object LOCK=new Object();
    final SharedPreferences prefs;
    Household(SharedPreferences prefs){this.prefs=prefs;}

    boolean favorite(String rider,String url){return prefs.getBoolean("favorite:"+rider+":"+url,false);}
    void setFavorite(String rider,String url,boolean value){
        if(value)prefs.edit().putBoolean("favorite:"+rider+":"+url,true).apply();else prefs.edit().remove("favorite:"+rider+":"+url).apply();
    }
    long goalMinutes(String rider){return prefs.getLong("weekly-goal:"+rider,0);}
    void setGoal(String rider,long minutes){settings(rider).putLong("weekly-goal:"+rider,minutes).apply();}
    void removeGoal(String rider){settings(rider).remove("weekly-goal:"+rider).apply();}
    /** What a rider saves for, where the race has a prize, and how much it costs (0 without a goal). */
    String fundName(String rider){return prefs.getString("fund-name:"+rider,"Savings");}
    long fundTarget(String rider){return prefs.getLong("fund-target:"+rider,0);}
    private SharedPreferences.Editor settings(String rider){
        SharedPreferences.Editor edit = prefs.edit();
        if (syncs(rider)) edit.putLong("settings-updated-at", System.currentTimeMillis());
        return edit;
    }
    void removeFund(String rider){settings(rider).remove("fund-name:"+rider).remove("fund-target:"+rider).apply();}
    void setFund(String rider,String name,long target){
        settings(rider).putString("fund-name:"+rider,name).putLong("fund-target:"+rider,Math.max(0,target)).apply();
    }
    /** Watch mode minimums for one rider (0 = not required) and the grace period before a show pauses. */
    int watchMinRpm(String rider){return prefs.getInt("watch-min-rpm:"+rider,70);}
    int watchMinWatts(String rider){return prefs.getInt("watch-min-watts:"+rider,0);}
    /** "watch-delay:" is where the first public app kept it. */
    int watchGrace(String rider){return prefs.getInt("watch-grace:"+rider,prefs.getInt("watch-delay:"+rider,5));}
    /** Upper limit for guarded Auto resistance, per rider. */
    int resistanceCeiling(String rider){return Math.max(1,Math.min(100,prefs.getInt("resistance-ceiling:"+rider,55)));}
    void setResistanceCeiling(String rider,int value){prefs.edit().putInt("resistance-ceiling:"+rider,Math.max(1,Math.min(100,value))).apply();}
    /** The two levels of this rider's last intervals. */
    int easyResistance(String rider){return prefs.getInt("resistance-easy:"+rider,35);}
    int pushResistance(String rider){return prefs.getInt("resistance-push:"+rider,45);}
    void setIntervalResistance(String rider,int easy,int push){prefs.edit().putInt("resistance-easy:"+rider,easy).putInt("resistance-push:"+rider,push).apply();}
    /** A game's endless mode: this rider's offline races never finish (off unless they turn it on). */
    boolean kartEndless(String rider){return prefs.getBoolean("kart-endless:"+rider,false);}
    void setKartEndless(String rider,boolean on){prefs.edit().putBoolean("kart-endless:"+rider,on).apply();}
    boolean autoStart(){return prefs.getBoolean("auto-start",true);}
    void setAutoStart(boolean on){prefs.edit().putBoolean("auto-start",on).apply();}
    /** Whether Auto-Pause holds the Mini Player too, below this rider's Watch minimum: the switch in its sheet, on unless they turn it off. */
    boolean boxGate(String rider){return prefs.getBoolean("box-gate:"+rider,true);}
    void setBoxGate(String rider,boolean on){prefs.edit().putBoolean("box-gate:"+rider,on).apply();}
    boolean wakeOpen(){return prefs.getBoolean("wake-open",true);}
    void setWakeOpen(boolean on){prefs.edit().putBoolean("wake-open",on).apply();}
    /** The Apple Watch link: The app broadcasts as "RideTogether" whenever it runs (on by default; RideService). This bike only. */
    boolean watchLink(){return prefs.getBoolean("watch-link",true);}
    void setWatchLink(boolean on){prefs.edit().putBoolean("watch-link",on).apply();}
    /**
     * The max heart rate the rider's own Apple Watch sends (Ride Companion: 220 minus their age, from Apple Health); 0 until
     * one arrives. Kept on this bike only: the watch sends it again on every connection.
     */
    int healthMaxHeart(String rider){return prefs.getInt("health-max-heart:"+rider,0);}
    void setHealthMaxHeart(String rider,int bpm){prefs.edit().putInt("health-max-heart:"+rider,Effort.validMax(bpm)?bpm:0).apply();}
    /**
     * The max heart rate a rider typed, for somebody without a watch; 0 without one. Not for the riders of the build's own home: their
     * race goes by zones, so only Apple Health sets those. "max-heart:" is where the first public app kept it; a build with a household of
     * its own ignores what an old version left there.
     */
    int typedMaxHeart(String rider){int typed=syncs(rider)?0:prefs.getInt("typed-max-heart:"+rider,seed.riders.isEmpty()?prefs.getInt("max-heart:"+rider,0):0);return Effort.validMax(typed)?typed:0;}
    void setTypedMaxHeart(String rider,int bpm){
        prefs.edit().putInt("typed-max-heart:"+rider,Effort.validMax(bpm)?bpm:0).apply();
    }
    /** Whether this rider may type one: a watch that sends theirs goes first. */
    boolean typesMaxHeart(String rider){return !syncs(rider) && !Effort.validMax(healthMaxHeart(rider));}
    /** The max heart rate the zones use: the watch's, or else the one the rider typed; 0 for no zones. */
    int zoneMaxHeart(String rider){int health=healthMaxHeart(rider);return Effort.validMax(health)?health:typedMaxHeart(rider);}
    /** The rider's Bluetooth heart-rate strap, remembered after they pick it once. */
    String strapAddress(String rider){return prefs.getString("hr-strap:"+rider,"");}
    String strapName(String rider){return prefs.getString("hr-strap-name:"+rider,"");}
    void setStrap(String rider,String address,String name){
        if(address==null || address.isEmpty())prefs.edit().remove("hr-strap:"+rider).remove("hr-strap-name:"+rider).apply();
        else prefs.edit().putString("hr-strap:"+rider,address).putString("hr-strap-name:"+rider,name==null || name.isEmpty()?"Heart rate strap":name).apply();
    }
    void setWatch(String rider,int rpm,int watts,int grace){
        prefs.edit().putInt("watch-min-rpm:"+rider,Math.max(0,Math.min(200,rpm))).putInt("watch-min-watts:"+rider,Math.max(0,Math.min(1000,watts)))
            .putInt("watch-grace:"+rider,Math.max(0,Math.min(30,grace))).apply();
    }
    /** The first month of the race as the home's iPhones have it in iCloud (CloudSync). */
    static final String PRIZE_START="prize-start";
    /** Saved text of the shared calorie totals (CalorieRace.encode), written by CloudSync and HomeServer. */
    static final String CALORIES="race-calories";
    /** The calories the iPhones have shared; null where no month of the race goes by them. */
    CalorieRace calorieRace(){return race.moves()?CalorieRace.decode(prefs.getString(CALORIES,""),race):null;}
    /** Whether this rider can win something this month. */
    boolean prizeOn(String rider,long now){return profiles.racing(race,rider,now) && race.at(now).dollars>0;}
    Set<String> tombstones(){
        HashSet<String> out=new HashSet<>();
        try{JSONArray a=new JSONArray(prefs.getString("sync-tombstones","[]"));for(int i=0;i<a.length();i++)out.add(a.getString(i));}catch(JSONException ignored){}
        return out;
    }
    /** Where the first public app kept the deletions it hadn't sent to this home yet, as "person:ride". */
    private static String owed(String home){return "gym-deleted:"+home;}
    Set<String> owedDeletions(String home){return prefs.getStringSet(owed(home),Collections.emptySet());}
    /** They're in the outbox now. The rides stay deleted here, whatever the server still tells of them. */
    boolean tookDeletions(String home,Set<String> rides){
        synchronized(LOCK){
            Set<String> dead=tombstones();dead.addAll(rides);
            return prefs.edit().putString("sync-tombstones",new JSONArray(new ArrayList<>(dead)).toString()).remove(owed(home)).commit();
        }
    }
    long position(String rider,String url){return prefs.getLong("player-position:"+rider+":"+url,0);}

    /*
     * The saved history is ~1.5 MB of JSON, and History, Board, the Library, the kart screen and the ride bar each read it, often
     * several times per screen. One parse is kept per saved string: SharedPreferences hands back the same String object until
     * history is written, so a new write (here, a ride save, sync or another process) is a new key and is parsed afresh.
     * The parse is shared and read-only, including every nested value. Sync builds new arrays for changes;
     * callers that edit existing rows must parse their own private copy.
     */
    private static final Object PARSED=new Object();
    private static String parsedFrom;private static JSONArray parsed=new JSONArray();private static boolean parsedReadable=true;
    /** Read-only snapshot. A later save replaces the cache, never the array a reader is traversing. */
    JSONArray readOnlyHistory(){return shared(prefs.getString("history","[]"));}
    /** Use a captured preference value when several calculations must agree on the same rides. */
    static JSONArray shared(String saved){
        synchronized(PARSED){
            if(saved!=parsedFrom){
                try{parsed=new JSONArray(saved);parsedReadable=true;}catch(JSONException e){parsed=new JSONArray();parsedReadable=false;}
                parsedFrom=saved;
            }
            return parsed;
        }
    }
    boolean historyReadable(){String saved=prefs.getString("history","[]");synchronized(PARSED){shared(saved);return parsedReadable;}}
    /**
     * Called under LOCK. Only the outer array changes on Save. Reuse the already decoded
     * rows, not a second full parse of every diagnostic and chart reference on the UI thread.
     * Null means this exact session is already saved. Unreadable data must never become [].
     */
    JSONArray forAppend(String sessionId)throws JSONException{
        String saved=prefs.getString("history","[]");
        JSONArray existing;
        synchronized(PARSED){
            existing=shared(saved);
            if(!parsedReadable)throw new JSONException("Unreadable ride history");
        }
        JSONArray copy=new JSONArray();
        for(int i=0;i<existing.length();i++){
            JSONObject row=existing.optJSONObject(i);
            if(row!=null && sessionId.equals(row.optString("id")))return null;
            copy.put(existing.opt(i));
        }
        return copy;
    }
    /** This rider's saved rides, newest first. Shared with other screens: read them, never edit them. */
    List<JSONObject> rides(String rider){
        JSONArray all=readOnlyHistory();ArrayList<JSONObject> out=new ArrayList<>();
        for(int i=all.length()-1;i>=0;i--){JSONObject r=all.optJSONObject(i);if(r!=null && rider.equals(r.optString("rider")))out.add(r);}
        out.sort((a,b)->Long.compare(b.optLong("completed_at_ms",0),a.optLong("completed_at_ms",0)));
        return out;
    }
    ArrayList<Leaderboard.Ride> scores(){return scores(prefs.getString("history","[]"));}
    static ArrayList<Leaderboard.Ride> scores(String saved){
        JSONArray all=shared(saved);ArrayList<Leaderboard.Ride> result=new ArrayList<>();
        for(int i=0;i<all.length();i++){
            JSONObject r=all.optJSONObject(i);
            if(r!=null)result.add(new Leaderboard.Ride(r.optString("id"),r.optString("rider"),r.optLong("duration_ms"),
                r.optDouble("work_joules",0),r.optDouble("measured_ms",0),r.optLong("completed_at_ms",0),
                r.optDouble("distance_m",0),zoneMs(r),estimatedPoints(r)));
        }
        return result;
    }
    static long estimatedPoints(JSONObject ride){
        return ride.has(RaceCredit.LOCAL)?RaceCredit.stored(ride::opt):0;
    }
    /** A saved ride's ms in heart zones 1–5, or null when it has none (any damaged entry reads as -1 and scores nothing). */
    static long[] zoneMs(JSONObject r){
        JSONArray z=r.optJSONArray("zone_ms");if(z==null || z.length()!=5)return null;
        long[] out=new long[5];for(int i=0;i<5;i++)out[i]=z.optLong(i,-1);return out;
    }
    int undatedCount(){JSONArray all=readOnlyHistory();int n=0;for(int i=0;i<all.length();i++){JSONObject r=all.optJSONObject(i);if(r!=null && r.optLong("completed_at_ms",0)==0)n++;}return n;}
    /** Removes one of this rider's rides. Returns false if storage could not be written. */
    boolean delete(String id,String rider){
        if(id==null || id.isEmpty())return false;
        synchronized(LOCK){
            try{JSONArray existing=new JSONArray(prefs.getString("history","[]")),kept=new JSONArray();
                for(int i=0;i<existing.length();i++){JSONObject r=existing.optJSONObject(i);if(r==null||!id.equals(r.optString("id"))||!rider.equals(r.optString("rider")))kept.put(existing.get(i));}
                // The deletion marker makes the home's server, iCloud and the other devices forget this ride too.
                Set<String> dead=tombstones();dead.add(id);
                if(kept.length()==existing.length())return false;
                return prefs.edit().putString("history",kept.toString())
                    .putString("sync-tombstones",new JSONArray(new ArrayList<>(dead)).toString()).commit();
            }catch(JSONException e){return false;}
        }
    }
}
