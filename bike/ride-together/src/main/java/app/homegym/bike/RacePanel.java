package app.homegym.bike;

import android.animation.ValueAnimator;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.*;
import android.os.SystemClock;
import android.view.*;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The month's race beside a ride: everybody's picture and total with this ride's part in white, the distance between them in one
 * sentence, and the week's minutes as a ring.
 */
final class RacePanel {
    /** Mockup px: the week's ring. */
    private static final int RING=232;
    final ScrollView view;
    private final Context c;private final Ui u;private final EdgeDrawers.Host host;private final Household house;
    // Built when the panel opens, again only when other people stand here or their names or pictures changed.
    private List<String> riders=Collections.emptyList();private RiderProfiles profiles;private Race rules;private int photos;
    private TextView title,prize,gap,weekValue,weekOf,weekLive,weekNote;private Row[] rows;private FrameLayout week;private Fill weekRing;
    // Saved standings, recomputed only when the saved history changes (or a minute passes, for the week and month edges).
    private String historySeen,caloriesSeen;private Leaderboard.Metric metricSeen;private long computedAt;private CalorieRace race;private boolean readable=true;
    private List<Leaderboard.Entry> monthly=Collections.emptyList(),weekly=Collections.emptyList();

    /** One rider: two have large amounts under their names, more stand closer together with the amount at the end. */
    private final class Row {
        final String rider;final TextView amount,note;final Fill bar=new Fill(c,0);final LinearLayout view=u.column();
        Row(String rider,boolean large){
            this.rider=rider;amount=u.number("—",sp(large?54:42));note=u.text("",sp(large?24:22),TERTIARY,MEDIUM);note.setSingleLine(true);note.setEllipsize(android.text.TextUtils.TruncateAt.END);
            LinearLayout top=u.row(),words=u.column();top.setBaselineAligned(false);top.addView(u.avatar(rider,large?64:48));top.addView(u.space(large?24:20));
            words.addView(u.riderLabel(rider,sp(large?28:26)));words.addView(u.space(large?12:4));top.addView(words,Ui.weight(1));
            // The tight line ends at the digits; a comma hangs below it.
            if(large){words.addView(amount,Ui.tight(amount,.05f,Ui.lp(-1,-2)));top.setClipChildren(false);view.setClipChildren(false);}
            else{words.addView(note);top.addView(u.space(16));top.addView(amount);}
            view.addView(top);view.addView(u.space(large?22:16));view.addView(bar,new LinearLayout.LayoutParams(-1,u.m(large?14:10)));
            if(large){view.addView(u.space(12));view.addView(note);}
        }
    }

