package app.homegym.bike;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import java.io.File;
import java.io.IOException;
import java.util.*;
import org.json.*;

/**
 * QA builds only: made-up riders, rides and readings, to look at the app without a bike. A QA build never sends a resistance
 * command. Everything comes from the intent, with the QA package's own name in it:
 *
 * <pre>
 * adb shell am start -n PACKAGE/app.homegym.bike.MainActivity --ez demo true          two riders and six weeks of rides
 * adb shell am start -n PACKAGE/app.homegym.bike.MainActivity --es race distance --ez challenges true
 * adb shell am start -n PACKAGE/app.homegym.bike.MainActivity --ei watts 165 --ei cadence 84 --ei resistance 38 --ei heart 142
 * adb shell am start -n PACKAGE/app.homegym.bike.MainActivity --ez still true         stops the readings
 * adb shell am start -n PACKAGE/app.homegym.bike.MainActivity --ez picture true       doesn't call them made up, for pictures of the app
 * </pre>
 */
final class Demo {
    private Demo(){}
    private static final String ALEX="p0000000000000000000000000000a1e0",SAM="p00000000000000000000000000005a30";
    private static final Handler MAIN=new Handler(Looper.getMainLooper());
    private static int watts=-1,cadence,resistance,heart;
    /** Real readings go stale within seconds, so these are fed again twice a second, wavering a little. */
    private static final Runnable FEED=new Runnable(){
        private int beat;
        public void run(){
            if(watts<0)return;
            RideService ride=RideService.running;
            if(ride!=null){
                beat++;double wave=cadence>0?Math.sin(beat/9.0):0;
                ride.qaSample(Math.max(0,watts+wave*12),Math.max(0,Math.round(cadence+wave*2)),resistance);
                if(heart>0)ride.qaHeart(heart+Math.round(wave*2));
            }
            MAIN.postDelayed(this,500);
        }
    };

    /** Handles an intent that asks for something made up; true when it did. */
    static boolean route(Activity from,Intent intent){
        if(!BuildFlags.QA || intent==null)return false;
        boolean mine=false;
        if(intent.getBooleanExtra("demo",false)){riders(from);mine=true;}
        if(intent.getBooleanExtra("still",false)){watts=-1;mine=true;}
        if(intent.hasExtra("picture")){RideService.quietQa=intent.getBooleanExtra("picture",false);mine=true;}
        if(intent.hasExtra("race")){
            new Household(from.getSharedPreferences("household",Activity.MODE_PRIVATE)).setRace(Race.of(intent.getStringExtra("race"),intent.getBooleanExtra("challenges",false)));
            MAIN.post(from::recreate);mine=true;
        }
        if(intent.hasExtra("watts")){
            watts=intent.getIntExtra("watts",0);cadence=intent.getIntExtra("cadence",0);resistance=intent.getIntExtra("resistance",0);heart=intent.getIntExtra("heart",0);
            MAIN.removeCallbacks(FEED);MAIN.post(FEED);mine=true;
        }
        for(String own:new String[]{"demo","still","picture","race","watts"})intent.removeExtra(own); // the screen starts again with the same intent
        return mine;
    }

    /** Two riders with rides over the last six weeks, on an app that has none yet: the seed's, or else Alex and Sam. */
    private static void riders(Activity a){
        SharedPreferences prefs=a.getSharedPreferences("household",Activity.MODE_PRIVATE);
        if(prefs.contains("history"))return;
        Household house=new Household(prefs);
        Household.restoreOriginal(a);
        if(Household.riders().size()<2)house.saveProfiles(RiderProfiles.empty()
            .with(new RiderProfiles.Profile(ALEX,"Alex",0,RiderProfiles.NO_SLOT,false)).with(new RiderProfiles.Profile(SAM,"Sam",1,RiderProfiles.NO_SLOT,false)));
        List<String> two=Household.riders().subList(0,2);
        house.setGoal(two.get(0),120);house.setGoal(two.get(1),90);
        for(int n=0;n<2;n++)if(house.zoneMaxHeart(two.get(n))==0){house.setTypedMaxHeart(two.get(n),186-4*n);if(house.zoneMaxHeart(two.get(n))==0)house.setHealthMaxHeart(two.get(n),186-4*n);}
        Random random=new Random(7);JSONArray rides=new JSONArray();long now=System.currentTimeMillis(),day=86_400_000L;
        try{
            for(int back=42;back>=0;back--)for(int n=0;n<2;n++){
                if(random.nextInt(7)>3)continue;
                rides.put(ride(a,two.get(n),n,house.zoneMaxHeart(two.get(n)),now-back*day-n*7_200_000L-600_000L,random));
            }
        }catch(JSONException e){throw new IllegalStateException(e);}
        prefs.edit().putString("history",rides.toString()).putString("rider",two.get(0)).commit();
        MAIN.post(a::recreate);
    }
    private static JSONObject ride(Activity a,String rider,int n,int max,long at,Random random)throws JSONException{
        int minutes=15+random.nextInt(7)*5,beats=138-6*n+random.nextInt(12);double power=150-22*n+random.nextInt(40);long ms=minutes*60_000L;
        String[] titles={"Free ride","Coast road","Mountain pass"};String title=titles[random.nextInt(titles.length)],mode=title.equals("Free ride")?"free":"scenic";
        RideTrace trace=new RideTrace();trace.segment(0,mode,title);
        long[] zones=new long[5];double peak=0,joules=0,meters=0,turns=0,beatSum=0;int beatMax=0,count=0;
        for(long t=0;t<ms;t+=1000){
            double warm=Math.min(1,t/240000.0),wave=Math.sin(t/95000.0)*22+Math.sin(t/21000.0)*9;
            double w=Math.max(40,power*(.6+.4*warm)+wave),bpm=beats*(.74+.26*Math.min(1,t/420000.0))+wave/5;int rpm=(int)Math.round(76+warm*8+wave/8);
            trace.bike(t,w,rpm,(int)Math.round(28+warm*8+wave/6));trace.heart(t,bpm);
            peak=Math.max(peak,w);joules+=w;meters+=RideEngine.speedMph(w)*RideEngine.MPH_TO_MPS;turns+=rpm;beatSum+=bpm;beatMax=Math.max(beatMax,(int)Math.round(bpm));count++;
            int zone=Effort.zone(bpm,max);if(zone>0)zones[zone-1]+=1000;
        }
        JSONObject r=new JSONObject().put("id",UUID.nameUUIDFromBytes((rider+at/60000).getBytes()).toString()).put("qa_sample",true).put("rider",rider).put("mode",mode).put("title",title)
            .put("duration_ms",ms).put("measured_ms",ms).put("pedaling_ms",ms).put("work_joules",joules).put("distance_m",meters)
            .put("average_watts",joules/count).put("average_cadence",turns/count).put("max_watts",peak).put("calories_kcal",Math.round(Effort.calories(joules)))
            .put("heart_ms",ms).put("average_heart",Math.round(beatSum/count)).put("max_heart",beatMax).put("completed_at_ms",at);
        if(max>0){JSONArray z=new JSONArray();for(long v:zones)z.put(v);r.put("zone_ms",z).put("zone_max_heart",max);}
        trace.finish(ms,max,max>0?zones:null);
        File file=RideTraceKeeper.file(a,r.getString("id")),folder=file.getParentFile();
        try{
            if(folder!=null)folder.mkdirs();
            java.nio.file.Files.write(file.toPath(),trace.encode());r.put("trace_file",file.getName());
        }catch(IOException e){android.util.Log.w("Demo","No chart for a made-up ride",e);}
        return r;
    }
}
