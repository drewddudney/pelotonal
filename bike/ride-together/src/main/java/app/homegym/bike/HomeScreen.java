package app.homegym.bike;

import android.graphics.*;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.time.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * Home with no ride going. At the left the one thing to do, as on the Tonal: a large picture, what it is and Start. At the right
 * this week with a mark for every day ridden or lifted, the month's race and the week's shared challenge.
 */
final class HomeScreen {
    private static final float RIGHT=1264, WIDTH=592;
    private final MainActivity a;private final Ui u;private final String rider;
    private final long now=System.currentTimeMillis();
    private final TextView what,readings;private final View start;
    final FrameLayout page;

    HomeScreen(MainActivity a,List<Leaderboard.Ride> rides,List<Leaderboard.Entry> month,long weekMs,long goal,boolean racing,boolean pair){
        this.a=a;u=a.u;rider=a.rider;page=new FrameLayout(a);
        TextView date=u.text(Ui.date(now,"EEEE, MMMM d"),sp(23),TERTIARY,SEMIBOLD);u.at(page,date,Studio.EDGE,44,-2,-2);
        int hour=HomeTime.at(now).getHour();
        TextView hello=u.text((hour<12?"Good morning, ":hour<18?"Good afternoon, ":"Good evening, ")+riderName(rider),sp(52),TEXT,BOLD);
        hello.setFontFeatureSettings(null);hello.setAccessibilityHeading(true);Ui.fit(hello,20);u.at(page,hello,Studio.EDGE,76,1180,68);

        View art=Studio.picture(u,Scene.RIDE,R_PICTURE,1136,.6f,.3f);u.shellLayer(art);u.at(page,art,Studio.EDGE,172,1136,560);
        FrameLayout next=part(0,740,1220,130);
        what=u.text("Free Ride",sp(40),TEXT,BOLD);what.setFontFeatureSettings(null);what.setAccessibilityHeading(true);u.at(next,what,Studio.EDGE,39,-2,-2);
        readings=u.text("",sp(24),TERTIARY,MEDIUM);readings.setSingleLine(true);readings.setEllipsize(TextUtils.TruncateAt.END);readings.setGravity(Gravity.CENTER_VERTICAL);
        readings.setPadding(u.m(16),0,u.m(16),0);u.at(next,u.tappable(readings,16,a::openMenu),Studio.EDGE-16,62,590,54);
        ImageView more=u.iconButton(R.drawable.rt_ic_more,"Ride menu",53,0,TEXT,a::openMenu);more.setBackground(u.pressable(u.shape(SURFACE,200),200));u.at(next,more,646,24,80,80);
        TextView scenic=u.button("Scenic Rides",0,Style.SECONDARY,()->ScenicScreen.browse(a));scenic.setTextSize(sp(26));scenic.setPadding(0,0,0,0);u.at(next,scenic,742,24,222,80);
        start=u.button("Start",0,Style.START,a::toggleRide);start.setContentDescription("Start "+riderName(rider)+"’s ride");u.at(next,start,980,24,220,80);

        week(part(RIGHT-12,160,WIDTH+24,300),rides,weekMs,goal);
        month(part(RIGHT-12,470,WIDTH+24,240),month,racing);
        FrameLayout low=part(RIGHT-12,736,WIDTH+24,170);
        ChallengeRules.Progress shared=pair?challenge(a):null;
        if(shared!=null)challenge(low,shared);else lastRide(low);
    }
    /** What the bike and a heart strap report now, under the name of the ride; without it the name stands beside its buttons' middle. */
    void update(boolean fresh){
        RideService ride=a.rideService;Ui.enable(start,ride!=null && !rider.isEmpty() && !a.riding());
        StringBuilder b=new StringBuilder();
        if(fresh)b.append(a.latest.cadence).append(" rpm · ").append(RideText.power(a.latest.watts)).append(" W · Resistance ").append(a.latest.resistance);
        if(ride!=null && ride.heartFresh())b.append(b.length()>0?" · ":"").append(Math.round(ride.heart.bpm)).append(" bpm");
        int show=b.length()>0?View.VISIBLE:View.INVISIBLE;if(readings.getVisibility()!=show)readings.setVisibility(show);what.setTranslationY(b.length()>0?-u.m(21):0);
        MainActivity.setText(readings,b.toString());
    }
    /** A part of the page as a layer of its own, so a new reading doesn't draw the rest again. */
    private FrameLayout part(float x,float y,float w,float h){FrameLayout f=new FrameLayout(a);u.shellLayer(f);return u.at(page,f,x,y,w,h);}
    private void words(FrameLayout into,CharSequence s,float x,float y,float w,float px,int color,String face){
        TextView t=u.text(s,sp(px),color,face);t.setSingleLine(true);t.setEllipsize(TextUtils.TruncateAt.END);u.at(into,t,x,y,w,-2);
    }

