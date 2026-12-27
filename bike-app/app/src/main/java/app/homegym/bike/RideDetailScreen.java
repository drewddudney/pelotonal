package app.homegym.bike;

import android.app.Dialog;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.view.*;
import android.widget.*;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * One saved ride up close, from History: stacked, synchronised charts of output, cadence, resistance and heart rate with a
 * scrub line (RideChartView), beside the zone points, totals, time in heart zones and how it compares with the rider's
 * last ride like it. Full screen over the shell; Back closes it. The ride keeps recording underneath if one is going.
 * A ride without a chart shows its totals and says plainly that there is none.
 */
final class RideDetailScreen {
    private RideDetailScreen(){}
    /** The page's left edge and the side column's width, in design px (Ui.m). */
    private static final int EDGE=72,SIDE=600;

    static void open(MainActivity a,JSONObject ride){
        Ui u=a.u;
        Dialog dialog=new Dialog(a,android.R.style.Theme_Material_NoActionBar);
        LinearLayout root=u.column();root.setBackgroundColor(BG);
        RideTrace trace=RideTraceKeeper.read(a,ride.optString("id"));
        root.addView(topBar(a,ride,dialog::dismiss));
        LinearLayout body=u.row();body.setGravity(Gravity.TOP);body.setPadding(u.m(EDGE),u.m(24),u.m(48),0);
        LinearLayout charts=u.column();charts.setPadding(0,0,u.m(48),u.m(36));
        TextView hint=u.caption(trace!=null?"Drag to inspect.":"");
        if(trace!=null){
            boolean valid=HistoryScreen.measured(ride);
            double avg=valid?ride.optDouble("work_joules",0)*1000/Math.max(1,ride.optDouble("measured_ms",1)):Double.NaN;
            RideChartView chart=new RideChartView(a,trace,avg,ride.optDouble("max_watts",Double.NaN));
            chart.accent(riderColor(ride.optString("rider")));
            chart.setScrubListener(p->hint.setText(p<0?"Drag to inspect.":"At "+Ui.clock(p*RideTrace.STEP_MS)+" of "+Ui.clock(trace.durationMs)));
            charts.addView(chart,new LinearLayout.LayoutParams(-1,0,1));charts.addView(u.space(12));charts.addView(Ui.fit(hint,11));
        }else charts.addView(noChart(a),new LinearLayout.LayoutParams(-1,0,1));
        body.addView(charts,new LinearLayout.LayoutParams(0,-1,1));
        body.addView(u.rule());
        ScrollView side=new ScrollView(a);side.setVerticalScrollBarEnabled(false);side.setOverScrollMode(View.OVER_SCROLL_NEVER);
        side.addView(side(a,ride,trace));
        body.addView(side,new LinearLayout.LayoutParams(u.m(SIDE),-1));
        root.addView(body,new LinearLayout.LayoutParams(-1,0,1));
        dialog.setContentView(root);
        Window w=dialog.getWindow();
        if(w!=null){Studio.fullScreen(w);w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));w.setLayout(-1,-1);w.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);w.setWindowAnimations(0);}
        dialog.show();if(w!=null)w.setLayout(-1,-1);
        if(Ui.motion()){root.setAlpha(0f);root.setTranslationY(a.dp(18));root.animate().alpha(1f).translationY(0).setDuration(260).setInterpolator(EASE).start();u.stagger((ViewGroup)side.getChildAt(0),140,50);}
    }

    /** Back, the ride's title (52 px) and when it was; the rider at the right, as the shell's top bar shows them. */
    private static View topBar(MainActivity a,JSONObject ride,Runnable close){
        Ui u=a.u;LinearLayout bar=u.row();bar.setPadding(u.m(EDGE),u.m(28),u.m(48),u.m(12));
        ImageView back=u.iconButton(R.drawable.ic_back,"Back",52,0,TEXT,close);
        LinearLayout.LayoutParams bp=new LinearLayout.LayoutParams(a.dp(52),a.dp(52));bp.leftMargin=-a.dp(12);bp.rightMargin=u.m(8);bar.addView(back,bp);
        LinearLayout titles=u.column();
        String mode=ride.optString("mode","free"),rider=ride.optString("rider");
        TextView title=HistoryScreen.title(u,ride.optString("title","Free ride"),T_PAGE,BOLD);title.setLetterSpacing(-.5f/52f);
        titles.addView(Ui.fit(title,22));titles.addView(u.space(8));
        titles.addView(Ui.fit(u.caption(HistoryScreen.when(ride,"EEEE, MMMM d  ·  h:mm a")+"  ·  "+HistoryScreen.modeLabel(mode)+"  ·  "+Ui.clock(ride.optLong("duration_ms"))),12));
        bar.addView(titles,new LinearLayout.LayoutParams(0,-2,1));bar.addView(u.space(32));
        LinearLayout who=u.row();
        who.addView(u.avatar(rider,32));who.addView(u.space(14));TextView label=u.riderLabel(rider,T_SUBHEAD);label.setMaxWidth(u.m(360));who.addView(label);
        bar.addView(who);
        return bar;
    }

    private static View noChart(MainActivity a){
        Ui u=a.u;LinearLayout box=u.column();box.setGravity(Gravity.CENTER_VERTICAL);
        box.addView(u.title("No chart for this ride"));box.addView(u.space(12));
        TextView t=u.secondary("Ride totals are still available.");
        box.addView(t,new LinearLayout.LayoutParams(u.m(720),-2));
        return box;
    }

    /** The side column: plain sections under eyebrows, whitespace between them. */
    private static View side(MainActivity a,JSONObject ride,RideTrace trace){
        Ui u=a.u;LinearLayout s=u.column();s.setPadding(u.m(48),0,0,u.m(48));
        // Only a ride's recorded zone totals score. The chart can fill gaps for the picture.
        long[] zones=zoneTimes(ride,trace);
        long points=ZoneScore.points(Household.zoneMs(ride),ride.optLong("duration_ms"));
        boolean noMax=ride.optLong("heart_ms",0)>0 && Household.zoneMs(ride)==null;
        LinearLayout pointsSection=u.column();
        int top=zones!=null?topZone(zones):0;
        pointsSection.addView(u.sectionHead("Zone points",top>0?u.status(HeartSheet.zoneColor(top),"Mostly zone "+top+" · "+Effort.ZONE_NAMES[top-1]):null));
        pointsSection.addView(u.space(8));
        TextView score=u.number(points>0?ZoneScore.text(points):"—",N_HERO);score.setTextColor(points>0?TEXT:IDLE);score.setLetterSpacing(-1/112f);
        pointsSection.addView(score,Ui.tight(score,.1f,Ui.wrap()));pointsSection.addView(u.space(18));
        pointsSection.addView(u.caption(points>0?"Time weighted by heart zone"
            :noMax?"No points: no max heart rate was set for this ride"
            :ride.optLong("heart_ms",0)>0?"No scored zone time":"No heart rate data"));
        s.addView(pointsSection);s.addView(u.space(52));

        // Totals: eyebrows over condensed numbers, three to a row.
        LinearLayout totals=u.column();totals.addView(u.sectionHead("Totals",null));totals.addView(u.space(10));
        boolean valid=HistoryScreen.measured(ride);double work=ride.optDouble("work_joules",0),measured=ride.optDouble("measured_ms",0);
        ArrayList<String[]> st=new ArrayList<>();
        st.add(new String[]{"Output",valid?String.format(Locale.US,"%.0f",work/1000):"—","kJ"});
        st.add(new String[]{"Calories",valid?Long.toString(Math.round(Effort.calories(work))):"—","kcal"});
        st.add(new String[]{"Distance",HistoryScreen.hasDistance(ride)?Ui.miles(ride.optDouble("distance_m")):"—","mi"});
        st.add(new String[]{"Ride time",Ui.clock(ride.optLong("duration_ms")),""});
        st.add(new String[]{"Avg output",valid?String.format(Locale.US,"%.0f",work*1000/Math.max(1,measured)):"—","W"});
        double peak=ride.optDouble("max_watts",0);if(!(peak>0) && trace!=null && trace.has(RideTrace.POWER_MAX))peak=trace.max(RideTrace.POWER_MAX);
        st.add(new String[]{"Max output",peak>0?String.format(Locale.US,"%.0f",peak):"—","W"});
        st.add(new String[]{"Avg cadence",valid && ride.has("average_cadence")?String.format(Locale.US,"%.0f",ride.optDouble("average_cadence")):traceAvg(trace,RideTrace.CADENCE),"rpm"});
        st.add(new String[]{"Max cadence",traceMax(trace,RideTrace.CADENCE),"rpm"});
        st.add(new String[]{"Avg resistance",traceAvg(trace,RideTrace.RESISTANCE),""});
        st.add(new String[]{"Max resistance",traceMax(trace,RideTrace.RESISTANCE),""});
        boolean heart=ride.optLong("heart_ms",0)>0;
        st.add(new String[]{"Avg heart rate",heart?Long.toString(ride.optLong("average_heart")):traceAvg(trace,RideTrace.HEART),"bpm"});
        st.add(new String[]{"Max heart rate",heart?Long.toString(ride.optLong("max_heart")):traceMax(trace,RideTrace.HEART),"bpm"});
        totals.addView(HistoryScreen.grid(u,st,3));
        s.addView(totals);s.addView(u.space(52));

        // Time in heart rate zones: a 6 px bar per zone, its time at the end.
        LinearLayout zoneSection=u.column();zoneSection.addView(u.sectionHead("Time in heart rate zones",null));zoneSection.addView(u.space(10));
        if(zones!=null){
            long total=0,most=1;for(long z:zones){total+=z;most=Math.max(most,z);}
            for(int z=5;z>=1;z--){
                LinearLayout r=u.row();r.setPadding(0,u.m(10),0,u.m(10));
                boolean any=zones[z-1]>0;
                LinearLayout name=u.row();
                name.addView(u.text("Z"+z,sp(22),any?TEXT:IDLE,SEMIBOLD),new LinearLayout.LayoutParams(u.m(40),-2));
                name.addView(u.text(Effort.ZONE_NAMES[z-1],sp(22),any?SECONDARY:IDLE,REGULAR));
                r.addView(name,new LinearLayout.LayoutParams(u.m(190),-2));
                Ui.Meter m=u.meter();m.set(zones[z-1]/(float)most,HeartSheet.zoneColor(z));r.addView(m,new LinearLayout.LayoutParams(0,u.m(6),1));r.addView(u.space(20));
                TextView time=u.text(Ui.clock(zones[z-1]),sp(22),any?TEXT:IDLE,MEDIUM);time.setGravity(Gravity.END);r.addView(time,new LinearLayout.LayoutParams(u.m(72),-2));
                zoneSection.addView(r);
            }
            int max=ride.optInt("zone_max_heart",trace!=null?trace.zoneMax:0);
            zoneSection.addView(u.space(10));zoneSection.addView(u.caption(Ui.clock(total)+" recorded"+(max>0?" · Max "+max+" bpm":"")));
        }else zoneSection.addView(u.caption(ride.optLong("heart_ms",0)>0?"No max heart rate was set.":"No heart rate data."));
        s.addView(zoneSection);s.addView(u.space(52));

        // Compared with the last ride like this.
        LinearLayout compare=u.column();compare.addView(u.sectionHead("Previous ride",null));compare.addView(u.space(8));
        RideTrace.Summary me = summary(ride);
        RideTrace.Summary then = me.measured ? previous(a.house, me) : null;
        if(then!=null){
            TextView words=u.text(RideTrace.comparison(me,then),T_SUBHEAD,TEXT,MEDIUM);words.setLineSpacing(0,1.25f);compare.addView(words);compare.addView(u.space(10));
            compare.addView(u.caption("vs. "+then.title+"  ·  "+Ui.date(then.completedAtMs,"MMM d")+"  ·  "+Ui.clock(then.durationMs)));
            s.addView(compare);
        }

        if(trace!=null){
            double cover=trace.coverage(RideTrace.POWER);
            s.addView(u.space(52));
            s.addView(u.caption(String.format(Locale.US,"%.0f%% sensor coverage · 5-second samples",cover*100)));
        }
        return s;
    }
    private static String traceAvg(RideTrace t,int c){return t==null || !t.has(c)?"—":String.format(Locale.US,"%.0f",t.average(c));}
    private static String traceMax(RideTrace t,int c){return t==null || !t.has(c)?"—":Integer.toString(t.max(c));}
    private static int topZone(long[] zones){int best=0;long most=0;for(int z=0;z<5;z++)if(zones[z]>most){most=zones[z];best=z+1;}return best;}
    /** The ride's own zone summary when it has one, else counted from its chart. */
    private static long[] zoneTimes(JSONObject ride,RideTrace trace){
        JSONArray z=ride.optJSONArray("zone_ms");
        if(ride.optLong("heart_ms",0)>0 && z!=null && z.length()==5){long[] out=new long[5];for(int i=0;i<5;i++)out[i]=Math.max(0,z.optLong(i));return out;}
        return trace==null?null:trace.zoneTimes();
    }
    static RideTrace.Summary previous(Household house, RideTrace.Summary ride) {
        // Keep storage order for ties. The comparison only reads rows for this rider.
        JSONArray saved = house.readOnlyHistory();
        List<RideTrace.Summary> candidates = new ArrayList<>();
        for (int i = 0; i < saved.length(); i++) {
            JSONObject row = saved.optJSONObject(i);
            if (row != null && ride.rider.equals(row.optString("rider"))) candidates.add(summary(row));
        }
        return RideTrace.likeThis(candidates, ride);
    }

    static RideTrace.Summary summary(JSONObject r){
        boolean measured=HistoryScreen.measured(r);double work=r.optDouble("work_joules",0),ms=r.optDouble("measured_ms",0);
        return new RideTrace.Summary(r.optString("id"),r.optString("rider"),r.optString("mode","free"),r.optString("title","Free ride"),
            r.optLong("duration_ms"),r.optLong("completed_at_ms",0),measured,work,measured && ms>0?work*1000/ms:0,r.optLong("heart_ms",0)>0?r.optDouble("average_heart",0):0);
    }
}
