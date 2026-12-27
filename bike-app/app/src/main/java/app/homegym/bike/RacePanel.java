package app.homegym.bike;

import android.animation.ValueAnimator;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.*;
import android.view.*;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/** Monthly standings, the current ride and the weekly goal. A prize shows only when the home server sets one. */
final class RacePanel {
    final ScrollView view;
    private final Context c;private final Ui u;private final EdgeDrawers.Host host;private final Household house;
    private final TextView title,prize,gap,gapNote,weekValue,weekNote;
    private final Row[] rows;
    private final Bar weekBar;
    // Saved standings, recomputed only when the saved history changes (or a minute passes, for the week and month edges).
    private String historySeen;private long computedAt;
    private List<Leaderboard.Entry> monthly=Collections.emptyList(),weekly=Collections.emptyList();

    /** Each row separates the saved score from the current ride. */
    private final class Row {
        final String rider;final TextView name,amount,note;final Bar bar;
        Row(String rider){
            this.rider=rider;
            name=u.riderLabel(rider,T_SUBHEAD);amount=u.number("—",N_MEDIUM);
            note=u.text("",sp(20),TERTIARY,REGULAR);bar=new Bar(c);
        }
        View build(){
            LinearLayout col=u.column();
            LinearLayout top=u.row();top.setGravity(Gravity.BOTTOM);
            top.addView(name,Ui.weight(1));top.addView(u.space(14));top.addView(amount);
            col.addView(top);col.addView(u.space(12));
            col.addView(bar,new LinearLayout.LayoutParams(-1,u.m(6)));col.addView(u.space(14));
            col.addView(note);
            return col;
        }
    }

    RacePanel(Context c,Ui u,EdgeDrawers.Host host){
        this.c=c;this.u=u;this.host=host;house=new Household(c.getSharedPreferences("household",Context.MODE_PRIVATE));
        LinearLayout page=u.column();page.setPadding(u.m(48),u.m(56),u.m(48),u.m(48));
        // Head: "October race", then the stake and days left in gold.
        title=u.title("");page.addView(title);page.addView(u.space(10));
        prize=u.text("",sp(22),GOLD,SEMIBOLD);page.addView(prize);
        page.addView(u.space(52));
        // One row per rider, in the board's usual order, so rows never swap places mid-ride.
        List<String> participants=Household.boardFor(Household.current(house.prefs));
        rows=new Row[participants.size()];
        for(int i=0;i<rows.length;i++){rows[i]=new Row(participants.get(i));if(i>0)page.addView(u.space(36));page.addView(rows[i].build());}
        page.addView(u.space(40));
        // The gap, in one line (the points in gold, as on Home), and what it means.
        gap=u.text("",T_TITLE,TEXT,MEDIUM);page.addView(gap);page.addView(u.space(10));
        gapNote=u.caption("");page.addView(gapNote);
        page.addView(u.space(48));page.addView(u.divider());page.addView(u.space(32));
        // This week: minutes against the goal, the bar with this ride as its white end.
        page.addView(u.sectionHead("This week",null));page.addView(u.space(4));
        weekValue=u.number("0",N_HERO);weekValue.setLetterSpacing(-1/112f);page.addView(weekValue,Ui.tight(weekValue,.1f,new LinearLayout.LayoutParams(-1,-2)));
        page.addView(u.space(22));
        weekBar=new Bar(c);page.addView(weekBar,new LinearLayout.LayoutParams(-1,u.m(6)));page.addView(u.space(16));
        weekNote=u.caption("");page.addView(weekNote);
        view=new ScrollView(c);view.setVerticalScrollBarEnabled(false);view.setOverScrollMode(View.OVER_SCROLL_NEVER);view.setClipToPadding(false);
        view.addView(page,new FrameLayout.LayoutParams(-1,-2));
    }
    /** Sets text only when the words change (refresh runs once a second). */
    private static void put(TextView t,CharSequence s){if(!s.toString().contentEquals(t.getText()))t.setText(s);}

