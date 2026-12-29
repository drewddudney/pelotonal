package app.homegym.bike;

import android.app.Dialog;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * One saved ride up close, from History and Home: what it came to in large figures, its charts on one time axis ({@link RideChartView}),
 * and at the right what it was worth, the time in each heart zone and how it compares with the rider's last ride like it. It lies over
 * the whole shell; Back closes it. A ride that is going keeps recording underneath. A ride saved before there were charts (or restored
 * without one) shows its totals and says plainly that there's no chart.
 */
final class RideDetailScreen {
    /** Mockup px: the charts at the left, and the column beside them. */
    private static final float LEFT=1152,SIDE=1296,WIDTH=560;
    private final MainActivity a;private final Ui u;private final JSONObject ride;private final RideTrace trace;private final FrameLayout page;
    private RideDetailScreen(MainActivity a,JSONObject ride){this.a=a;u=a.u;this.ride=ride;trace=RideTraceKeeper.read(a,ride.optString("id"));page=new FrameLayout(a);}

    static void open(MainActivity a,JSONObject ride){new RideDetailScreen(a,ride).show();}

    private void show(){
        Dialog dialog=new Dialog(a,android.R.style.Theme_Material_NoActionBar);page.setBackgroundColor(BG);
        head(dialog::dismiss);u.end(page,HistoryScreen.more(a,page,()->ride,dialog::dismiss),1920-1792+20,48-HistoryScreen.REACH,HistoryScreen.MORE,HistoryScreen.MORE);totals();
        if(trace!=null)charts();else noChart();
        FrameLayout side=u.at(page,new FrameLayout(a),SIDE,176,WIDTH,872);before(side,zones(side,score(side)));
        String lacks=a.switchDue()?"":HistoryScreen.missing(ride).replace(" · ","\n"); // a whole ride needs no note; during a ride the switch has its place
        if(!lacks.isEmpty()){TextView t=Ui.lines(u.text(lacks,sp(22),TERTIARY,MEDIUM),2);t.setGravity(Gravity.BOTTOM);u.at(side,t,0,812,-1,60);}
        dialog.setContentView(page);ResistanceControl.over(page,16,a,u,()->RideService.running); // Manual, in the free strip under everything
        Window w=dialog.getWindow();
        if(w!=null){Studio.fullScreen(w);w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));w.setLayout(-1,-1);w.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);w.setWindowAnimations(0);}
        dialog.show();if(w!=null)w.setLayout(-1,-1);
        if(Ui.motion()){page.setAlpha(0f);page.animate().alpha(1f).setDuration(220).start();}
    }
    private TextView words(FrameLayout into,CharSequence s,float y,float px,int color,String face){
        TextView t=u.text(s,sp(px),color,face);t.setFontFeatureSettings(null);t.setSingleLine(true);t.setEllipsize(TextUtils.TruncateAt.END);return u.at(into,t,0,y,-1,-2);
    }
    /** A section: its name at the left, a short fact at the right. */
    private void section(FrameLayout into,float y,String name,String fact){
        TextView t=u.text(name,sp(27),TEXT,SEMIBOLD);t.setSingleLine(true);t.setAccessibilityHeading(true);u.at(into,t,0,y,-2,-2);
        if(fact!=null)u.end(into,u.text(fact,sp(22),TERTIARY,MEDIUM),0,y+4,-2,-2);
    }

    /** Back, the ride's title, what and when it was; the rider at the right, where every page has them. */
    private void head(Runnable close){
        u.at(page,HistoryScreen.reach(u,u.round(R.drawable.ic_back,"Back",72,close),HistoryScreen.REACH),64-HistoryScreen.REACH,48-HistoryScreen.REACH,HistoryScreen.MORE,HistoryScreen.MORE);
        TextView title=HistoryScreen.title(u,ride.optString("title","Free ride"),sp(52),BOLD);title.setAccessibilityHeading(true);u.at(page,Ui.fit(title,22),164,34,1500,64);
        boolean older=!HistoryScreen.when(ride,"yyyy").equals(Ui.date(System.currentTimeMillis(),"yyyy"));
        TextView facts=u.text(HistoryScreen.facts(ride,older?"EEEE, MMMM d, yyyy · h:mm a":"EEEE, MMMM d · h:mm a"),sp(24),TERTIARY,MEDIUM);facts.setSingleLine(true);u.at(page,facts,164,100,1500,-2);
        u.at(page,u.avatar(ride.optString("rider"),43),1792,54,64,64);
    }

    /** What the ride came to; the time has the widest place, for "1:00:39". Without any reading only the time is known. */
    private void totals(){
        FrameLayout row=u.at(page,new FrameLayout(a),Studio.EDGE,184,LEFT,110);boolean valid=HistoryScreen.measured(ride),read=HistoryScreen.readings(ride);double work=ride.optDouble("work_joules",0);
        new HistoryScreen.Figure(u,row,read?290:0,320,72).set("Time",Ui.clock(ride.optLong("duration_ms")),"");if(!read)return;
        new HistoryScreen.Figure(u,row,0,290,72).set("Distance",HistoryScreen.hasDistance(ride)?Ui.miles(ride.optDouble("distance_m")):null,"mi");
        new HistoryScreen.Figure(u,row,610,270,72).set("Work",valid?HistoryScreen.kilojoules(work):null,"kJ");
        new HistoryScreen.Figure(u,row,880,272,72).set("Calories",valid?HistoryScreen.whole(Effort.calories(work)):null,"cal");
    }
    private void charts(){
        RideChartView chart=new RideChartView(u,ride,trace);
        u.at(page,chart,Studio.EDGE,302,LEFT,746);
        // A touch anywhere beside the charts lets their line go.
        page.setOnTouchListener((v,e)->{if(e.getActionMasked()==MotionEvent.ACTION_DOWN)chart.scrubTo(-1);return false;});
    }
    /** Without a chart: the kind of ride in its place, and what its totals say about each measure. */
    private void noChart(){
        u.at(page,HistoryScreen.picture(u,ride,R_PICTURE,LEFT),Studio.EDGE,330,LEFT,410);
        FrameLayout row=u.at(page,new FrameLayout(a),Studio.EDGE,776,LEFT,80);boolean valid=HistoryScreen.measured(ride),read=HistoryScreen.readings(ride),heart=ride.optLong("heart_ms",0)>0;double peak=ride.optDouble("max_watts",0);
        if(read){
            measure(row,0,"Average Power",valid?HistoryScreen.whole(HistoryScreen.watts(ride)):null,"W");measure(row,1,"Best Power",peak>0?HistoryScreen.whole(peak):null,"W");
            measure(row,2,"Cadence",valid && ride.has("average_cadence")?HistoryScreen.whole(ride.optDouble("average_cadence")):null,"rpm");
        }
        int next=read?3:0;
        if(heart){measure(row,next,"Average Heart Rate",Long.toString(ride.optLong("average_heart")),"bpm");measure(row,next+1,"Highest Heart Rate",Long.toString(ride.optLong("max_heart")),"bpm");}
        else if(read)measure(row,next,"Heart Rate",null,"");
        FrameLayout said=u.at(page,new FrameLayout(a),Studio.EDGE,read || heart?900:780,LEFT,110);TextView t=words(said,"No chart for this ride",0,36,TEXT,TITLE);t.setAccessibilityHeading(true);
        words(said,read?"Ride totals are still available.":"No bike readings recorded.",54,26,TERTIARY,MEDIUM);
    }
    private void measure(FrameLayout row,int column,String name,String value,String unit){new HistoryScreen.Figure(u,row,column*230,230,46).set(name,value,unit);}

    /** What the ride was worth: its points in a month that races on heart zones, otherwise its effort. Returns where the next section starts. */
    private float score(FrameLayout side){
        // Only a ride's recorded zone totals count in the race. The plotted trace can fill gaps for the chart.
        long[] zones=zoneTimes(ride,trace);double effort=RideTrace.effortScore(zones);boolean known=Double.isFinite(effort);
        long completed=ride.optLong("completed_at_ms");
        boolean race=completed>0 && Household.earnsPoints(ride.optString("rider"),completed); // none in a month that goes by something else
        long estimate=Household.estimatedPoints(ride),points=ZoneScore.racePoints(Household.zoneMs(ride),ride.optLong("duration_ms"),estimate);
        boolean worth=race?points>0:known; // a ride that can't have a score has none, not one of 0
        section(side,0,race?"Race Points":"Effort Score",race && known?"Effort score "+RideTrace.effortText(effort):null);
        if(!worth){
            new HistoryScreen.Figure(u,side,0,44,WIDTH,72).set(RideText.noScore(race?"points":"effort score",heard(),zones!=null),null,"");return 200;
        }
        TextView score=u.number(race?RaceText.points(points):RideTrace.effortText(effort),sp(116));Ui.fit(score,48);u.at(side,score,-4,28,WIDTH+4,142);
        int top=known && zones!=null?topZone(zones):0;
        if(top>0){TextView most=words(side,"Mostly zone "+top+" · "+Effort.ZONE_NAMES[top-1],168,26,SECONDARY,MEDIUM);u.dotted(most,RideChartView.zoneColor(top));}
        if(race && estimate>0)words(side,"Estimated from this rider’s other rides",top>0?206:168,22,TERTIARY,MEDIUM);
        return 286;
    }
    private boolean heard(){return ride.optLong("heart_ms",0)>0 || trace!=null && trace.has(RideTrace.HEART);}

    /** The time in each heart zone, the hardest first; returns where the next section starts. Without zones the score has said why. */
    private float zones(FrameLayout side,float y){
        long[] zones=zoneTimes(ride,trace);if(zones==null)return y;
        long most=1;for(long z:zones)most=Math.max(most,z);
        section(side,y,"Heart Zones",null);
        for(int z=5;z>=1;z--){
            boolean any=zones[z-1]>0;FrameLayout r=u.at(side,new FrameLayout(a),0,y+50+(5-z)*46,WIDTH,46);
            u.at(r,u.text("Z"+z,sp(24),any?RideChartView.zoneColor(z):IDLE,SEMIBOLD),0,8,-2,-2);
            u.at(r,u.text(Effort.ZONE_NAMES[z-1],sp(22),any?SECONDARY:IDLE,MEDIUM),46,9,-2,-2);
            u.at(r,u.meter().set(any?Math.max(14/268f,zones[z-1]/(float)most):0,RideChartView.zoneColor(z)),176,16,268,14); // a short time is still a whole dot
            u.end(r,u.text(Ui.clock(zones[z-1]),sp(24),any?TEXT:IDLE,SEMIBOLD),0,8,-2,-2);
        }
        return y+326;
    }
    private static int topZone(long[] zones){int best=0;long most=0;for(int z=0;z<5;z++)if(zones[z]>most){most=zones[z];best=z+1;}return best;}
    /** The ride's own zone summary when it has one, else counted from its chart. */
    private static long[] zoneTimes(JSONObject ride,RideTrace trace){
        JSONArray z=ride.optJSONArray("zone_ms");
        if(ride.optLong("heart_ms",0)>0 && z!=null && z.length()==5){long[] out=new long[5];for(int i=0;i<5;i++)out[i]=Math.max(0,z.optLong(i));return out;}
        return trace==null?null:trace.zoneTimes();
    }

    /** How it compares with the last ride like this, when there is one. */
    private void before(FrameLayout side,float y){
        RideTrace.Summary me=summary(ride),then=me.measured?previous(a.house,me):null;if(then==null)return;
        FrameLayout f=u.at(side,new FrameLayout(a),0,y,WIDTH,200);section(f,0,"Last Ride Like This",null);
        words(f,"vs. "+Ui.cleanTitle(RideText.title(then.title))+" · "+Ui.date(then.completedAtMs,"MMM d")+" · "+Ui.clock(then.durationMs),40,24,TERTIARY,MEDIUM);
        change(f,0,"Work",(me.workJoules-then.workJoules)/1000,"kJ");change(f,1,"Average Power",me.averageWatts-then.averageWatts,"W");
        if(me.averageHeart>0 && then.averageHeart>0)change(f,2,"Heart Rate",me.averageHeart-then.averageHeart,"bpm");
        f.setContentDescription("Last ride like this. "+RideTrace.comparison(me,then));
    }
    private void change(FrameLayout into,int column,String name,double by,String unit){
        new HistoryScreen.Figure(u,into,column*WIDTH/3,96,WIDTH/3,46).set(name,signed(by),unit);
    }
    /** "+38", "−1,040", "0". */
    static String signed(double by){long n=Math.round(by);return (n>0?"+":n<0?"−":"")+HistoryScreen.whole(Math.abs(n));}
    static RideTrace.Summary previous(Household house,RideTrace.Summary ride){
        // Keep storage order for ties. The comparison only reads rows for this rider.
        JSONArray saved=house.readOnlyHistory();List<RideTrace.Summary> candidates=new ArrayList<>();
        for(int i=0;i<saved.length();i++){JSONObject row=saved.optJSONObject(i);if(row!=null && ride.rider.equals(row.optString("rider")))candidates.add(summary(row));}
        return RideTrace.likeThis(candidates,ride);
    }
    static RideTrace.Summary summary(JSONObject r){
        boolean measured=HistoryScreen.measured(r);double work=r.optDouble("work_joules",0),ms=r.optDouble("measured_ms",0);
        return new RideTrace.Summary(r.optString("id"),r.optString("rider"),r.optString("mode","free"),r.optString("title","Free ride"),r.optString("class_url",""),
            r.optLong("duration_ms"),r.optLong("completed_at_ms",0),measured,work,measured && ms>0?work*1000/ms:0,r.optLong("heart_ms",0)>0?r.optDouble("average_heart",0):0);
    }
}