    RacePanel(Context c,Ui u,EdgeDrawers.Host host){
        this.c=c;this.u=u;this.host=host;house=new Household(c.getSharedPreferences("household",Context.MODE_PRIVATE));
        view=new ScrollView(c);view.setVerticalScrollBarEnabled(false);view.setOverScrollMode(View.OVER_SCROLL_NEVER);
    }
    /** Who is riding, or would be. */
    private String me(RideService ride){return ride!=null?ride.rider:Household.current(house.prefs);}
    /** Whether there's anything to open it for: not in a home without a race. */
    boolean due(){return Household.board(me(host.ride()));}
    private void build(){
        boolean large=riders.size()<3;int room=large?40:26; // two have more room around them
        LinearLayout page=u.column();page.setPadding(u.m(56),u.m(large?56:44),u.m(56),u.m(large?56:40));
        title=u.title("");title.setTextSize(sp(44));page.addView(title);page.addView(u.space(6));
        prize=u.text("",sp(24),TERTIARY,MEDIUM);page.addView(prize);page.addView(u.space(room+4));
        // In the home's usual order, so rows never swap places mid-ride.
        rows=new Row[riders.size()];
        for(int i=0;i<rows.length;i++){rows[i]=new Row(riders.get(i),large);if(i>0)page.addView(u.space(room));page.addView(rows[i].view);}
        page.addView(u.space(room));
        gap=u.text("",sp(34),TEXT,SEMIBOLD);gap.setPadding(0,0,0,u.m(room));page.addView(gap);
        page.addView(u.divider());page.addView(u.space(room));
        // This week: a ring that fills to the goal, this ride as its white end.
        LinearLayout r=u.row(),sum=u.column(),words=u.column();r.setBaselineAligned(false);week=new FrameLayout(c);weekRing=new Fill(c,u.m(24));
        week.addView(weekRing,new FrameLayout.LayoutParams(-1,-1));sum.setGravity(Gravity.CENTER_HORIZONTAL);
        weekValue=u.number("0",sp(72));weekOf=u.text("",sp(22),TERTIARY,MEDIUM);sum.addView(weekValue,Ui.tight(weekValue,.05f,Ui.wrap()));sum.addView(u.space(10));sum.addView(weekOf,Ui.wrap());
        week.addView(sum,new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER));r.addView(week,new LinearLayout.LayoutParams(u.m(RING),u.m(RING)));r.addView(u.space(32));
        words.addView(u.heading("This Week"));weekLive=u.text("",sp(24),TERTIARY,MEDIUM);weekLive.setPadding(0,u.m(12),0,0);words.addView(weekLive);
        weekNote=u.text("",sp(24),TERTIARY,MEDIUM);weekNote.setPadding(0,u.m(6),0,0);words.addView(weekNote);r.addView(words,Ui.weight(1));page.addView(r);
        view.removeAllViews();view.addView(page,new FrameLayout.LayoutParams(-1,-2));
    }
    /** Sets text only when the words change (refresh runs once a second). A line without words takes no room. */
    private static void put(TextView t,CharSequence s){
        if(!s.toString().contentEquals(t.getText()))t.setText(s);
        int shown=s.length()>0?View.VISIBLE:View.GONE;if(t.getVisibility()!=shown)t.setVisibility(shown);
    }

    /** The panel is opening: fresh numbers, and the bars fill from empty. */
    void opening(){
        // A month that counts calories is only between the ones who share theirs.
        String me=me(host.ride());List<String> now=Household.raceMetric(me,System.currentTimeMillis())==Leaderboard.Metric.CALORIES?Household.racers():Household.boardFor(me);
        if(!now.equals(riders) || profiles!=Household.profiles() || rules!=Household.race() || photos!=RiderPhotos.version()){riders=now;rules=Household.race();profiles=Household.profiles();photos=RiderPhotos.version();historySeen=null;build();}
        refresh();view.scrollTo(0,0);for(Row r:rows)r.bar.grow();weekRing.grow();
    }
    /** Cheap enough for once a second: the saved standings are cached; only this ride's numbers are new. */
    void refresh(){
        long now=System.currentTimeMillis();
        RideService ride=host.ride();String me=me(ride);Leaderboard.Metric metric=Household.raceMetric(me,now);
        SharedPreferences prefs=house.prefs;String history=prefs.getString("history","[]"),shared=prefs.getString(Household.CALORIES,"");
        if(!history.equals(historySeen) || !shared.equals(caloriesSeen) || metric!=metricSeen || now/60000!=computedAt/60000){ // on the minute, so that a new month begins at midnight here too
            historySeen=history;caloriesSeen=shared;metricSeen=metric;computedAt=now;ArrayList<Leaderboard.Ride> rides=house.scores();race=house.calorieRace();readable=house.historyReadable();
            monthly=Leaderboard.calculate(rides,riders,metric,Leaderboard.Period.MONTH,now,Household.race(),ChallengeCenter.monthBonus(c,now),race);
            weekly=Leaderboard.calculate(rides,Household.riders(),Leaderboard.Metric.TIME,Leaderboard.Period.WEEK,now);
        }
        Leaderboard.Ride going=RaceNow.ride(ride,now);long liveMs=going==null?0:going.durationMs,alone=RaceNow.adds(metric,going),live=RaceNow.adds(metric,entry(monthly,me),going);

        put(title,RaceText.title(Household.racing(me),now));
        String days=RaceMath.daysLeftText(now);put(prize,house.prizeOn(me,now)?Ui.emphasis(Ui.money(Household.rule().dollars),GOLD,SEMIBOLD," · "+days):days);
        // Rides that can't be read are unknown, not none. Calories don't come from them.
        boolean calories=metric==Leaderboard.Metric.CALORIES,known=readable || calories;LinkedHashMap<String,Long> saved=new LinkedHashMap<>();long highest=0;
        for(Leaderboard.Entry e:monthly){
            long score=metric.score(e);
            saved.put(e.rider,score);
            highest=Math.max(highest,score+(e.rider.equals(me)?live:0));
        }

        for(Row r:rows){
            Leaderboard.Entry e=entry(monthly,r.rider);
            // The amount counts this ride as well, like the riding page and the Board; the white end of the bar and the line under it are its part.
            long score=metric.score(e),extra=r.rider.equals(me)?live:0,total=score+extra;
            put(r.amount,known && total>0?BoardScreen.figure(RaceText.words(metric,total),sp(24)):"—");
            r.amount.setTextColor(known && total>0?TEXT:IDLE);
            float[] f=RaceMath.bar(score,extra,highest);
            r.bar.set(f[0],f[1],Ui.readable(riderColor(r.rider),RAISED),TEXT);
            if(extra>0)put(r.note,Ui.emphasis("+"+RaceText.words(metric,alone),TEXT,SEMIBOLD,""));
            else put(r.note,calories?BoardScreen.counted(race,r.rider,now):known?e.rideCount+(e.rideCount==1?" ride":" rides"):"");
        }

        // No distance to somebody whose calories weren't shared yet (raceLine), and alone there's none either.
        put(gap,!known?"Couldn’t read saved rides":highest>0 && rows.length>1?MainActivity.raceLine(me,saved,live):"");

        long goal=house.goalMinutes(me),savedMs=entry(weekly,me).durationMs;
        long liveMin=RaceMath.liveMinutes(liveMs),left=RaceMath.goalLeft(goal,savedMs,liveMs);
        put(weekValue,readable?Long.toString(RaceMath.savedMinutes(savedMs)+liveMin):"—");weekValue.setTextColor(readable?TEXT:IDLE);put(weekOf,goal>0?"of "+goal+" min":"min");
        float[] arcs=RaceMath.goalArcs(goal,savedMs,liveMs);weekRing.set(arcs[0],arcs[1],riderColor(me),TEXT);
        // Without a goal there's nothing to fill: only the number.
        int size=goal>0?u.m(RING):-2;if(week.getLayoutParams().width!=size){week.getLayoutParams().width=week.getLayoutParams().height=size;week.requestLayout();}
        weekRing.setVisibility(goal>0?View.VISIBLE:View.GONE);
        put(weekLive,liveMin>0?Ui.emphasis("+"+liveMin+" min",TEXT,SEMIBOLD," this ride"):"");
        put(weekNote,goal<=0?"No weekly goal set":!readable?"":left==0?"Goal reached":left+" min to go");weekNote.setTextColor(goal>0 && left==0?GREEN:TERTIARY);
    }
    private static Leaderboard.Entry entry(List<Leaderboard.Entry> list,String rider){for(Leaderboard.Entry e:list)if(e.rider.equals(rider))return e;return new Leaderboard.Entry(rider);}

    /**
     * Whether a bar moves for this change: only for one that can be seen, and at most every two seconds. A ride grows by hundredths;
     * easing each of them drew the whole panel all the time, over a game too.
     */
    static boolean moves(float px,long sinceMs){return px>=1 && sinceMs>=2000;}
    /**
     * Two amounts one after the other on a quiet track, as a bar or, with a stroke, as a ring: what was saved, then what this ride
     * adds (or one person's part, then the other's). The second one always shows, however short; how much it is stands in the words.
     * Changes ease over 500 ms once they can be seen, and it can fill from empty.
     */
    static final class Fill extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final RectF oval=new RectF();private final float stroke;
        private float first,second,fromFirst,fromSecond,shownFirst,shownSecond;private int color=TEXT,next=TEXT;
        private ValueAnimator anim;private long movedAt;
        Fill(Context c,float strokePx){
            super(c);stroke=strokePx;setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
            if(stroke>0){paint.setStyle(Paint.Style.STROKE);paint.setStrokeCap(Paint.Cap.ROUND);paint.setStrokeWidth(stroke);}
        }
        Fill set(float first,float second,int color,int next){
            if(color!=this.color || next!=this.next){this.color=color;this.next=next;invalidate();}
            this.first=first;this.second=second;float length=stroke>0?(float)Math.PI*(getWidth()-stroke):getWidth();
            if(getWidth()==0 || !isAttachedToWindow()){shownFirst=first;shownSecond=second;} // nobody sees it yet
            else if(moves(length*Math.max(Math.abs(first-shownFirst),Math.abs(first+second-shownFirst-shownSecond)),SystemClock.uptimeMillis()-movedAt))ease(500,shownFirst,shownSecond);
            return this;
        }
        void grow(){ease(700,0,0);}
        private void ease(long ms,float from,float fromNext){
            if(anim!=null)anim.cancel();fromFirst=from;fromSecond=fromNext;movedAt=SystemClock.uptimeMillis();
            if(!motion() || !isAttachedToWindow()){shownFirst=first;shownSecond=second;invalidate();return;}
            ValueAnimator a=ValueAnimator.ofFloat(0f,1f);anim=a;a.setDuration(ms);a.setInterpolator(EASE);
            a.addUpdateListener(x->{float t=(float)x.getAnimatedValue();shownFirst=fromFirst+(first-fromFirst)*t;shownSecond=fromSecond+(second-fromSecond)*t;invalidate();});
            a.start();
        }
        @Override protected void onDraw(Canvas canvas){
            float w=getWidth(),h=getHeight();paint.setColor(RAISED);
            if(stroke>0){
                float s=stroke/2,apart=(float)Math.toDegrees(stroke*1.3f/(w/2-s));oval.set(s,s,w-s,h-s);canvas.drawArc(oval,0,360,false,paint);
                float own=shownFirst*360,end=Math.min(360,own+shownSecond*360),from=own>0?own+apart:0;
                if(shownSecond>0 && from>end){end=Math.min(360,from);own=Math.max(0,end-apart);from=end;}
                if(own>0)arc(canvas,oval,-90,own,color,stroke,paint);
                if(shownSecond>0)arc(canvas,oval,from-90,Math.max(.1f,end-from),next,stroke,paint);
                return;
            }
            float r=h/2;canvas.drawRoundRect(0,0,w,h,r,r,paint);
            float x=shownFirst*w,more=shownSecond>0?Math.max(shownSecond*w,h*2):0,apart=x>0 && more>0?h/3:0;
            if(x+apart+more>w)x=Math.max(0,w-apart-more);
            if(x>0){paint.setColor(color);canvas.drawRoundRect(0,0,Math.max(h,x),h,r,r,paint);}
            if(more>0){paint.setColor(next);canvas.drawRoundRect(x+apart,0,Math.min(w,x+apart+more),h,r,r,paint);}
        }
    }
}
