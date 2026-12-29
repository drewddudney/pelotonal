package app.homegym.bike;

import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * Home while a ride is recorded or paused. The bike's own sign stands in the middle: the resistance as the scale of a knob, and in
 * its opening the switch that says who has it, Manual or Auto, with − and + for what Auto holds. What the legs do is at its left, what
 * comes out at its right: cadence, resistance, power. The clock and the ride stand at the left, the heart, the week and the race at the
 * right, and the last five minutes of power and heart rate under it all. The dock, the ride menu and Pause float below
 * ({@link RideBar}).
 *
 * The bike draws the shell in software and draws a whole layer again for every change in it, so each part here is a layer of its
 * own. Nothing moves between readings, and a reading that isn't there is "—".
 */
final class RideScreen {
    private static final float LIST=356;
    private final MainActivity a;private final Ui u;
    final FrameLayout page;
    private final GradientDrawable light;
    private final TextView kind,clock,distance,work,average,speed;
    private final TextView heart,cadence,watts;private final Zones zones;private final View noHeart;private final TextView noHeartWords;
    private final ResistanceDial dial;private final AutoSwitch who;private final View less,more;private final TextView doing;private final ResistanceControl.Nudge nudge;
    private final TextView week,race,standing;private final Ui.Meter weekMeter;private int weekShown=-1,weekColor;
    private final TextView powerBest,heartMean;private final RideStrip power,pulse;private final TextView noPulse;
    private Boolean shownActive;

