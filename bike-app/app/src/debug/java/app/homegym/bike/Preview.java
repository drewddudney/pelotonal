package app.homegym.bike;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.util.Random;

/**
 * Debug builds only: made-up readings and made-up rides, to look at the screens without a bike. A debug build never sends a
 * resistance command. Everything comes from the intent:
 *
 * <pre>
 * adb shell am start -n app.homegym.bike/.MainActivity --ez demo true                  two riders and six weeks of rides
 * adb shell am start -n app.homegym.bike/.MainActivity --ei watts 165 --ei cadence 84 --ei resistance 38 --ei heart 142
 * adb shell am start -n app.homegym.bike/.MainActivity --ez still true                 stops the readings
 * </pre>
 */
final class Preview {
    private Preview(){}
    private static final String ALEX="p0000000000000000000000000000a1e0",SAM="p00000000000000000000000000005a30";
    private static final Handler MAIN=new Handler(Looper.getMainLooper());
    private static int watts=-1,cadence,resistance,heart;
    /** Real readings go stale within seconds, so these are fed again twice a second, wavering a little. */
    private static final Runnable FEED=new Runnable(){
        private int beat;
        public void run(){
            RideService ride=RideService.running;
            if(watts>=0){
                if(ride!=null){
                    beat++;double wave=Math.sin(beat/9.0);
                    ride.simulate(Math.max(0,watts+(cadence>0?wave*12:0)),Math.max(0,Math.round(cadence+(cadence>0?wave*2:0))),resistance);
                    if(heart>0)ride.simulateHeart(heart+Math.round(wave*2));
                }
                MAIN.postDelayed(this,500);
            }
        }
    };

    /** Handles an intent that asks for made-up data; true when it did. */
    static boolean route(Activity from,Intent intent){
        if(intent==null)return false;
        boolean mine=false;
        if(intent.getBooleanExtra("demo",false)){demo(from);mine=true;}
        if(intent.getBooleanExtra("still",false)){watts=-1;mine=true;}
        if(intent.hasExtra("watts")){
            watts=intent.getIntExtra("watts",0);cadence=intent.getIntExtra("cadence",0);
            resistance=intent.getIntExtra("resistance",0);heart=intent.getIntExtra("heart",0);
            MAIN.removeCallbacks(FEED);MAIN.post(FEED);mine=true;
        }
        return mine;
    }

    /** Alex and Sam, with rides over the last six weeks. Only on an app that has no riders yet. */
    private static void demo(Activity a){
        if(!Household.riders().isEmpty())return;
        SharedPreferences prefs=a.getSharedPreferences("household",Activity.MODE_PRIVATE);
        Household house=new Household(prefs);
        house.saveProfiles(RiderProfiles.empty()
            .with(new RiderProfiles.Profile(ALEX,"Alex",0,RiderProfiles.NO_SLOT,false))
            .with(new RiderProfiles.Profile(SAM,"Sam",1,RiderProfiles.NO_SLOT,false)));
        house.setMaxHeart(ALEX,186);house.setGoal(ALEX,120);house.setGoal(SAM,90);
        Random random=new Random(7);JSONArray rides=new JSONArray();
        long now=System.currentTimeMillis(),day=86400000L;
        try{
            for(int back=42;back>=0;back--)for(String rider:new String[]{ALEX,SAM}){
                if(random.nextInt(7)>3)continue;
                rides.put(ride(a,rider,now-back*day-(rider.equals(SAM)?7200000L:0)-600000L,random));
            }
        }catch(JSONException e){throw new IllegalStateException(e);}
        prefs.edit().putString("history",rides.toString()).putString("rider",ALEX).commit();
        a.recreate();
    }
    private static JSONObject ride(Activity a,String rider,long at,Random random)throws JSONException{
        boolean alex=rider.equals(ALEX);
        int minutes=15+random.nextInt(7)*5;double power=(alex?150:128)+random.nextInt(40);int beats=(alex?138:132)+random.nextInt(12);
        long ms=minutes*60000L;JSONObject r=new JSONObject();
        RideTrace trace=new RideTrace();String[] titles={"Free ride","Coast road","Mountain pass"};String title=titles[random.nextInt(titles.length)];
        String mode=title.equals("Free ride")?"free":"scenic";
        trace.segment(0,mode,title);
        long[] zones=new long[5];int max=alex?186:0;double peak=0,joules=0,meters=0,turns=0,beatSum=0;int beatMax=0,n=0;
        for(long t=0;t<ms;t+=1000){
            double warm=Math.min(1,t/240000.0),wave=Math.sin(t/95000.0)*22+Math.sin(t/21000.0)*9;
            double w=Math.max(40,power*(.6+.4*warm)+wave);int rpm=(int)Math.round(76+warm*8+wave/8);double bpm=beats*(.74+.26*Math.min(1,t/420000.0))+wave/5;
            trace.bike(t,w,rpm,(int)Math.round(28+warm*8+wave/6));trace.heart(t,bpm);
            peak=Math.max(peak,w);joules+=w;meters+=RoadSpeed.mph(w)*.44704;turns+=rpm;beatSum+=bpm;beatMax=Math.max(beatMax,(int)Math.round(bpm));n++;
            int zone=Effort.zone(bpm,max);if(zone>0)zones[zone-1]+=1000;
        }
        r.put("id",java.util.UUID.nameUUIDFromBytes((rider+at/60000).getBytes()).toString());r.put("rider",rider);r.put("mode",mode);r.put("title",title);
        r.put("duration_ms",ms);r.put("measured_ms",ms);r.put("pedaling_ms",ms);r.put("work_joules",joules);r.put("distance_m",meters);
        r.put("average_watts",joules/n);r.put("average_cadence",turns/n);r.put("max_watts",peak);r.put("calories_kcal",Math.round(Effort.calories(joules)));
        r.put("heart_ms",ms);r.put("average_heart",Math.round(beatSum/n));r.put("max_heart",beatMax);
        if(max>0){JSONArray z=new JSONArray();for(long v:zones)z.put(v);r.put("zone_ms",z);r.put("zone_max_heart",max);}
        r.put("completed_at_ms",at);
        trace.finish(ms,max,max>0?zones:null);
        java.io.File file=RideTraceKeeper.file(a,r.getString("id"));
        try{
            java.io.File folder=file.getParentFile();if(folder!=null)folder.mkdirs();
            java.nio.file.Files.write(file.toPath(),trace.encode());r.put("trace_file",file.getName());
        }catch(java.io.IOException e){android.util.Log.w("Preview","No chart for a made-up ride",e);}
        return r;
    }
}