    // ---------------------------------------------------------------- This week
    private void week(FrameLayout f,List<Leaderboard.Ride> rides,long millis,long goal){
        LocalDate today=HomeTime.day(now),monday=today.with(java.time.temporal.TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));
        boolean[] rode=new boolean[7],lifted=HomeServer.lifts(a,rider,monday);double meters=0;boolean any=false,measured=false;Set<String> seen=new HashSet<>();long from=Leaderboard.weekStart(now);
        for(Leaderboard.Ride r:rides){
            if(!Leaderboard.countable(r,now) || r.completedAtMs<from || !rider.equals(r.rider) || !seen.add(r.id))continue;
            rode[HomeTime.day(r.completedAtMs).getDayOfWeek().getValue()-1]=any=true;
            if(Leaderboard.measuredDistance(r.distanceMeters,r.measuredMs,r.durationMs)){meters+=r.distanceMeters;measured=true;}
        }
        long minutes=RaceMath.savedMinutes(millis);int active=0;
        FrameLayout strip=new FrameLayout(a);
        for(int i=0;i<7;i++){
            LocalDate day=monday.plusDays(i);boolean on=day.equals(today);float x=12+i*84.6f;if(rode[i] || lifted[i])active++;
            TextView name=u.text(day.getDayOfWeek().getDisplayName(java.time.format.TextStyle.SHORT,Locale.US),sp(19),on?TEXT:TERTIARY,on?SEMIBOLD:MEDIUM);
            name.setGravity(Gravity.CENTER_HORIZONTAL);u.at(strip,name,x,16,84,-2);
            TextView n=u.text(Integer.toString(day.getDayOfMonth()),sp(27),on?ink(riderColor(rider)):day.isAfter(today)?IDLE:TEXT,on?SEMIBOLD:MEDIUM);
            n.setGravity(Gravity.CENTER);if(on)n.setBackground(u.oval(riderColor(rider)));u.at(strip,n,x+12,48,60,60);
            if(rode[i] || lifted[i])u.at(strip,new Marks(u,lifted[i],rode[i],riderColor(rider)),x,116,84,14);
        }
        // Rides that can't be read are unknown, not none.
        boolean known=a.ridesKnown;String time=known?minutes+(minutes==1?" minute":" minutes")+" this week":"Couldn’t read saved rides";
        strip.setContentDescription(time+". Open history");
        u.at(f,u.tappable(strip,24,()->a.show(MainActivity.Screen.HISTORY)),0,0,WIDTH+24,150);
        View hair=new View(a);hair.setBackgroundColor(LINE);u.at(f,hair,12,166,WIDTH,1);
        boolean reached=known && goal>0 && minutes>=goal;
        View first=stat(f,180,0,!known?"—":reached?Ui.withUnit(RideText.count(minutes),"min",sp(22),MEDIUM):RideText.count(minutes),reached?"Goal reached":goal>0?"of "+RideText.count(goal)+" min":minutes==1?"minute":"minutes",reached?GREEN:TERTIARY);
        first.setContentDescription((known?minutes+(goal>0?" of "+goal:"")+" minutes this week":time)+". "+(reached?"Goal reached. ":"")+(goal>0?"Edit goal":"Set goal"));u.tappable(first,20,a::editGoal);
        stat(f,180,1,known?Integer.toString(active):"—",known && active==1?"active day":"active days",TERTIARY);
        stat(f,180,2,known && (measured || !any)?RideText.shortMiles(meters):"—","miles",TERTIARY); // rides without a reading have no miles
    }
    /** One of three figures in a row at {@code y}, in the middle of its third, with a hairline before the second and the third. */
    private View stat(FrameLayout f,float y,int column,CharSequence value,String name,int color){
        if(column>0){View rule=new View(a);rule.setBackgroundColor(LINE);u.at(f,rule,12+column*WIDTH/3,y+22,1,70);}
        FrameLayout s=new FrameLayout(a);TextView v=u.number(value,sp(46));if("—".contentEquals(value))v.setTextColor(IDLE);v.setGravity(Gravity.CENTER_HORIZONTAL);v.setSingleLine(true);u.at(s,v,0,10,WIDTH/3,-2);
        TextView n=u.text(name,sp(22),color,MEDIUM);n.setGravity(Gravity.CENTER_HORIZONTAL);n.setSingleLine(true);u.at(s,n,0,68,WIDTH/3,-2);
        return u.at(f,s,12+column*WIDTH/3,y,WIDTH/3,112);
    }
    /** Under a day: a filled dot for a lift, an open ring for a ride, side by side when it was both. The same on every machine and phone. */
    static final class Marks extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final boolean lift,ride;private final float size,gap,line;
        Marks(Ui u,boolean lift,boolean ride,int color){super(u.context);this.lift=lift;this.ride=ride;size=u.m(11);gap=u.m(7);line=u.m(3);paint.setColor(readable(color));setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        @Override protected void onDraw(Canvas c){
            float y=getHeight()/2f,x=getWidth()/2f-(lift && ride?(size+gap)/2:0);
            if(lift){paint.setStyle(Paint.Style.FILL);c.drawCircle(x,y,size/2,paint);x+=size+gap;}
            if(ride){paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(line);c.drawCircle(x,y,(size-line)/2,paint);}
        }
    }

    // ---------------------------------------------------------------- This month
    /** The race between two, or this rider's and the best other one's place in a larger one; without a race their own month. */
    private void month(FrameLayout f,List<Leaderboard.Entry> entries,boolean race){
        Leaderboard.Metric metric=Household.raceMetric(rider,now);boolean board=Household.board(rider);
        String name=Ui.date(now,"MMMM")+(race?" Race":""),opens=board?". Open Board":". Open History";Runnable open=()->a.show(board?MainActivity.Screen.BOARD:MainActivity.Screen.HISTORY);
        View head=u.heading(name,open);head.setContentDescription(name+opens);u.at(f,head,12,8,-2,-2);
        // What's under the heading opens it too: faces, bars and figures are what a finger goes for.
        FrameLayout body=new FrameLayout(a);u.at(f,u.tappable(body,16,open),0,72,WIDTH+24,160);StringBuilder says=new StringBuilder(name);
        if(!race){
            Leaderboard.Entry me=find(entries,rider);long minutes=RaceMath.savedMinutes(me.durationMs);boolean measured=me.distanceMeters>0 || me.rideCount==0;
            String[][] all={{RideText.count(minutes),minutes==1?"minute":"minutes"},{Long.toString(me.rideCount),me.rideCount==1?"ride":"rides"},{measured?RideText.shortMiles(me.distanceMeters):"—","miles"}};
            for(int i=0;i<3;i++){
                String value=a.ridesKnown?all[i][0]:"—";stat(body,10,i,value,all[i][1],TERTIARY);
                if(!"—".equals(value))says.append(i==0?". ":", ").append(value).append(' ').append(all[i][1]);
            }
            body.setContentDescription(says+opens);return;
        }
        List<String> people=facing(entries);boolean many=Household.racers().size()>2;
        long most=1;for(String id:people)most=Math.max(most,metric.score(find(entries,id)));
        for(int i=0;i<2;i++){
            String id=people.get(i);long score=metric.score(find(entries,id));float y=14+i*80;
            TextView face=u.avatar(id,37);u.at(body,face,12,y,56,56);
            int rank=find(entries,id).rank;
            words(body,many && rank>0?Ui.emphasis(riderName(id),TEXT,SEMIBOLD,"  "+BoardScreen.place(rank)):riderName(id),88,y,300,26,many?TERTIARY:TEXT,many?MEDIUM:SEMIBOLD);
            Ui.Meter bar=u.meter();bar.set(score/(float)most,riderColor(id));u.at(body,bar,88,y+41,516,8);
            // Calories come from each iPhone, not from the rides: none yet means they weren't shared.
            boolean known=metric==Leaderboard.Metric.CALORIES?score>0:a.ridesKnown;if(known)says.append(i==0?". ":", ").append(riderName(id)).append(' ').append(RaceText.words(metric,score));
            TextView value=u.number(known?BoardScreen.figure(RaceText.words(metric,score),sp(22)):"—",sp(34));if(!known)value.setTextColor(IDLE);value.setSingleLine(true);u.end(body,value,12,y-8,-2,-2);
        }
        body.setContentDescription(says+opens);
    }
    /** The two who stand here, always in the same order: the pair, or in a larger race this rider and the best of the others. */
    private List<String> facing(List<Leaderboard.Entry> entries){
        List<String> all=Household.racers();if(all.size()==2)return all;
        for(Leaderboard.Entry e:entries)if(!e.rider.equals(rider))return Arrays.asList(rider,e.rider);
        return all;
    }
    private static Leaderboard.Entry find(List<Leaderboard.Entry> entries,String id){
        for(Leaderboard.Entry e:entries)if(id.equals(e.rider))return e;
        return new Leaderboard.Entry(id);
    }

    // ---------------------------------------------------------------- What's shared, or the last ride
    /** This week's shared challenge while it's open, else the first of the week; null when there are none, or the rides that count can't be read. */
    static ChallengeRules.Progress challenge(MainActivity a){
        if(!a.ridesKnown)return null;
        ChallengeRules.Result week=ChallengeCenter.current(a,System.currentTimeMillis());
        if(week.progress.isEmpty())return null;
        for(ChallengeRules.Progress p:week.progress)if(ChallengeRules.COOP.equals(p.challenge.kind) && !"done".equals(p.status))return p;
        return week.progress.get(0);
    }
    private void challenge(FrameLayout f,ChallengeRules.Progress now){
        Runnable open=()->ChallengeViews.showSheet(a);boolean done=now.percent>=100;
        View head=u.heading("Challenges",open);head.setContentDescription("Weekly challenges");u.at(f,head,12,8,-2,-2);
        FrameLayout row=new FrameLayout(a);u.at(row,new Ui.Ring(a,u.m(6)).set(now.percent/100f,0,done?GREEN:riderColor(rider)),12,10,56,56);
        if(done)u.at(row,u.glyph(R.drawable.ic_check,GREEN,28),26,24,28,28);
        words(row,now.challenge.title,88,8,516,26,TEXT,SEMIBOLD);words(row,ChallengeViews.compact(now),88,42,516,22,TERTIARY,MEDIUM);
        row.setContentDescription("Weekly challenges. "+ChallengeViews.summary(now));u.at(f,u.tappable(row,16,open),0,76,WIDTH+24,76);
    }
    private void lastRide(FrameLayout f){
        List<org.json.JSONObject> all=a.house.rides(rider);if(all.isEmpty())return;
        org.json.JSONObject last=all.get(0);Runnable open=()->RideDetailScreen.open(a,last);long at=last.optLong("completed_at_ms");
        u.at(f,u.heading("Last Ride",open),12,8,-2,-2);
        FrameLayout row=new FrameLayout(a);String title=Ui.cleanTitle(RideText.title(last.optString("title","Free ride"))),facts=(at>0?Ui.date(at,"EEEE, MMMM d")+" · ":"")+RideText.hours(last.optLong("duration_ms"));
        words(row,title,12,8,WIDTH,26,TEXT,SEMIBOLD);words(row,facts,12,42,WIDTH,22,TERTIARY,MEDIUM);
        row.setContentDescription("Last ride. "+title+", "+facts);u.at(f,u.tappable(row,16,open),0,76,WIDTH+24,76);
    }
}