    RideScreen(MainActivity a){
        this.a=a;u=a.u;page=new FrameLayout(a);
        // The clock, and what the ride has come to.
        FrameLayout left=part(0,34,646,560);
        View dot=new View(a);light=u.oval(RED);dot.setBackground(light);u.at(left,dot,64,31,11,11);
        kind=u.text("",sp(24),TERTIARY,SEMIBOLD);kind.setSingleLine(true);kind.setEllipsize(TextUtils.TruncateAt.END);u.at(left,kind,87,22,560,-2);
        clock=u.number("",sp(148));clock.setLetterSpacing(-.018f);Ui.fit(clock,64);u.at(left,clock,57,42,586,180);
        FrameLayout sums=u.at(left,new FrameLayout(a),64,234,LIST,330);
        distance=line(sums,"Distance",LIVE,56,false);work=line(sums,"Work",LIVE,140,false);average=line(sums,"Average",LIVE,224,false);speed=line(sums,"Speed",LIVE,308,true);
        // Cadence, resistance, power: what the legs do, against what, and what comes of it.
        FrameLayout middle=part(650,40,620,620);dial=new ResistanceDial(u);middle.addView(dial,new FrameLayout.LayoutParams(-1,-1));
        // The knob's scale is also the way to everything Auto can do.
        View round=new View(a);round.setContentDescription("Auto resistance settings");
        u.at(middle,u.tappable(round,200,()->{if(a.rideService!=null)ResistanceControl.show(a,u,a.rideService);}),130,130,360,320);
        cadence=reading(585,"Cadence","rpm");watts=reading(1335,"Power","watts"); // over the dial's part, whose light reaches under their digits
        FrameLayout foot=part(680,522,560,112);who=new AutoSwitch(a,u,()->a.rideService,152,88,27,false);
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER);foot.addView(who,at);
        nudge=new ResistanceControl.Nudge(foot,()->a.rideService,()->resistance(a.rideService));
        less=round(foot,R.drawable.ic_remove,"Auto: lower",12,-1);more=round(foot,R.drawable.rt_ic_add,"Auto: higher",460,1);
        FrameLayout under=part(460,632,1000,52);doing=u.text("",sp(30),TEXT,MEDIUM);doing.setSingleLine(true);doing.setEllipsize(android.text.TextUtils.TruncateAt.END);doing.setGravity(Gravity.CENTER_HORIZONTAL);u.at(under,doing,0,6,1000,-2);
        // The heart, with its zone. A tap opens its settings.
        FrameLayout beat=part(1488,112,380,140);heart=u.number("",sp(88));heart.setLetterSpacing(-.018f);heart.setSingleLine(true);u.at(beat,heart,8,6,372,-2);
        zones=new Zones(u);u.at(beat,zones,12,114,LIST,8);beat.setContentDescription("Heart rate settings");u.tappable(beat,16,a::heartSettings);
        LinearLayout quiet=u.row();quiet.addView(u.glyph(R.drawable.ic_heart,IDLE,44));quiet.addView(Studio.gap(u,18));
        noHeartWords=Ui.lines(u.text("",sp(26),SECONDARY,MEDIUM),1);quiet.addView(noHeartWords,Ui.weight(1));noHeart=u.at(beat,quiet,12,40,LIST,60);
        // This week and this month.
        FrameLayout side=part(1488,268,380,380);
        FrameLayout goal=new FrameLayout(a);week=line(goal,"This week",TOTAL,56,a.goalMinutes>0);weekMeter=new Ui.Meter(a);
        if(a.goalMinutes>0)u.at(goal,weekMeter,0,76,LIST,8);goal.setContentDescription(a.goalMinutes==0?"Set goal":"Edit this week’s goal");
        u.at(side,u.tappable(goal,12,a::editGoal),12,0,LIST,84);
        boolean racing=a.racing(),rivals=a.monthTotals.size()>1;FrameLayout month=new FrameLayout(a);
        race=line(month,Ui.date(System.currentTimeMillis(),"MMMM"),TOTAL,56,true);
        // How the race stands, for everybody who has somebody to race with. The panel is the race's; without one it's the rider's own month.
        standing=u.text("",sp(22),TERTIARY,MEDIUM);standing.setSingleLine(true);standing.setEllipsize(TextUtils.TruncateAt.END);standing.setGravity(Gravity.END);
        if(rivals)u.at(month,standing,0,78,LIST,-2);else standing.setVisibility(View.GONE);
        u.at(side,u.tappable(month,12,()->{if(racing)a.edges.openRace();else a.show(Household.board(a.rider)?MainActivity.Screen.BOARD:MainActivity.Screen.HISTORY);}),12,84,LIST,rivals?122:84);
        View challenge=a.hasPair()?challenge():null;
        if(challenge!=null){View hair=new View(a);hair.setBackgroundColor(LINE);u.at(side,hair,12,214,LIST,1);u.at(side,challenge,12,226,LIST,-2);}
        // The last five minutes.
        FrameLayout bars=part(64,690,840,210);powerBest=title(bars,"Power");
        power=new RideStrip(u,true);u.at(bars,power,0,64,840,140);
        FrameLayout beats=part(1016,690,840,210);heartMean=title(beats,"Heart Rate");
        pulse=new RideStrip(u,false);u.at(beats,pulse,0,64,840,140);
        noPulse=u.text("No heart rate in this ride yet",sp(24),IDLE,MEDIUM);u.at(beats,noPulse,0,64,-2,-2);
    }

    // ---------------------------------------------------------------- Parts
    private FrameLayout part(float x,float y,float w,float h){FrameLayout f=new FrameLayout(a);u.shellLayer(f);return u.at(page,f,x,y,w,h);}
    /** Mockup px: a figure of the ride that runs on, and one that hardly changes during it (this week, the race). */
    private static final int LIVE=52, TOTAL=46;
    /** A line of a list: what it is at the left, its figure at the right on the same baseline, and a hairline under it. */
    private TextView line(FrameLayout into,String name,int size,float baseline,boolean last){
        TextView label=u.text(name,sp(24),TERTIARY,MEDIUM);label.setSingleLine(true);u.at(into,label,0,baseline-ASCENT*24,-2,-2);
        TextView value=u.number("—",sp(size));value.setSingleLine(true);value.setGravity(Gravity.END);
        // A long score ("1,010.86 pts") gets smaller instead of running into the words.
        float room=LIST-16-label.getPaint().measureText(name)/u.m(100)*100;value.addTextChangedListener(new Shrink(value,u.m(room),sp(size)));u.at(into,value,0,baseline-ASCENT*size,LIST,-2);
        if(!last){View hair=new View(a);hair.setBackgroundColor(LINE);u.at(into,hair,0,baseline+28,LIST,1);}
        return value;
    }
    /** Sets a figure's size by how much room it has, and keeps it on its line. */
    private static final class Shrink implements android.text.TextWatcher {
        private final TextView view;private final int room;private final float full;private float now;
        Shrink(TextView view,int room,float full){this.view=view;this.room=room;this.full=now=full;}
        @Override public void afterTextChanged(android.text.Editable s){
            float before=now;if(before!=full){view.setTextSize(full);now=full;}
            float wide=android.text.Layout.getDesiredWidth(view.getText(),view.getPaint());
            if(wide>room){now=full*Math.max(.6f,room/wide);view.setTextSize(now);}
            if(now!=before)view.setTranslationY(ASCENT*(full-now)*view.getResources().getDisplayMetrics().scaledDensity);
        }
        @Override public void beforeTextChanged(CharSequence s,int a,int b,int c){}
        @Override public void onTextChanged(CharSequence s,int a,int b,int c){}
    }
    /** How far Inter's letters start under the top of their line, in parts of their size. */
    static final float ASCENT=.96875f;
    /** One of the two large figures at the dial's sides, around {@code x}. */
    private TextView reading(float x,String name,String unit){
        FrameLayout f=part(x-140,240,280,220);
        TextView over=u.text(name,sp(27),SECONDARY,MEDIUM),value=u.number(dash(),sp(128)),under=u.text(unit,sp(27),SECONDARY,MEDIUM);
        value.setLetterSpacing(-.03f);value.setPadding(u.m(8),0,u.m(8),0);Ui.fit(value,48); // "1,050" watts get smaller instead of losing their last digit
        for(TextView t:new TextView[]{over,value,under})t.setGravity(Gravity.CENTER); // a missing reading's short dash stands where the digits would
        u.at(f,over,0,12,280,-2);u.at(f,value,0,34,280,155);u.at(f,under,0,184,280,-2);return value;
    }
    /** − and + beside the switch, only while Auto holds a level the rider chose. A finger that stays runs on. */
    private View round(FrameLayout foot,int mark,String says,float x,int points){
        ImageView v=u.iconButton(mark,says,59,GLASS,TEXT,()->nudge.by(points));u.runOn(v,()->nudge.by(points));v.setVisibility(View.INVISIBLE);return u.at(foot,v,x,12,88,88);
    }
    private TextView title(FrameLayout into,String name){
        TextView t=u.text(name,sp(27),TEXT,SEMIBOLD);t.setAccessibilityHeading(true);u.at(into,t,0,10,-2,-2);
        TextView note=u.text("",sp(24),TERTIARY,MEDIUM);note.setGravity(Gravity.END);note.setSingleLine(true);u.at(into,note,240,12,600,-2);return note;
    }
    /** This week's shared challenge (or the first one that's open). */
    private View challenge(){
        ChallengeRules.Progress now=HomeScreen.challenge(a);if(now==null)return null;
        LinearLayout r=u.row();boolean done=now.percent>=100;
        FrameLayout ring=new FrameLayout(a);ring.addView(new Ui.Ring(a,u.m(6)).set(now.percent/100f,0,done?GREEN:u.accent()),new FrameLayout.LayoutParams(-1,-1));
        if(done)ring.addView(u.glyph(R.drawable.ic_check,GREEN,26),new FrameLayout.LayoutParams(u.m(26),u.m(26),Gravity.CENTER));
        r.addView(ring,new LinearLayout.LayoutParams(u.m(52),u.m(52)));r.addView(Studio.gap(u,16));
        LinearLayout words=u.column();words.addView(beside(now.challenge.title,24,TEXT,20),Ui.lp(-1,-2));
        words.addView(u.space(5));words.addView(beside(ChallengeViews.compact(now),20,TERTIARY,17),Ui.lp(-1,-2));
        r.addView(words,Ui.weight(1));r.setPadding(0,u.m(10),0,u.m(10));r.setMinimumHeight(u.m(84));
        r.setContentDescription("Weekly challenges. "+ChallengeViews.summary(now));return u.tappable(r,12,()->ChallengeViews.showSheet(a));
    }
    /** Words beside the ring: a little too long for their line they're a little smaller, longer ones have two lines, and two people one each. */
    private TextView beside(String words,float size,int color,int least){
        boolean two=u.text(words,sp(size),color,MEDIUM).getPaint().measureText(words)*least/size>u.m(LIST-68);
        return Studio.lines(u,two?words.replace(" · ","\n"):words,size,color,MEDIUM,two?2:1,least);
    }

    // ---------------------------------------------------------------- Live
    /** Several times a second: a view only changes when its words do. */
    void update(boolean fresh){
        RideService ride=a.rideService;int mine=readable(riderColor(a.rider));
        if(shownActive==null || shownActive!=a.active){shownActive=a.active;light.setColor(a.active?RED:WARN);kind.setTextColor(a.active?TERTIARY:WARN);}
        MainActivity.setText(kind,a.active?a.rideKind():"Paused · "+a.rideKind());
        MainActivity.setText(clock,Ui.clock(a.accumulatedMs));
        boolean measured=a.measuredMs>0;
        set(distance,measured?Ui.miles(a.distanceMeters):null,"mi");
        set(work,measured?String.format(Locale.US,"%,.0f",a.workJoules/1000):null,"kJ");
        set(average,measured?String.format(Locale.US,"%.0f",a.workJoules/(a.measuredMs/1000)):null,"W");
        set(speed,fresh?String.format(Locale.US,"%.1f",RideEngine.speedMph(a.latest.watts)):null,"mph");
        figure(cadence,fresh?Long.toString(a.latest.cadence):null,TEXT);figure(watts,fresh?RideText.power(a.latest.watts):null,mine);
        resistance(ride);

        boolean heard=ride!=null && ride.heartFresh();int zone=heard?HeartSheet.liveZone(ride):0;
        String bpm=heard?RideText.sensor(ride.heart.bpm):null,beats=bpm+"/"+zone;
        if(!beats.equals(heart.getTag())){
            heart.setTag(beats);heart.setText(heard?Ui.withUnit(bpm,zone>0?"bpm · Zone "+zone:"bpm",sp(24),MEDIUM):"");zones.set(zone);noHeart.setVisibility(heard?View.GONE:View.VISIBLE);
        }
        if(!heard)MainActivity.setText(noHeartWords,ride==null || ride.heartStatus.isEmpty()?"No heart rate":ride.heartStatus);

        long minutes=RaceMath.savedMinutes(a.weekSavedMs)+RaceMath.liveMinutes(a.accumulatedMs);
        set(week,a.ridesKnown?RideText.count(minutes):null,a.goalMinutes>0?"of "+RideText.count(a.goalMinutes)+" min":"min");
        int part=a.goalMinutes>0 && a.ridesKnown?(int)Math.min(LIST,LIST*minutes/a.goalMinutes):0;
        if(part!=weekShown || mine!=weekColor){weekShown=part;weekColor=mine;weekMeter.set(part/LIST,mine);}
        Leaderboard.Metric metric=Household.raceMetric(a.rider,System.currentTimeMillis());
        long total=a.monthTotals.getOrDefault(a.rider,0L)+a.liveTotal;boolean known=metric==Leaderboard.Metric.CALORIES?total>0:a.ridesKnown;
        total(known?RaceText.words(metric,total):null);
        if(standing.getVisibility()==View.VISIBLE){
            CharSequence words=known?MainActivity.raceLine(a.rider,a.monthTotals,a.liveTotal):"";
            if(!words.toString().contentEquals(standing.getText()))standing.setText(words);
        }

        if(ride==null)return;
        boolean moved=power.update(a.accumulatedMs,mine,ride.engine.averageWatts(),ride::powerAt);
        if(moved)MainActivity.setText(powerBest,measured?String.format(Locale.US,"%,.0f W best",ride.engine.maxWatts):"Waiting for the bike");
        if(pulse.update(a.accumulatedMs,mine,0,ride::heartAt)){
            boolean any=ride.engine.heartMs>0;
            MainActivity.setText(heartMean,any?String.format(Locale.US,"%.0f bpm average",ride.engine.averageHeart()):"");
            pulse.setVisibility(any?View.VISIBLE:View.INVISIBLE);noPulse.setVisibility(any?View.GONE:View.VISIBLE);
        }
    }
    /** The month's score, its units smaller. */
    private void total(String words){
        if(String.valueOf(words).equals(race.getTag()))return;race.setTag(String.valueOf(words));
        race.setText(words==null?"—":BoardScreen.figure(words,sp(22)));race.setTextColor(words==null?IDLE:TEXT);
    }
    /** The dial, the switch, − and +, and what Auto is doing in one line. */
    private void resistance(RideService ride){
        boolean fresh=a.latest!=null && a.latest.fresh();int now=fresh?a.latest.resistance:-1;AutoResistance p=ride==null?null:ride.resistance;
        int goal=nudge.goal(ride);dial.set(now,p,goal,riderColor(a.rider));who.update();
        AutoWords.Who has=AutoWords.who(p);boolean steps=has==AutoWords.Who.AUTO && AutoWords.chosen(p);
        int show=steps?View.VISIBLE:View.INVISIBLE;if(less.getVisibility()!=show){less.setVisibility(show);more.setVisibility(show);}
        if(steps){boolean down=goal>0,up=goal<p.ceiling;if(less.isEnabled()!=down)Ui.enable(less,down);if(more.isEnabled()!=up)Ui.enable(more,up);} // a finger that stays on it ends there too
        String line=p==null?"":AutoWords.line(p,ride.engine.durationMs,now,fresh?a.latest.cadence:0,goal,ride.autoJustResumed());
        if(!line.contentEquals(doing.getText())){doing.setText(line);doing.setTextColor(has==AutoWords.Who.STOPPED?WARN:has==AutoWords.Who.KNOB?SECONDARY:TEXT);}
    }
    /** A figure with its small unit, or "—". */
    private static void set(TextView t,String value,String unit){
        String key=value==null?"—":value+" "+unit;if(key.equals(t.getTag()))return;t.setTag(key);
        t.setText(value==null?"—":Ui.withUnit(value,unit,sp(22),MEDIUM));t.setTextColor(value==null?IDLE:TEXT);
    }
    private static CharSequence dash(){
        android.text.SpannableString s=new android.text.SpannableString("—");s.setSpan(new android.text.style.AbsoluteSizeSpan(48,true),0,1,0);return s;
    }
    /** A large figure; a reading that isn't there is a short dash, not a bar across the page. */
    private static void figure(TextView t,String value,int color){
        String s=value==null?"—":value;if(s.contentEquals(t.getText()) && t.getCurrentTextColor()==(value==null?IDLE:color))return;
        t.setText(value==null?dash():value);t.setTextColor(value==null?IDLE:color);
    }

    // ---------------------------------------------------------------- Drawings
    /** The five heart zones, lit up to the one the heart is in. */
    private static final class Zones extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final float gap;private int zone=-1;
        Zones(Ui u){super(u.context);gap=u.m(6.4f);}
        void set(int now){if(now==zone)return;zone=now;invalidate();}
        @Override protected void onDraw(Canvas c){
            float w=(getWidth()-4*gap)/5,h=getHeight();
            for(int i=0;i<5;i++){paint.setColor(i<zone?ZONES[i]:RAISED);c.drawRoundRect(i*(w+gap),0,i*(w+gap)+w,h,h/2,h/2,paint);}
        }
    }
}
