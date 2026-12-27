package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import org.json.*;
import java.util.*;

/** What this bike remembers: its riders, their rides and their settings. Everything stays on the bike; GymSync sends summaries. */
final class Household {
    private static final String ROSTER = "rider-profiles-v1";
    private static volatile RiderProfiles profiles = RiderProfiles.empty();

    /** Run before receivers and the ride service. A new bike starts without a rider. */
    static void initialize(Context app) {
        SharedPreferences p = app.getSharedPreferences("household", Context.MODE_PRIVATE);
        HomeTime.use(p.getString(GymSync.ZONE, null));
        for (String key : new String[]{ROSTER, ROSTER + "-backup"}) {
            String saved = p.getString(key, null);
            if (saved == null) continue;
            try {
                profiles = RiderProfiles.decode(saved);
                return;
            } catch (RuntimeException invalid) {
                // Keep the bad value for recovery instead of replacing it on launch.
                android.util.Log.w("RideProfiles", "Unreadable list of riders. Trying the previous one.");
            }
        }
        profiles = RiderProfiles.empty();
    }

    static RiderProfiles profiles() { return profiles; }
    static List<String> riders() { return profiles.active; }
    static List<String> competitors() { return profiles.competition; }
    static List<String> boardFor(String rider) {
        return profiles.competition.contains(rider) ? profiles.competition : profiles.active;
    }
    static List<String> pair() { return profiles.pair(); }
    static String current(SharedPreferences prefs) { return profiles.current(prefs.getString("rider", "")); }

    /** Profile edits happen on the main thread. Save before offering a new key to the ride service. */
    boolean saveProfiles(RiderProfiles next) {
        return saveProfiles(next, prefs.edit());
    }
    boolean saveProfiles(RiderProfiles next, SharedPreferences.Editor changes) {
        String encoded = next.encode();
        if (!changes.putString(ROSTER, encoded).putString(ROSTER + "-backup", encoded).commit()) return false;
        profiles = next;
        return true;
    }
    /** Guards read-modify-write of the saved ride list (the ride service and deletion). */
    static final Object LOCK=new Object();
    final SharedPreferences prefs;
    Household(SharedPreferences prefs){this.prefs=prefs;}

