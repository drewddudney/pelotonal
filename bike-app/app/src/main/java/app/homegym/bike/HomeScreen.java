package app.homegym.bike;

import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.time.Instant;
import java.util.*;
import static app.homegym.bike.Ui.*;

/** The lobby. One primary action, then the rider's actual week, month and most recent effort. */
final class HomeScreen {
    private final MainActivity a;
    private final Ui u;
    private final long now=System.currentTimeMillis();
    private final String rider;
    private final TextView start,readings;
    final LinearLayout page;

    HomeScreen(MainActivity a,List<Leaderboard.Ride> rides,List<Leaderboard.Entry> month,
               long weekMs,long goal,boolean pair){
        this.a=a;u=a.u;rider=a.rider;
        page=u.column();
        FrameLayout landscape=Studio.scene(u,"ride");
        LinearLayout copy=u.column();
        copy.setGravity(Gravity.CENTER_VERTICAL);
        copy.setPadding(u.m(94),0,0,u.m(12));
        TextView date=u.eyebrow(Ui.date(now,"EEEE, MMMM d"));
        date.setTextColor(SECONDARY);
        copy.addView(date,Ui.wrap());
        copy.addView(u.space(14));
        copy.addView(Studio.headline(u,"Free ride",116),Ui.wrap());
        copy.addView(u.space(42));
        LinearLayout row=u.row();
        start=u.button("Start ride",R.drawable.ic_play,Style.START,a::toggleRide);
        start.setTextSize(sp(29));
        row.addView(start,new LinearLayout.LayoutParams(u.m(288),u.m(86)));
        row.addView(Studio.gap(u,22));
        TextView scenic=u.button("Scenic rides",0,Style.SECONDARY,()->ScenicScreen.browse(a));
        scenic.setBackground(u.pressable(u.outline(0x42000000,0x77ffffff,42),42));
        row.addView(scenic,new LinearLayout.LayoutParams(u.m(242),u.m(86)));
        row.addView(Studio.gap(u,20));
        row.addView(u.iconButton(R.drawable.ic_more,"Ride menu",54,0,SECONDARY,a::openMenu));
        copy.addView(row,Ui.wrap());
        landscape.addView(copy,new FrameLayout.LayoutParams(-2,-1,Gravity.START));
        readings=u.text("",sp(24),TEXT,MEDIUM);
        readings.setPadding(u.m(24),u.m(16),u.m(24),u.m(16));
        readings.setBackground(u.shape(0xb708090b,30));
        u.tappable(readings,30,a::openMenu);
        FrameLayout.LayoutParams live=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.END);
        live.bottomMargin=u.m(28);live.rightMargin=a.padR();landscape.addView(readings,live);
        page.addView(landscape,new LinearLayout.LayoutParams(-1,0,1));
        LinearLayout footer=u.row();
        footer.setGravity(Gravity.TOP);
        footer.setPadding(a.padL(),u.m(38),a.padR(),u.m(50));
        View week=week(rides,weekMs,goal);
        View board=board(month,pair);
        View extra=pair?challenge(a):null;
        if(extra==null)extra=lastRide();
        section(footer,week,0,52,1.10f);
        footer.addView(u.rule());
        section(footer,board,52,extra==null?0:52,1.12f);
        if(extra!=null){
            footer.addView(u.rule());
            section(footer,extra,52,0,1);
        }
        page.addView(footer,new LinearLayout.LayoutParams(-1,u.m(294)));
        u.enter(copy,15);
        u.enter(footer,95);
    }

    void update(boolean fresh){
        RideService service=a.rideService;
        Ui.enable(start,service!=null && !rider.isEmpty() && !a.riding());
        boolean pulse=service!=null && service.heartFresh();
        boolean auto=service!=null && service.resistance.enabled;
        String text=fresh?a.latest.cadence+" rpm   ·   "+Math.round(a.latest.watts)+" W   ·   "+a.latest.resistance+" resistance":"";
        if(pulse)text+=(text.isEmpty()?"":"   ·   ")+Math.round(service.heart.bpm)+" bpm";
        if(auto)text+=(text.isEmpty()?"":"   ·   ")+"Auto";
        readings.setVisibility(text.isEmpty()?View.GONE:View.VISIBLE);
        MainActivity.setText(readings,text);
    }

    private void section(LinearLayout parent,View v,int left,int right,float weight){
        v.setPadding(u.m(left),0,u.m(right),0);
        parent.addView(v,new LinearLayout.LayoutParams(0,-1,weight));
    }

    static LinearLayout heading(Ui u,String title,View action){
        LinearLayout row=u.row();
        TextView t=Studio.headline(u,title,30);
        t.setLetterSpacing(-.012f);
        row.addView(t,Ui.weight(1));
        row.addView(action);
        row.setMinimumHeight(u.m(54));
        return row;
    }

    private View week(List<Leaderboard.Ride> rides,long millis,long goal){
        LinearLayout col=u.column();
        col.addView(heading(u,"This week",u.quietLink(goal>0?"Edit goal":"Set goal",a::editGoal)));
        col.addView(u.space(20));
        LinearLayout body=u.row();
        long minutes=RaceMath.savedMinutes(millis);
        LinearLayout total=u.column();
        TextView score=u.number(Long.toString(minutes),sp(78));
        Ui.fit(score,26);
        total.addView(score,Ui.tight(score,.08f,new LinearLayout.LayoutParams(-1,-2)));
        total.addView(u.space(8));
        total.addView(u.caption(goal>0?"of "+goal+" min":minutes==1?"minute":"minutes"));
        if(goal>0){
            total.addView(u.space(11));
            total.addView(u.meter().set(Math.min(1,minutes/(float)goal),riderColor(rider)));
        }
        body.addView(total,new LinearLayout.LayoutParams(u.m(123),-2));
        body.addView(Studio.gap(u,26));
        long[] days=new long[7];
        long monday=Leaderboard.weekStart(now);
        Set<String> seen=new HashSet<>();
        for(Leaderboard.Ride ride:rides){
            if(!Leaderboard.countable(ride,now) || ride.completedAtMs<monday || !rider.equals(ride.rider) || !seen.add(ride.id))continue;
            days[day(ride.completedAtMs)]+=ride.durationMs;
        }
        long max=1;
        for(long value:days)max=Math.max(max,value);
        for(int i=0;i<7;i++){
            LinearLayout tick=u.column();
            tick.setGravity(Gravity.CENTER_HORIZONTAL);
            int color=days[i]>0?riderColor(rider):i==day(now)?TERTIARY:DARK_EDGE;
            FrameLayout track=new FrameLayout(a);
            View mark=new View(a);
            mark.setBackground(u.shape(color,5));
            track.addView(mark,new FrameLayout.LayoutParams(u.m(16),u.m(8+70*days[i]/(float)max),Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL));
            tick.addView(track,new LinearLayout.LayoutParams(-1,u.m(78)));
            tick.addView(u.space(14));
            tick.addView(u.text("MTWTFSS".substring(i,i+1),sp(18),i==day(now)?TEXT:TERTIARY,SEMIBOLD),Ui.wrap());
            body.addView(tick,Ui.weight(1));
        }
        body.setContentDescription(minutes+" minutes this week. Open history");
        col.addView(u.tappable(body,10,()->a.show(MainActivity.Screen.HISTORY)));
        return col;
    }

    private static int day(long time){return Instant.ofEpochMilli(time).atZone(HomeTime.zone()).getDayOfWeek().getValue()-1;}

    private View board(List<Leaderboard.Entry> entries,boolean pair){
        LinearLayout col=u.column();
        boolean points=Household.profiles().raceMetric(rider)==Leaderboard.Metric.POINTS;
        col.addView(heading(u,Ui.date(now,"MMMM")+(pair?" race":""),u.glyph(R.drawable.ic_chevron,TERTIARY,22)));
        col.addView(u.space(20));
        LinearLayout matchup=u.row();
        List<String> people=Household.pair();
        if(pair && people.size()==2){
            for(String id:people){
                if(matchup.getChildCount()>0){
                    TextView vs=u.text("vs",sp(21),TERTIARY,SEMIBOLD);
                    vs.setGravity(Gravity.CENTER);
                    matchup.addView(vs,new LinearLayout.LayoutParams(u.m(56),-2));
                }
                LinearLayout person=u.row();
                person.addView(u.avatar(id,45));person.addView(Studio.gap(u,18));
                LinearLayout values=u.column();
                values.addView(u.riderLabel(id,sp(21)));
                values.addView(u.space(5));
                Leaderboard.Entry e=find(entries,id);
                TextView score=u.number(Ui.withUnit(points?ZoneScore.text(e.points):Ui.miles(e.distanceMeters),
                        points?"pts":"mi",sp(19),REGULAR),sp(48));
                values.addView(Ui.fit(score,17));
                person.addView(values,Ui.weight(1));
                matchup.addView(person,Ui.weight(1));
            }
        }else{
            Leaderboard.Entry me=find(entries,rider);
            matchup.addView(stat(Ui.miles(me.distanceMeters),"miles"),Ui.weight(1));
            matchup.addView(stat(Long.toString(me.rideCount),me.rideCount==1?"ride":"rides"),Ui.weight(1));
            matchup.addView(stat(Long.toString(RaceMath.savedMinutes(me.durationMs)),"min"),Ui.weight(1));
        }
        col.addView(matchup,new LinearLayout.LayoutParams(-1,u.m(118)));
        col.setContentDescription("Monthly standings. Open Board");
        return u.tappable(col,12,()->a.show(MainActivity.Screen.BOARD));
    }

    private View stat(String value,String label){
        LinearLayout col=u.column();
        col.addView(Ui.fit(u.number(value,sp(60)),20));col.addView(u.space(6));col.addView(u.caption(label));
        return col;
    }

    private static Leaderboard.Entry find(List<Leaderboard.Entry> entries,String id){
        for(Leaderboard.Entry entry:entries)if(id.equals(entry.rider))return entry;
        return new Leaderboard.Entry(id);
    }

    static View challenge(MainActivity a){
        Ui u=a.u;
        ChallengeRules.Result week=ChallengeCenter.current(a,System.currentTimeMillis());
        if(week.progress.isEmpty())return null;
        ChallengeRules.Progress selected=week.progress.get(0);
        for(ChallengeRules.Progress item:week.progress){
            if(ChallengeRules.COOP.equals(item.challenge.kind) && !"done".equals(item.status)){selected=item;break;}
        }
        LinearLayout c=u.column();
        c.addView(heading(u,"Challenges",u.glyph(R.drawable.ic_chevron,TERTIARY,22)));
        c.addView(u.space(25));
        LinearLayout body=u.row();
        FrameLayout ring=new FrameLayout(a);
        ring.addView(new Ui.Ring(a,u.m(8)).set(selected.percent/100f,0,selected.percent>=100?GREEN:GOLD),new FrameLayout.LayoutParams(-1,-1));
        ring.addView(u.glyph(selected.percent>=100?R.drawable.ic_check:R.drawable.ic_flag,selected.percent>=100?GREEN:GOLD,34),
                new FrameLayout.LayoutParams(u.m(34),u.m(34),Gravity.CENTER));
        body.addView(ring,new LinearLayout.LayoutParams(u.m(96),u.m(96)));
        body.addView(Studio.gap(u,24));
        LinearLayout text=u.column();
        text.addView(Studio.lines(u,selected.challenge.title,25,TEXT,SEMIBOLD,2,20));text.addView(u.space(12));
        text.addView(u.caption(ChallengeViews.compact(selected)));
        body.addView(text,Ui.weight(1));
        c.addView(body);
        c.setContentDescription("Weekly challenges. "+ChallengeViews.summary(selected));
        return u.tappable(c,12,()->ChallengeViews.showSheet(a));
    }

    private View lastRide(){
        List<org.json.JSONObject> list=a.house.rides(rider);
        if(list.isEmpty())return null;
        org.json.JSONObject recent=list.get(0);
        LinearLayout col=u.column();
        col.addView(heading(u,"Last ride",u.glyph(R.drawable.ic_chevron,TERTIARY,22)));
        col.addView(u.space(22));
        col.addView(Studio.lines(u,recent.optString("title","Free ride"),27,TEXT,SEMIBOLD,2,21));
        col.addView(u.space(12));
        long at=recent.optLong("completed_at_ms");
        col.addView(u.caption((at>0?Ui.date(at,"MMM d")+" · ":"")+Ui.clock(recent.optLong("duration_ms"))));
        return u.tappable(col,12,()->RideDetailScreen.open(a,recent));
    }
}
