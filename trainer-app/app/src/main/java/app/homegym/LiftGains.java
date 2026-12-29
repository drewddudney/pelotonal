package app.homegym;

import org.json.JSONArray;
import org.json.JSONObject;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.Collections;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TimeZone;

/** Each window compares the heaviest working set inside it to that movement's all-time best before it. */
final class LiftGains {
    static final class Gain {
        final String name;
        double before,after;
        long date;
        Gain(String name){this.name=name;}
        double percent(){return 100d*(after-before)/before;}
        String label(){
            double pct=Math.round(percent()*10d)/10d;
            return pct<.05?"+<0.1%":String.format(Locale.US,pct==Math.rint(pct)?"+%.0f%%":"+%.1f%%",pct);
        }
        private static String pounds(double weight){
            return String.format(Locale.US,weight==Math.rint(weight)?"%,.0f":"%,.1f",weight);
        }
        String comparison(){return pounds(before)+" → "+pounds(after)+" lb";}
        void record(long day,double pounds,long start){
            if(day<start)before=Math.max(before,pounds);
            else if(pounds>after || pounds==after && day<date){after=pounds;date=day;}
        }
    }
    private final Map<String,Gain> week=new HashMap<>(),month=new HashMap<>();
    private final long today;
    LiftGains(long today){this.today=today;}

    void add(String id,String name,long day,double pounds) {
        pounds=Math.round(pounds*10d)/10d;
        if(day>today || pounds<=0 || name.isEmpty() || id.isEmpty())return;
        if(!week.containsKey(id)){week.put(id,new Gain(name));month.put(id,new Gain(name));}
        week.get(id).record(day,pounds,today-6);
        month.get(id).record(day,pounds,today-29);
    }

    List<Gain> best(boolean monthly) {
        List<Gain> gains=new ArrayList<>();
        for(Gain g:(monthly?month:week).values())if(g.before>0 && g.after>g.before)gains.add(g);
        Collections.sort(gains,(x,y)->{
            int byPercent=Double.compare(y.percent(),x.percent());
            return byPercent!=0?byPercent:x.name.compareTo(y.name);
        });
        return gains.subList(0,Math.min(3,gains.size()));
    }

    private static int factor(String id,JSONObject bars,JSONObject movements) {
        JSONObject m=movements==null?null:movements.optJSONObject(id);
        return bars!=null && bars.has(id) || m!=null && "StraightBar".equals(m.optString("accessory"))?2:1;
    }

    // Legacy dashboards have complete bar histories but only a few undated non-bar records.
    // Never infer a window or a baseline from those records, or from partially hydrated workouts.
    void read(JSONObject dashboard,List<JSONObject> unsynced,Calendar calendar) {
        JSONObject bars=dashboard.optJSONObject(BarLifts.KEY);
        JSONObject movements=dashboard.optJSONObject("movementPicker");
        if(bars!=null)for(Iterator<String> it=bars.keys();it.hasNext();) {
            String id=it.next();
            JSONObject row=bars.optJSONObject(id);
            JSONArray points=row==null?null:row.optJSONArray("points");
            for(int j=0;points!=null && j<points.length();j++){
                JSONArray p=points.optJSONArray(j);
                if(p!=null && p.length()==3)add(id,row.optString("name"),p.optLong(0),p.optDouble(2,0));
            }
        }
        SimpleDateFormat iso=new SimpleDateFormat("yyyy-MM-dd",Locale.US);
        iso.setTimeZone(TimeZone.getTimeZone("UTC"));
        iso.setLenient(false);
        JSONArray history=dashboard.optJSONArray("bestHistory");
        for(int i=0;history!=null && i<history.length();i++) {
            JSONObject row=history.optJSONObject(i);
            if(row==null)continue;
            String id=row.optString("movementId"),name=row.optString("name");
            if(week.containsKey(id))continue; // whole-bar history on the dial takes precedence over estimates
            int factor=factor(id,bars,movements);
            add(id,name,0,factor*row.optDouble("before",0));
            JSONArray points=row.optJSONArray("points");
            for(int j=0;points!=null && j<points.length();j++){
                JSONArray p=points.optJSONArray(j);
                if(p==null)continue;
                long day=DashboardStats.day(iso,p.optString(0));
                if(day>0)add(id,name,day,factor*p.optDouble(1,0));
            }
        }
        Calendar date=(Calendar)calendar.clone();
        for(JSONObject workout:unsynced) {
            long began=Records.time(workout.optString("UTCTimestamp",workout.optString("beginTime")));
            JSONArray groups=workout.optJSONArray("movementSets");
            for(int i=0;groups!=null && i<groups.length();i++) {
                JSONObject group=groups.optJSONObject(i);
                if(group==null || group.optBoolean("offMachine"))continue;
                String id=group.optString("movementId");
                JSONArray sets=group.optJSONArray("sets");
                for(int j=0;sets!=null && j<sets.length();j++) {
                    JSONObject set=sets.optJSONObject(j);
                    if(set==null || set.optBoolean("warmUp") || set.optInt("repCount")<=0 || Springs.level(set)>0)continue;
                    long time=began>0?began:Records.time(set.optString("beginTime"));
                    if(time<=0)continue;
                    date.setTimeInMillis(time);
                    int factor=factor(id,bars,movements);
                    double weight=set.optDouble("barWeight",factor*set.optDouble("weight",0));
                    add(id,group.optString("movementName"),DashboardStats.day(date),weight);
                }
            }
        }
    }
}