    long goalMinutes(String rider){return prefs.getLong("weekly-goal:"+rider,0);}
    void setGoal(String rider,long minutes){prefs.edit().putLong("weekly-goal:"+rider,minutes).apply();}
    void removeGoal(String rider){prefs.edit().remove("weekly-goal:"+rider).apply();}
    /** What a rider saves the monthly prize for, and how much it takes. */
    String fundName(String rider){return prefs.getString("fund-name:"+rider,"Savings");}
    long fundTarget(String rider){return prefs.getLong("fund-target:"+rider,0);}
    void setFund(String rider,String name,long target){
        prefs.edit().putString("fund-name:"+rider,name).putLong("fund-target:"+rider,Math.max(0,target)).apply();
    }
    /** Watch mode minimums for one rider (0 = not required) and how many seconds below them pause a show. */
    int watchMinRpm(String rider){return prefs.getInt("watch-min-rpm:"+rider,70);}
    int watchMinWatts(String rider){return prefs.getInt("watch-min-watts:"+rider,0);}
    int watchDelay(String rider){return prefs.getInt("watch-delay:"+rider,5);}
    /** Upper limit for guarded Auto resistance, per rider. */
    int resistanceCeiling(String rider){return Math.max(1,Math.min(100,prefs.getInt("resistance-ceiling:"+rider,55)));}
    void setResistanceCeiling(String rider,int value){prefs.edit().putInt("resistance-ceiling:"+rider,Math.max(1,Math.min(100,value))).apply();}
    boolean autoStart(){return prefs.getBoolean("auto-start",true);}
    void setAutoStart(boolean on){prefs.edit().putBoolean("auto-start",on).apply();}
    /** "Pause the box when I stop pedaling": the video box holds below this rider's Watch minimum (on unless they turn it off). */
    boolean boxGate(String rider){return prefs.getBoolean("box-gate:"+rider,true);}
    void setBoxGate(String rider,boolean on){prefs.edit().putBoolean("box-gate:"+rider,on).apply();}
    boolean wakeOpen(){return prefs.getBoolean("wake-open",true);}
    void setWakeOpen(boolean on){prefs.edit().putBoolean("wake-open",on).apply();}
    /** The Bluetooth link for watches and phones (WatchBroadcast): on by default, whenever the app runs. */
    /** Off until somebody wants it: it has no pairing, and no watch app for it is in this repository. */
    boolean watchLink(){return prefs.getBoolean("watch-link",false);}
    void setWatchLink(boolean on){prefs.edit().putBoolean("watch-link",on).apply();}
    /** The max heart rate a rider typed in the heart sheet (or got from their age there); 0 when they haven't. */
    int maxHeart(String rider){int max=prefs.getInt("max-heart:"+rider,0);return Effort.validMax(max)?max:0;}
    void setMaxHeart(String rider,int bpm){
        SharedPreferences.Editor edit=prefs.edit();
        if(Effort.validMax(bpm))edit.putInt("max-heart:"+rider,bpm);else edit.remove("max-heart:"+rider);
        edit.apply();
    }
    /** The max heart rate a linked watch sent for its wearer; 0 until one arrives. The watch sends it again on every connection. */
    int watchMaxHeart(String rider){return prefs.getInt("watch-max-heart:"+rider,0);}
    void setWatchMaxHeart(String rider,int bpm){prefs.edit().putInt("watch-max-heart:"+rider,Effort.validMax(bpm)?bpm:0).apply();}
    /** The max heart rate the zones use: the rider's own setting, else the watch's, else 0 (no zones, and the screens say so). */
    int zoneMaxHeart(String rider){
        int typed=maxHeart(rider),watch=watchMaxHeart(rider);
        return typed>0?typed:Effort.validMax(watch)?watch:0;
    }
    /** The rider's Bluetooth heart-rate strap, remembered after they pick it once. */
    String strapAddress(String rider){return prefs.getString("hr-strap:"+rider,"");}
    String strapName(String rider){return prefs.getString("hr-strap-name:"+rider,"");}
    void setStrap(String rider,String address,String name){
        if(address==null || address.isEmpty())prefs.edit().remove("hr-strap:"+rider).remove("hr-strap-name:"+rider).apply();
        else prefs.edit().putString("hr-strap:"+rider,address).putString("hr-strap-name:"+rider,name==null || name.isEmpty()?"Heart rate strap":name).apply();
    }
    void setWatch(String rider,int rpm,int watts,int delay){
        prefs.edit().putInt("watch-min-rpm:"+rider,Math.max(0,Math.min(200,rpm))).putInt("watch-min-watts:"+rider,Math.max(0,Math.min(1000,watts)))
            .putInt("watch-delay:"+rider,Math.max(0,Math.min(30,delay))).apply();
    }
    /** The monthly prize is the home server's to set: no server, no prize. */
    java.time.YearMonth prizeStart(){return Prize.parseStart(prefs.getString(GymSync.START,null));}
    int monthlyDollars(){return competitors().size()<2?0:prefs.getInt(GymSync.DOLLARS,0);}
    boolean prizeOn(String rider,long now){
        java.time.YearMonth start=prizeStart();
        return start!=null && competitors().contains(rider) && monthlyDollars()>0 && !HomeTime.month(now).isBefore(start);
    }
    long position(String rider,String url){return prefs.getLong("player-position:"+rider+":"+url,0);}

    /*
     * The saved history can grow to a megabyte or more of JSON, and History, Board and the ride bar each read it, often several
     * times per screen. One parse is kept per saved string: SharedPreferences hands back the same String object until history is
     * written, so a new write is a new key and is parsed afresh. The parse is shared and read-only, including every nested
     * value; callers that edit existing rows must parse their own private copy.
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
                r.optDouble("distance_m",0),zoneMs(r)));
        }
        return result;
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
                if(kept.length()==existing.length())return false;
                SharedPreferences.Editor edit=prefs.edit().putString("history",kept.toString());
                // The home server forgets the ride too.
                GymUpload.markDeleted(prefs,edit,profiles.all.get(rider),id);
                return edit.commit();
            }catch(JSONException e){return false;}
        }
    }
}
