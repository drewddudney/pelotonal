package app.homegym.bike;

import android.content.SharedPreferences;
import org.json.*;

/**
 * Where each rider was in each Watch service: the last page, its title, the show's position and when.
 * Kept on this bike only ("watch-memory:<rider>:<service>"); never cookies, passwords or sign-in pages.
 */
final class WatchMemory {
    /** The QA test video stands in for a page; it is the only thing the "qa" service remembers. */
    static final String QA_URL="file:///android_res/raw/player_check.mp4";
    final String url,title;final double position,length;final long savedAt;
    WatchMemory(String url,String title,double position,double length,long savedAt){this.url=url;this.title=title==null?"":title;this.position=position;this.length=length;this.savedAt=savedAt;}
    boolean hasPosition(){return length>0 && length<=WatchResume.MAX_SECONDS && position>=0 && position<=length;}
    /** How far this rider got, 0 to 1, or -1 when that isn't known (a live show has no end). */
    double far(){return hasPosition()?position/length:-1;}
    /** The hub tile's line in place of its sign-in note. */
    String label(){return title.isEmpty()?"Continue where you left off":"Continue · "+title;}

    static String key(String rider,String service){return "watch-memory:"+rider+":"+service;}
    /** A page this service may be reopened at. */
    static boolean valid(WatchActivity.Service s,String url){return "qa".equals(s.id)?QA_URL.equals(url):WatchResume.rememberable(url,s.hosts) && !WatchResume.home(url);}
    /** This rider's place in a service, or null when there is none, it's over 30 days old or not one of the service's pages. */
    static WatchMemory load(SharedPreferences prefs,String rider,WatchActivity.Service s){
        String raw=prefs.getString(key(rider,s.id),null);if(raw==null)return null;
        try{
            JSONObject o=new JSONObject(raw);
            WatchMemory m=new WatchMemory(o.optString("url"),o.optString("title"),o.optDouble("position",-1),o.optDouble("duration",0),o.optLong("saved_at"));
            return WatchResume.fresh(m.savedAt,System.currentTimeMillis()) && valid(s,m.url)?m:null;
        }catch(JSONException e){return null;}
    }
    static void save(SharedPreferences prefs,String rider,String service,WatchMemory m){
        try{
            JSONObject o=new JSONObject();o.put("url",m.url);o.put("title",m.title);o.put("saved_at",m.savedAt);
            if(m.hasPosition()){o.put("position",m.position);o.put("duration",m.length);}
            prefs.edit().putString(key(rider,service),o.toString()).apply();
        }catch(JSONException ignored){}
    }
    static void forget(SharedPreferences prefs,String rider,String service){prefs.edit().remove(key(rider,service)).apply();}
    /** Signing out of all services forgets every rider's places too. */
    static void forgetAll(SharedPreferences prefs){
        SharedPreferences.Editor e=prefs.edit();
        for(String rider:Household.profiles().all.keySet()){for(WatchActivity.Service s:WatchActivity.SERVICES)e.remove(key(rider,s.id));e.remove(key(rider,"qa"));}
        e.apply();
    }
}