    /** The panel is opening: fresh numbers, and the bars fill from empty. */
    void opening(){refresh();for(Row r:rows)r.bar.grow();weekBar.grow();}
    /** Cheap enough for once a second: the saved standings are cached; only this ride's numbers are new. */
    void refresh(){
        long now=System.currentTimeMillis();
        SharedPreferences prefs=house.prefs;String history=prefs.getString("history","[]");
        if(!history.equals(historySeen) || now-computedAt>60000){
            historySeen=history;computedAt=now;ArrayList<Leaderboard.Ride> rides=house.scores();
            monthly=Leaderboard.calculate(rides,Household.boardFor(Household.current(prefs)),Leaderboard.Metric.POINTS,
                    Leaderboard.Period.MONTH,now,ChallengeCenter.monthBonus(c,now));
            weekly=Leaderboard.calculate(rides,Household.riders(),Leaderboard.Metric.TIME,Leaderboard.Period.WEEK,now);
        }
        RideService ride=host.ride();
        String me=ride!=null?ride.rider:Household.current(prefs);
        boolean unfinished=ride!=null && (ride.engine.active || ride.engine.durationMs>0);
        long liveMs=unfinished?ride.engine.durationMs:0;
        Leaderboard.Metric metric=Household.profiles().raceMetric(me);
        long live=unfinished?RaceMath.liveScore(metric,ride.engine):0;
        int mine=riderColor(me);

        put(title,Ui.date(now,"MMMM")+(metric==Leaderboard.Metric.POINTS?" race":" distance"));
        put(prize,(house.prizeOn(me,now)?Ui.money(house.monthlyDollars())+" · ":"")+RaceMath.daysLeftText(now));
        LinkedHashMap<String,Long> saved=new LinkedHashMap<>();long highest=0;
        for(Leaderboard.Entry e:monthly){
            long score=metric.score(e);
            saved.put(e.rider,score);
            highest=Math.max(highest,score+(e.rider.equals(me)?live:0));
        }

        for(Row r:rows){
            Leaderboard.Entry e=entry(monthly,r.rider);
            long score=metric.score(e),extra=r.rider.equals(me)?live:0;
            put(r.amount,BoardScreen.figure(BoardScreen.score(metric,e),sp(22)));
            r.amount.setTextColor(score>0?TEXT:IDLE);
            float[] f=RaceMath.bar(score,extra,highest);
            r.bar.colors(riderColor(r.rider),TEXT);r.bar.set(f[0],f[1]);
            if(extra>0){
                String amount=metric==Leaderboard.Metric.POINTS?ZoneScore.text(extra)+" pts":RaceMath.miles(extra)+" mi";
                put(r.note,Ui.emphasis("+"+amount,TEXT,SEMIBOLD," this ride"));
            }else put(r.note,e.rideCount+(e.rideCount==1?" ride":" rides"));
        }

        put(gap,highest>0?MainActivity.raceLine(me,saved,live):"");
        boolean unscored=metric==Leaderboard.Metric.POINTS && house.zoneMaxHeart(me)==0;
        put(gapNote,unscored?"Set "+riderName(me)+"’s max heart rate to earn points.":live>0?"Includes this ride":"");

        long goal=house.goalMinutes(me),savedMs=entry(weekly,me).durationMs;
        long savedMin=RaceMath.savedMinutes(savedMs),liveMin=RaceMath.liveMinutes(liveMs);
        put(weekValue,Ui.withUnit(Long.toString(savedMin+liveMin),goal>0?"  of "+goal+" min":"  min",sp(28),REGULAR));
        float[] arcs=RaceMath.goalArcs(goal,savedMs,liveMs);weekBar.colors(mine,TEXT);weekBar.set(arcs[0],arcs[1]);
        long togo=RaceMath.goalLeft(goal,savedMs,liveMs);
        weekBar.setVisibility(goal>0?View.VISIBLE:View.GONE);
        String state=goal<=0?"No weekly goal set":savedMin>=goal?"Goal reached":RaceMath.goalByThisRide(goal,savedMs,liveMs)?"Goal reached with this ride":togo+" min to go";
        put(weekNote,liveMin>0?"+"+liveMin+" min this ride · "+state:state);
    }
    private static Leaderboard.Entry entry(List<Leaderboard.Entry> list,String rider){for(Leaderboard.Entry e:list)if(e.rider.equals(rider))return e;return new Leaderboard.Entry(rider);}

    /**
     * A 6 px bar on a LINE track: saved progress in the rider's colour, then this ride after a small gap in white (at least a
     * short nub, so it always shows; its exact amount is in the words beneath). Changes ease over 500 ms; it fills from empty on
     * opening.
     */
    static final class Bar extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final RectF rect=new RectF();private final Path clip=new Path();
        private float saved,live,fromSaved,fromLive,shownSaved,shownLive;private int color=TEXT,bright=TEXT;
        private ValueAnimator anim;
        Bar(Context c){super(c);setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        void colors(int color,int bright){if(color==this.color && bright==this.bright)return;this.color=color;this.bright=bright;invalidate();}
        void set(float saved,float live){
            if(saved==this.saved && live==this.live)return;
            this.saved=saved;this.live=live;ease(500,shownSaved,shownLive);
        }
        void grow(){ease(700,0,0);}
        private void ease(long ms,float fromS,float fromL){
            if(anim!=null)anim.cancel();fromSaved=fromS;fromLive=fromL;
            if(!motion() || !isAttachedToWindow()){shownSaved=saved;shownLive=live;invalidate();return;}
            ValueAnimator a=ValueAnimator.ofFloat(0f,1f);anim=a;a.setDuration(ms);a.setInterpolator(EASE);
            a.addUpdateListener(x->{float t=(float)x.getAnimatedValue();shownSaved=fromSaved+(saved-fromSaved)*t;shownLive=fromLive+(live-fromLive)*t;invalidate();});
            a.start();
        }
        @Override protected void onDraw(Canvas canvas){
            float w=getWidth(),h=getHeight(),r=h/2;
            rect.set(0,0,w,h);paint.setColor(LINE);canvas.drawRoundRect(rect,r,r,paint);
            int saveCount=canvas.save();clip.reset();clip.addRoundRect(rect,r,r,Path.Direction.CW);canvas.clipPath(clip);
            float x=shownSaved*w,live=shownLive>0?Math.max(shownLive*w,h*2):0,gap=x>0 && live>0?Math.max(2,h/2):0;
            if(x+gap+live>w)x=Math.max(0,w-gap-live);
            if(x>0){paint.setColor(color);rect.set(0,0,x,h);canvas.drawRect(rect,paint);}
            if(live>0){paint.setColor(bright);rect.set(x+gap,0,Math.min(w,x+gap+live),h);canvas.drawRect(rect,paint);}
            canvas.restoreToCount(saveCount);
        }
    }
}
