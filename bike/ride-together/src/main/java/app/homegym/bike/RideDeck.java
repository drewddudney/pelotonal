package app.homegym.bike;

import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.LayerDrawable;
import android.os.SystemClock;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * The ride along the bottom of a show, a class, a scenic ride or a game of cards: always there, never folded away. The bike's own
 * sign stands in the middle, as on the riding page: cadence, the resistance dial with its switch (Manual or Auto), power. The clock
 * and this ride's miles are at the left, the heart at the right, then the ride menu and Pause ({@link #controls}). The room left
 * over is shared evenly between them; every figure has a place wide enough for its largest reading, so nothing moves in a ride.
 *
 * One line stands under every figure: what it is or, during a class with checked cues, what it should be ("80–90 rpm", green while
 * the rider is in it, gold outside it); the time left under the clock; the zone under the heart. Gold is only ever a warning.
 * Between them a thin bar in the rider's colour: the miles' runs to the next whole mile (and marks it once), cadence and power show
 * how much that is, the heart has its five zones. A thin line on top is the class's progress; while the screen shows its own scrub
 * line (the same thing, and draggable) it steps aside ({@link #scrubShown}).
 *
 * Over video (classes) the bar is a nearly opaque black with a soft fade above it. A class with checked cues has a strip above the
 * figures ({@link #strip}: where the class is and what's next at the left, what Auto is doing at the right); the deck grows by it
 * only while it shows, and screens hear of it ({@link #onResize}). Under a web page the page ends above the deck, so it never covers
 * a service's own controls, and {@link #leading} holds Back. Compact (slim stats) keeps the same figures on one line.
 */
final class RideDeck {
    /** Heights in mockup px (1920×1080): under a web page and compact, and the fade above the bar over video. */
    static final int FULL_PX=176,COMPACT_PX=104,FADE_PX=120;
    /** Over video: the bar with the progress line, compact, and the cue strip when it shows. */
    static final int VIDEO_PX=200,VIDEO_COMPACT_PX=104,STRIP_PX=64;
    /** Mockup px: a live figure, the least it may be, and what one has for itself, over video and under a web page. Watts go over 1,000. */
    static final int BIG_VIDEO=76,BIG=70,LEAST=51,PLACE_VIDEO=156,PLACE=138,WATTS=148;
    private static final float SLIM=52,WORDS=22,METER_PX=6,PAD=.04f;
    /** On the slim line the unit stands beside its figure: room for "1040 W" and "118 rpm". */
    private static final int BESIDE=168;
    /** The figures a rider acts on; the clock is smaller, so that "1:15:30" stands beside them. */
    private final float big,clock;

    final FrameLayout view;
    /** Before the clock: Back under web pages. Empty (GONE) over a class. */
    final LinearLayout leading;
    /** After the figures: the screen's own controls. */
    final LinearLayout trailing;
    /** Over video only (null under web pages): the cue strip above the figures, with its words ({@link #stripStart}) and controls ({@link #stripEnd}). */
    final LinearLayout strip,stripStart,stripEnd;
    final Cell time,distance,cadence,resistance,power,heart;
    private final ResistanceDial dial;private final AutoSwitch upright,lying;private final View dialGap;
    private final Ui u;private final boolean overVideo;
    private final LinearLayout row,middle,bar;private final View afterLead;
    private final MilesStat miles;
    private final FrameLayout progress;private final View progressFill;
    private boolean compact,stripShown,scrubShown,progressKnown,readsOnly;private long remaining;
    private Runnable resized;private ClassCuePlan.Band band;private boolean classTargets;
    private RideService ride;

    /** A figure, a thin bar under it (or the same room without one) and one line saying what it is, or what it should be. */
    final class Cell {
        final LinearLayout view;final TextView label,value,unit,sub;
        final StatMeter meter;
        /** Miles only: the rolling figure that stands in for {@link #value}. */
        final OdometerView odometer;
        private final LinearLayout line;private final View gauge;private String name;private int nameColor=TERTIARY;private String spoken;
        /** What it is called and measured in when it's read aloud; the small word under it may only be "rpm". */
        private String says,measure="";
        private final int place;private float size,drawn;private boolean slim;
        Cell(LinearLayout into,String name,String unitText,float sizePx,int widthPx,boolean metered,String odometerWidest){
            this.name=says=name;size=drawn=sizePx;place=u.m(widthPx);view=u.column();view.setClipChildren(false);
            line=u.row();line.setGravity(Gravity.BOTTOM);line.setBaselineAligned(false);line.setClipChildren(false);
            value=u.number("—",sp(sizePx));value.setSingleLine(true);value.setTextColor(IDLE);
            odometer=odometerWidest==null?null:new OdometerView(u.context,sp(sizePx),odometerWidest);
            if(odometer==null)line.addView(value,Ui.tight(value,PAD,wrap()));else line.addView(odometer,odometer.tight(PAD));
            unit=u.text(unitText,sp(22),TERTIARY,MEDIUM);unit.setSingleLine(true);unit.setVisibility(View.GONE);LinearLayout.LayoutParams up=Ui.tight(unit,.1f,wrap());up.leftMargin=u.m(7);line.addView(unit,up);
            view.addView(line,new LinearLayout.LayoutParams(-2,tall())); // the same for every figure, so their bars and words stand on one line
            meter=metered?new StatMeter(u.context,u.m(METER_PX)):null;gauge=meter==null?new View(u.context):meter;
            LinearLayout.LayoutParams gp=new LinearLayout.LayoutParams(place,new StatMeter(u.context,u.m(METER_PX)).thickness());gp.topMargin=u.m(11);view.addView(gauge,gp);
            label=sub=u.text(name,sp(WORDS),TERTIARY,MEDIUM);label.setSingleLine(true);LinearLayout.LayoutParams lp=wrap();lp.topMargin=u.m(7);view.addView(label,lp);
            into.addView(view,new LinearLayout.LayoutParams(place,-2));
        }
        Cell says(String called,String unit){says=called;measure=unit;return this;}
        /** For words that change ("Playing", "Pausing"): one size that suits them all. */
        void size(float px){size=px;slim(slim);}
        private int tall(){return u.m(big*(.727f+2*PAD))+2;}
        void set(String v,boolean live){setColored(v,live?TEXT:IDLE);}
        void setColored(String v,int color){
            if(value.getCurrentTextColor()!=color)value.setTextColor(color);
            if(!v.contentEquals(value.getText())){MainActivity.setText(value,v);fit();}
            String now=RideText.spoken(says,v,measure);if(!now.equals(spoken)){spoken=now;view.setContentDescription(now);}
        }
        /** A figure too long for its place (1,000 W, ten hours) is drawn smaller, on the same line. The slim line has room for it ({@link #BESIDE}). */
        private void fit(){
            if(slim)return;
            float px=RideStats.fitted(size,value.getPaint().measureText(value.getText().toString())*size/drawn,place,LEAST);if(Math.abs(px-drawn)<.5f)return;
            drawn=px;value.setTextSize(sp(px));value.setLayoutParams(Ui.tight(value,PAD,wrap()));
        }
        /** What this figure is, from now on. */
        void name(String says,int color){name=says;nameColor=color;note(null,color);}
        /** Instead of what it is: a target, the zone, the time left. Null goes back to the name. */
        void note(String text,int color){
            boolean own=text==null || text.isEmpty();MainActivity.setText(label,own?name:text);int c=own?nameColor:color;if(label.getCurrentTextColor()!=c)label.setTextColor(c);
        }
        void slim(boolean on){
            slim=on;float px=drawn=on?Math.min(SLIM,size):size;value.setTextSize(sp(px));value.setLayoutParams(Ui.tight(value,PAD,(LinearLayout.LayoutParams)(odometer==null?value.getLayoutParams():wrap())));
            if(odometer!=null){odometer.size(sp(px));odometer.setLayoutParams(odometer.tight(PAD));}
            ViewGroup.LayoutParams p=line.getLayoutParams();p.height=on?-2:tall();line.setLayoutParams(p);int show=on?View.GONE:View.VISIBLE;label.setVisibility(show);gauge.setVisibility(show);
            boolean beside=on && unit.length()>0;unit.setVisibility(beside?View.VISIBLE:View.GONE);ViewGroup.LayoutParams v=view.getLayoutParams();v.width=beside?Math.max(place,u.m(BESIDE)):place;view.setLayoutParams(v);fit();
        }
    }

    RideDeck(Ui u,boolean overVideo){
        this.u=u;this.overVideo=overVideo;big=overVideo?BIG_VIDEO:BIG;clock=overVideo?62:56;int w=overVideo?PLACE_VIDEO:PLACE;
        android.app.Activity a=(android.app.Activity)u.context;
        view=new FrameLayout(u.context);view.setClipChildren(false);
        row=group();middle=group();
        leading=u.row();leading.setVisibility(View.GONE);row.addView(leading,wrap());afterLead=u.fill();afterLead.setVisibility(View.GONE);row.addView(afterLead);
        time=new Cell(row,"Ride time","",clock,overVideo?224:202,false,null);row.addView(u.fill());
        distance=new Cell(row,"miles","mi",big,overVideo?216:200,true,"").says("Distance","mi");miles=new MilesStat(distance.odometer,distance.meter,distance.label);row.addView(u.fill());
        cadence=new Cell(row,"rpm","rpm",big,w,true,null).says("Cadence","rpm");row.addView(u.fill());
        row.addView(middle,wrap());row.addView(u.fill());
        resistance=new Cell(middle,"Resistance","",big,120,false,null);resistance.view.setVisibility(View.GONE); // the slim line's; the dial has the figure otherwise
        dial=new ResistanceDial(u);dial.foot("Resistance",TERTIARY);int d=u.m(overVideo?168:162);middle.addView(dial,new LinearLayout.LayoutParams(d,d));
        dialGap=Studio.gap(u,14);middle.addView(dialGap);
        upright=new AutoSwitch(a,u,()->ride,122,74,22,true).reach(overVideo?20:8);middle.addView(upright,wrap());
        lying=new AutoSwitch(a,u,()->ride,108,64,21,false).reach(14);lying.setVisibility(View.GONE);middle.addView(lying,wrap());
        power=new Cell(row,"watts","W",big,overVideo?w:WATTS,true,null).says("Power","watts");row.addView(u.fill());
        heart=new Cell(row,"bpm","bpm",big,overVideo?166:140,true,null).says("Heart rate","");heart.meter.zones();row.addView(u.fill());
        trailing=u.row();trailing.setGravity(Gravity.CENTER_VERTICAL|Gravity.END);row.addView(trailing,wrap());
        u.tappable(dial,200,()->{if(ride!=null)ResistanceControl.show(a,u,ride);});
        int side=u.m(overVideo?Studio.EDGE:40);

        progress=new FrameLayout(u.context);progress.setVisibility(View.GONE);progress.setBackgroundColor(RAISED);
        progressFill=new View(u.context);progressFill.setBackgroundColor(TEXT);progressFill.setPivotX(0);progressFill.setScaleX(0);
        progress.addView(progressFill,new FrameLayout.LayoutParams(-1,-1));progress.setContentDescription("Class progress");
        // From the top down: the progress line, the cue strip (when there is one), the figures.
        bar=u.column();bar.setClipChildren(false);bar.addView(progress,new LinearLayout.LayoutParams(-1,Math.max(2,u.m(4))));
        if(overVideo){
            strip=u.row();strip.setPadding(side,0,side,0);strip.setVisibility(View.GONE);
            stripStart=u.row();strip.addView(stripStart,new LinearLayout.LayoutParams(0,-2,1));
            stripEnd=u.row();stripEnd.setGravity(Gravity.CENTER_VERTICAL|Gravity.END);strip.addView(stripEnd,wrap());
            LinearLayout.LayoutParams sp=new LinearLayout.LayoutParams(-1,u.m(STRIP_PX-10));sp.topMargin=u.m(10);bar.addView(strip,sp);
        }else strip=stripStart=stripEnd=null;
        LinearLayout.LayoutParams rp=new LinearLayout.LayoutParams(-1,0,1);rp.leftMargin=rp.rightMargin=side;bar.addView(row,rp);
        view.addView(bar,new FrameLayout.LayoutParams(-1,barHeight(),Gravity.BOTTOM));
        if(overVideo)paintScrim();else{
            LayerDrawable g=new LayerDrawable(new Drawable[]{u.shape(BG,0),u.shape(LINE,0)});g.setLayerHeight(1,1);g.setLayerGravity(1,Gravity.TOP|Gravity.FILL_HORIZONTAL);view.setBackground(g);
        }
        view.setMinimumHeight(height());
    }
    private LinearLayout group(){LinearLayout g=u.row();g.setClipChildren(false);return g;}
    /** A game whose rules only read the resistance: the dial opens nothing, and the switch shows just while Auto has it (then Manual must be in reach). */
    void readsOnly(){readsOnly=true;dial.setOnClickListener(null);dial.setClickable(false);dial.setFocusable(false);dial.setForeground(null);switches();}
    private void switches(){
        boolean show=!readsOnly || ride!=null && (ride.resistance.enabled || ride.resistance.locked());
        show(upright,show && !compact);show(dialGap,show && !compact);show(lying,show && compact);
    }
    private static void show(View v,boolean on){int want=on?View.VISIBLE:View.GONE;if(v.getVisibility()!=want)v.setVisibility(want);}
    /** Over video: nearly opaque black where the deck's words sit, fading out above it. */
    private void paintScrim(){
        float f=u.m(FADE_PX)/(float)Math.max(1,height());
        GradientDrawable g=new GradientDrawable();g.setOrientation(GradientDrawable.Orientation.TOP_BOTTOM);
        g.setColors(new int[]{0x00000000,0x8c000000,0xe6000000,0xf2000000},new float[]{0f,f*.6f,f,1f});view.setBackground(g);
    }
    private ResistanceControl typing;private int keyboard;
    /**
     * A web page's keyboard lies over the deck, and with it over Manual: while somebody types with Auto on, the switch stands above the
     * keyboard, as in the shell. {@code root}: the screen this deck is in.
     */
    void typing(FrameLayout root){
        typing=new ResistanceControl((android.app.Activity)u.context,u,()->ride,new ResistanceControl.Shell(){
            public boolean ownSwitch(){return keyboard<=0;}
            public int above(){return keyboard+u.m(16);}
        });
        typing.setElevation(u.dp(17));root.addView(typing,typing.place());
        root.getViewTreeObserver().addOnGlobalLayoutListener(()->{int now=Math.max(0,u.keyboard(root));if(now!=keyboard){keyboard=now;typing.update();}});
    }
    /** The deck's height changed (compact, the cue strip): its own layout, then the screen's (its scrub line and transport). */
    private void relayout(){
        view.setMinimumHeight(height());
        ViewGroup.LayoutParams p=view.getLayoutParams();if(p!=null){p.height=height();view.setLayoutParams(p);}
        ViewGroup.LayoutParams b=bar.getLayoutParams();if(b!=null){b.height=barHeight();bar.setLayoutParams(b);}
        if(overVideo)paintScrim();
        if(resized!=null)resized.run();
    }
    /** Called after the deck's height changes, so the screen can keep its scrub line and transport just above it. */
    void onResize(Runnable r){resized=r;}
    /**
     * Whether a touch (screen coordinates) lands on the deck's own controls: the dial and its switch, its right end, or the cue
     * strip's controls while the strip shows. A folded class screen lets these take the touch rather than swallowing it to unfold.
     */
    boolean controlsAt(float x,float y){return view.isShown() && (in(dial,x,y) || in(upright,x,y) || in(lying,x,y) || in(trailing,x,y) || stripShown && in(stripEnd,x,y));}
    private static boolean in(View v,float x,float y){
        if(v==null || !v.isShown())return false;int[] at=new int[2];v.getLocationOnScreen(at);
        return x>=at[0] && x<at[0]+v.getWidth() && y>=at[1] && y<at[1]+v.getHeight();
    }
    /** Over video: shows or hides the cue strip above the figures; the deck grows by its height only while it shows. */
    void showStrip(boolean on){
        if(strip==null || stripShown==on)return;
        stripShown=on;strip.setVisibility(on?View.VISIBLE:View.GONE);relayout();
    }
    /** The screen's own scrub line is showing (the same progress, draggable): the thin line steps aside until it folds away. */
    void scrubShown(boolean on){if(scrubShown==on)return;scrubShown=on;paintProgress();}
    /** The class's length stands on the screen once: under the clock, or on the scrub line while that shows. */
    private void paintProgress(){
        progress.setVisibility(!progressKnown?View.GONE:compact || scrubShown?View.INVISIBLE:View.VISIBLE);
        time.note(progressKnown && !scrubShown?Ui.clock(remaining)+" left":null,TERTIARY);
    }

    /** The deck's full height in pixels, fade included: for the layout params of whoever places it. */
    int height(){return barHeight()+(overVideo?u.m(FADE_PX):0);}
    /** The bar itself, without the fade: what a web page stays clear of, and what a class's scrub line sits on. */
    int barHeight(){
        if(!overVideo)return u.m(compact?COMPACT_PX:FULL_PX);
        return u.m((compact?VIDEO_COMPACT_PX:VIDEO_PX)+(stripShown?STRIP_PX:0));
    }

    /** A screen's own figure as one more cell after heart rate (Scenic's speed, Watch mode's gate), tappable. */
    Cell extra(String label,String unit,Runnable action){
        Cell c=new Cell(row,label,unit,big,186,false,null);row.removeView(c.view);
        int at=row.indexOfChild(heart.view)+1;row.addView(u.fill(),at);row.addView(c.view,at+1);
        if(action!=null){c.view.setContentDescription(label);u.tappable(c.view,8,action);}
        return c;
    }
    /** Back, before the clock (under web pages only). The page shows whose it is, so no name beside it. */
    void lead(View back){leading.setVisibility(View.VISIBLE);afterLead.setVisibility(View.VISIBLE);leading.addView(back,lp(u.m(84),u.m(84)));}
    /** The ride's two controls at the right end, the same as on Home during a ride: its menu, and Pause, which becomes Resume. */
    final class Controls {
        private RideTarget target;
        final ImageView menu,pause;private Boolean active;private int mine;private boolean none;private long began=-BarRules.SETTLE_MS;
        private Controls(Runnable open,Runnable toggle){
            menu=u.iconButton(R.drawable.ic_expand_less,"Ride menu",56,GLASS,TEXT,()->{if(settled())open.run();});
            pause=u.iconButton(R.drawable.ic_pause,"Pause ride",56,GLASS,TEXT,()->{
                if(!settled() || target==null || !target.matches(ride))return; // the pedals or the watch did it a moment ago
                if(none)began=SystemClock.uptimeMillis();toggle.run();
            });
            trailing.addView(menu);trailing.addView(Studio.gap(u,16));trailing.addView(pause);
        }
        /** A ride has just begun, by a tap or by the pedals: a finger still on its way meant Start, not the Pause that stands there now. */
        boolean settled(){return BarRules.meant(SystemClock.uptimeMillis()-began);}
        /** {@code none}: no ride yet, so the same button starts one. */
        void show(boolean riding,boolean none){
            if(target==null || !target.matches(ride)){
                RideTarget.cancel(pause);
                target=ride==null?null:new RideTarget(ride);
            }
            if(riding && this.none)began=SystemClock.uptimeMillis();this.none=none;
            String says=riding?"Pause ride":none?"Start ride":"Resume ride";if(!says.contentEquals(String.valueOf(pause.getContentDescription())))pause.setContentDescription(says);
            int color=u.accent();if(active!=null && active==riding && color==mine)return;active=riding;mine=color;
            pause.setImageDrawable(u.icon(riding?R.drawable.ic_pause:R.drawable.rt_ic_play,riding?TEXT:ink(color)));
            pause.setBackground(u.pressable(riding?u.glass(200):u.shape(color,200),200));
        }
    }
    Controls controls(Runnable menu,Runnable toggle){return new Controls(menu,toggle);}

    /** Slim (Hide stats) or full: every figure stays, miles included, on one slim line. */
    void compact(boolean on){
        if(compact==on)return;compact=on;
        for(Cell c:new Cell[]{time,distance,cadence,resistance,power,heart})c.slim(on);
        show(resistance.view,on);show(dial,!on);switches();paintProgress();relayout();
    }

    /** This class has verified cues: cadence and resistance show the current band's target (none between bands). */
    void classTargets(boolean on){classTargets=on;}
    void target(ClassCuePlan.Band b){band=b;}

    /** The class's position: the line along the top and the time left under the clock. Negative duration hides both. */
    void progress(long position,long duration){
        progressKnown=duration>0;remaining=Math.max(0,duration-position);paintProgress();
        if(progressKnown)progressFill.setScaleX(Math.max(0f,Math.min(1f,position/(float)duration)));
    }

    /** The ride's live numbers, from the screen's own updates. A reading that isn't there is a quiet "—". */
    void update(RideService now){
        if(now==null)return;ride=now;int mine=readable(riderColor(ride.rider),RAISED);if(typing!=null && keyboard>0)typing.update();
        time.set(Ui.clock(ride.engine.durationMs),true);
        BikeTelemetry.Sample s=ride.latest;boolean fresh=s!=null && s.fresh();
        power.set(fresh?RideText.power(s.watts):"—",fresh);cadence.set(fresh?Long.toString(s.cadence):"—",fresh);
        resistance.set(fresh?Integer.toString(s.resistance):"—",fresh);
        miles.set(ride.engine,ride.rider);
        String description=RideText.spoken(distance.says,distance.odometer.text(),distance.measure);
        if(!description.equals(distance.view.getContentDescription()))distance.view.setContentDescription(description);
        power.meter.fill(fresh?RideStats.fraction(s.watts,0,RideStats.powerScale(ride.engine.maxWatts)):-1,mine);
        boolean heard=ride.heartFresh();int zone=HeartSheet.liveZone(ride);
        heart.setColored(heard?RideText.sensor(ride.heart.bpm):"—",heard?TEXT:IDLE);
        heart.note(heard && zone>0?"bpm · Zone "+zone:null,TERTIARY);heart.meter.zone(heard?zone:0);
        float turning=fresh?RideStats.fraction(s.cadence,0,RideStats.CADENCE_SCALE):-1;
        AutoResistance auto=ride.resistance;int lo=AutoWords.chosen(auto)?-1:auto.lo,hi=AutoWords.chosen(auto)?-1:auto.hi;AutoWords.Who who=AutoWords.who(auto);
        int stretch=who==AutoWords.Who.AUTO?mine:alpha(TEXT,.45f);String asked="";
        if(classTargets && band!=null){
            // The class asks for this, whoever turns the knob: green while the rider is in it, gold outside it.
            int c=targetColor(fresh,fresh?s.cadence:0,band.cadenceLow,band.cadenceHigh);lo=band.resistanceLow;hi=band.resistanceHigh;stretch=targetColor(fresh,fresh?s.resistance:0,lo,hi);
            asked=AutoWords.range(lo,hi);cadence.note(AutoWords.range(band.cadenceLow,band.cadenceHigh)+" rpm",c);cadence.meter.fill(turning,mine);
            cadence.meter.band(RideStats.fraction(band.cadenceLow,0,RideStats.CADENCE_SCALE),RideStats.fraction(band.cadenceHigh,0,RideStats.CADENCE_SCALE),c);
        }else{cadence.note(null,TERTIARY);cadence.meter.fill(turning,mine);cadence.meter.band(-1,-1,0);}
        int goal=auto.goal(ride.engine.durationMs),reads=fresh?s.resistance:-1;
        dial.set(reads,who,lo,hi,stretch,goal,auto.ceiling,mine);
        String word=AutoWords.foot(auto,reads,fresh?s.cadence:0,goal,ride.autoJustResumed());
        if(!word.isEmpty())dial.foot(word,who==AutoWords.Who.AUTO?mine:who==AutoWords.Who.STOPPED?WARN:TERTIARY);else dial.foot(asked.isEmpty()?"Resistance":asked,asked.isEmpty()?TERTIARY:stretch);
        upright.update();lying.update();if(readsOnly)switches();
    }
    /** QA builds only, for screenshots with no bike attached: labelled sample figures and an in-class target. */
    void qaSample(long position,long duration){
        if(!BuildFlags.QA)return;
        int cl=band!=null?band.cadenceLow:80,ch=band!=null?band.cadenceHigh:90,rl=band!=null?band.resistanceLow:45,rh=band!=null?band.resistanceHigh:50,mine=u.accent();
        time.set("23:46",true);cadence.set("84",true);resistance.set("41",true);power.set("192",true);
        heart.setColored("147",TEXT);heart.note("bpm · Zone 3",TERTIARY);miles.set(6.82*RideEngine.METERS_PER_MILE,"");heart.meter.zone(3);
        power.meter.fill(RideStats.fraction(192,0,RideStats.POWER_SCALE),mine);cadence.meter.fill(RideStats.fraction(84,0,RideStats.CADENCE_SCALE),mine);
        dial.set(41,AutoWords.Who.MANUAL,classTargets?rl:-1,classTargets?rh:-1,GOLD,-1,65,mine);
        if(classTargets){
            cadence.note(AutoWords.range(cl,ch)+" rpm",GREEN);dial.foot(AutoWords.range(rl,rh),GOLD);
            cadence.meter.band(RideStats.fraction(cl,0,RideStats.CADENCE_SCALE),RideStats.fraction(ch,0,RideStats.CADENCE_SCALE),GREEN);
        }
        progress(position,duration);
    }
    /** Green in the band, gold outside it, grey with no fresh reading. */
    static int targetColor(boolean fresh,long now,int lo,int hi){return !fresh?TERTIARY:now>=lo && now<=hi?GREEN:GOLD;}
}
