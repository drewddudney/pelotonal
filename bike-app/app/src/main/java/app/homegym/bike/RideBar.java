package app.homegym.bike;

import android.animation.ObjectAnimator;
import android.animation.ValueAnimator;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * The Ride bar across the bottom of the shell. Expanded (120 px): in the lobby who's up, cadence,
 * resistance and heart rate (only while there are readings), More and the red Start ride pill; riding, the ride's miles first,
 * then power, cadence, resistance and speed, More and Pause (a dark
 * pill), or Resume (red) while paused. Compressed (84 px): the essentials on one strip; the lobby's rider, readings and Start,
 * or the clock, miles, power, cadence and Pause. A grab handle at the top centre (or a swipe down) compresses it; a tap on the
 * handle or a swipe up expands it again, and each kind of screen remembers which it had. Swiping up on the expanded bar opens
 * the Ride sheet, as More does. Missing readings stay "—". It only shows and forwards taps; recording lives in RideService.
 */
final class RideBar extends FrameLayout {
    interface Actions {void toggle();void menu();void heart();}
    /** Heights in design px. */
    static final int EXPANDED_PX=120,COMPACT_PX=84;
    private final MainActivity a;private final Ui u;private final Actions act;private final SharedPreferences state;
    private final LinearLayout lobby,riding,lobbyCompact,ridingCompact;
    // Expanded lobby
    private TextView upLine,cadence,resistance,heart,start;private View cadenceStat,resistanceStat,heartStat;
    // Expanded riding
    private TextView miles,power,rCadence,rResistance,speed,pause;
    // Compact
    private TextView cUp,cCadence,cResistance,cHeart,cStart,cClock,cMiles,cPower,cRCadence,cPause;private FrameLayout cWho;private View cDot;private ObjectAnimator pulse;
    private final View handle;
    private Boolean shownRiding;private String shownRider="",screen="HOME";private boolean compact;
    private float downX,downY;private boolean swiped;private final int slop;private ValueAnimator sizing;

    RideBar(MainActivity a,Actions act){
        super(a);this.a=a;this.u=a.u;this.act=act;slop=ViewConfiguration.get(a).getScaledTouchSlop();
        state=a.getSharedPreferences("shell",Context.MODE_PRIVATE); // this device's layout only; never synced
        GradientDrawable fill=new GradientDrawable();fill.setColor(SURFACE);
        GradientDrawable top=new GradientDrawable();top.setColor(LINE);
        LayerDrawable bg=new LayerDrawable(new Drawable[]{fill,top});bg.setLayerHeight(1,1);bg.setLayerGravity(1,Gravity.TOP|Gravity.FILL_HORIZONTAL);setBackground(bg);
        lobby=lobbyRow();riding=ridingRow();lobbyCompact=lobbyCompactRow();ridingCompact=ridingCompactRow();
        for(View v:new View[]{lobby,riding,lobbyCompact,ridingCompact}){addView(v,new FrameLayout.LayoutParams(-1,-1));v.setVisibility(View.GONE);}
        // The grab handle: 48×5 px, centred on the top edge, in an 80×24 px target.
        FrameLayout h=new FrameLayout(a);View grip=new View(a);grip.setBackground(u.shape(DARK_EDGE,3));
        h.addView(grip,new FrameLayout.LayoutParams(u.m(48),u.m(5),Gravity.CENTER));
        h.setContentDescription("Compress the ride bar");h.setClickable(true);h.setOnClickListener(v->setCompact(!compact,true));
        handle=h;addView(h,new FrameLayout.LayoutParams(u.m(120),u.m(30),Gravity.TOP|Gravity.CENTER_HORIZONTAL));
    }

    // ---------------------------------------------------------------- Expanded
    private LinearLayout lobbyRow(){
        LinearLayout r=u.row();r.setPadding(a.padL(),0,a.padR(),0);
        r.addView(u.glyph(R.drawable.ic_bike,TEXT,38));r.addView(Studio.gap(u,18));
        upLine=u.text("",T_HEADLINE,TEXT,BOLD);upLine.setSingleLine(true);upLine.setEllipsize(android.text.TextUtils.TruncateAt.END);
        r.addView(upLine,new LinearLayout.LayoutParams(u.m(316),-2));
        cadence=num();resistance=num();heart=num();
        cadenceStat=metric("Cadence",cadence);resistanceStat=metric("Resistance",resistance);heartStat=metric("Heart rate",heart);
        heartStat.setContentDescription("Heart rate settings");u.tappable(heartStat,12,act::heart);
        r.addView(cadenceStat);r.addView(u.space(72));r.addView(resistanceStat);r.addView(u.space(72));r.addView(heartStat);
        r.addView(u.fill());
        r.addView(u.moreButton("Ride menu",act::menu));r.addView(u.space(40));
        start=u.button("Start ride",R.drawable.ic_play,Style.START,act::toggle);
        r.addView(start,new LinearLayout.LayoutParams(u.m(300),u.m(76)));
        return r;
    }
    private LinearLayout ridingRow(){
        LinearLayout r=u.row();r.setPadding(u.m(40),0,u.m(32),0);
        miles=num();power=num();rCadence=num();rResistance=num();speed=num();
        r.addView(metric("Distance",miles));r.addView(u.space(72));r.addView(metric("Power",power));r.addView(u.space(72));r.addView(metric("Cadence",rCadence));r.addView(u.space(72));
        r.addView(metric("Resistance",rResistance));r.addView(u.space(72));r.addView(metric("Speed",speed));
        r.addView(u.fill());
        r.addView(u.moreButton("Ride menu",act::menu));r.addView(u.space(40));
        pause=u.button("Pause",R.drawable.ic_pause,Style.SECONDARY,act::toggle);pause.setTextSize(sp(26));
        r.addView(pause,new LinearLayout.LayoutParams(u.m(300),u.m(76)));
        return r;
    }
    private TextView num(){TextView t=u.number("—",N_LARGE);t.setSingleLine(true);return t;}
    /** A bar metric: its 15 px label over the 48 px number (unit in the number's own line). */
    private View metric(String label,TextView value){
        LinearLayout s=u.column();s.addView(u.metricLabel(label),Ui.wrap());s.addView(u.space(2));s.addView(value,Ui.tight(value,.06f,Ui.wrap()));return s;
    }

    // ---------------------------------------------------------------- Compressed
    private LinearLayout lobbyCompactRow(){
        LinearLayout r=u.row();r.setPadding(u.m(40),0,u.m(24),0);
        cWho=new FrameLayout(a);r.addView(cWho,new LinearLayout.LayoutParams(u.m(40),u.m(40)));r.addView(u.space(20));
        cUp=u.text("",sp(24),TEXT,BOLD);cUp.setSingleLine(true);cUp.setMaxWidth(u.m(320));cUp.setEllipsize(android.text.TextUtils.TruncateAt.END);r.addView(cUp);
        cCadence=small();cResistance=small();cHeart=small();
        r.addView(u.space(28));r.addView(cCadence);r.addView(u.space(28));r.addView(cResistance);r.addView(u.space(28));r.addView(cHeart);
        r.addView(u.fill());
        cStart=u.button("Start ride",R.drawable.ic_play,Style.START,act::toggle);cStart.setTextSize(sp(22));
        r.addView(cStart,new LinearLayout.LayoutParams(u.m(220),u.m(56)));
        return r;
    }
    private LinearLayout ridingCompactRow(){
        LinearLayout r=u.row();r.setPadding(u.m(40),0,u.m(24),0);
        cDot=new View(a);GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(RED);cDot.setBackground(d);
        r.addView(cDot,new LinearLayout.LayoutParams(u.m(12),u.m(12)));r.addView(u.space(14));
        cClock=u.number("00:00",sp(40));r.addView(cClock);
        cMiles=small();cPower=small();cRCadence=small();
        r.addView(u.space(40));r.addView(cMiles);r.addView(u.space(28));r.addView(cPower);r.addView(u.space(28));r.addView(cRCadence);
        r.addView(u.fill());
        cPause=u.button("Pause",R.drawable.ic_pause,Style.SECONDARY,act::toggle);cPause.setTextSize(sp(22));
        r.addView(cPause,new LinearLayout.LayoutParams(u.m(220),u.m(56)));
        return r;
    }
    /** "84 rpm": a 30 px condensed number and a 20 px word. */
    private TextView small(){TextView t=u.text("",sp(20),TERTIARY,REGULAR);t.setSingleLine(true);return t;}
    private static CharSequence reading(String value,String word){
        android.text.SpannableStringBuilder b=new android.text.SpannableStringBuilder(value);
        b.setSpan(new android.text.style.AbsoluteSizeSpan(Math.round(sp(30)),true),0,value.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.setSpan(new android.text.style.ForegroundColorSpan(TEXT),0,value.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.setSpan(new android.text.style.TypefaceSpan(Ui.face(CONDENSED)),0,value.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.append(" ").append(word);return b;
    }
    private static void put(TextView t,CharSequence s){if(!s.toString().contentEquals(t.getText()))t.setText(s);}

    // ---------------------------------------------------------------- Compress / expand
    /** The kind of screen in front: each remembers whether the bar was compressed there. */
    void screen(String name){
        if(name.equals(screen) && shownRiding!=null)return;screen=name;
        boolean want=state.getBoolean("bar-compact:"+name,false);if(want!=compact || getLayoutParams()==null || getLayoutParams().height<=0)setCompact(want,false);
    }
    void setCompact(boolean on,boolean remember){
        compact=on;if(remember)state.edit().putBoolean("bar-compact:"+screen,on).apply();
        handle.setContentDescription(on?"Expand the ride bar":"Compress the ride bar");
        showRows();
        ViewGroup.LayoutParams p=getLayoutParams();int to=u.m(on?COMPACT_PX:EXPANDED_PX);if(p==null)return;
        if(sizing!=null)sizing.cancel();
        if(!remember || !Ui.motion() || p.height<=0){p.height=to;setLayoutParams(p);return;}
        ValueAnimator s=ValueAnimator.ofInt(p.height,to);s.setDuration(220);s.setInterpolator(EASE);sizing=s;
        s.addUpdateListener(x->{p.height=(int)x.getAnimatedValue();setLayoutParams(p);});s.start();
    }
    private void showRows(){
        boolean ridingNow=Boolean.TRUE.equals(shownRiding);
        View in=compact?(ridingNow?ridingCompact:lobbyCompact):(ridingNow?riding:lobby);
        for(View v:new View[]{lobby,riding,lobbyCompact,ridingCompact}){
            boolean show=v==in;if(show==(v.getVisibility()==View.VISIBLE))continue;
            v.setVisibility(show?View.VISIBLE:View.GONE);
            if(show && Ui.motion()){v.setAlpha(0f);v.animate().alpha(1f).setDuration(200).setInterpolator(EASE).start();}
        }
        placeChip();handle.bringToFront();
    }
    @Override protected void onAttachedToWindow(){super.onAttachedToWindow();ViewGroup.LayoutParams p=getLayoutParams();if(p!=null && p.height<=0){p.height=u.m(compact?COMPACT_PX:EXPANDED_PX);setLayoutParams(p);}}

    // ---------------------------------------------------------------- Live
    /** Called with every ride change (up to a few times a second); views only change when their text does. */
    private RiderProfiles shownProfiles;
    void update(){
        boolean ridingNow=a.active || a.accumulatedMs>0;String who=a.rider;
        if(shownProfiles!=Household.profiles() || shownRiding==null || ridingNow!=shownRiding || !who.equals(shownRider))layout(ridingNow,who);
        BikeTelemetry.Sample s=a.latest;boolean fresh=s!=null && s.fresh();RideService ride=a.rideService;
        boolean heard=ride!=null && ride.heartFresh();
        String watts=fresh?String.format(Locale.US,"%.0f",s.watts):"—",rpm=fresh?Long.toString(s.cadence):"—",res=fresh?Integer.toString(s.resistance):"—";
        String bpm=heard?String.format(Locale.US,"%.0f",ride.heart.bpm):"—";
        if(ridingNow){
            String mi=a.measuredMs>0?Ui.miles(a.distanceMeters):"—"; // as the riding hero shows them
            put(miles,unit(mi,"mi"));miles.setTextColor("—".equals(mi)?IDLE:TEXT);put(cMiles,reading(mi,"mi"));
            put(power,unit(watts,"W"));put(rCadence,unit(rpm,"rpm"));put(rResistance,res);
            put(speed,unit(fresh?String.format(Locale.US,"%.1f",RoadSpeed.mph(s.watts)):"—","mph"));
            for(TextView t:new TextView[]{power,rCadence,rResistance,speed})t.setTextColor(fresh?TEXT:IDLE);
            u.relabel(pause,a.active?"Pause":"Resume",a.active?R.drawable.ic_pause:R.drawable.ic_play);
            paintPause(pause,u.m(76));pause.setContentDescription(a.active?"Pause ride":"Resume ride");Ui.enable(pause,ride!=null);
            put(cClock,Ui.clock(a.accumulatedMs));put(cPower,reading(watts,"W"));put(cRCadence,reading(rpm,"rpm"));
            ((GradientDrawable)cDot.getBackground()).setColor(a.active?RED:GOLD);
            if(a.active && pulse==null)pulse=Ui.pulse(cDot);else if(!a.active && pulse!=null){pulse.cancel();pulse=null;cDot.setAlpha(1f);}
            u.relabel(cPause,a.active?"Pause":"Resume",a.active?R.drawable.ic_pause:R.drawable.ic_play);
            paintPause(cPause,u.m(56));cPause.setContentDescription(a.active?"Pause ride":"Resume ride");Ui.enable(cPause,ride!=null);
        }else{
            if(pulse!=null){pulse.cancel();pulse=null;}
            put(upLine,"Free ride");put(cUp,riderName(who));
            // Readings only while the bike reports them (heart rate while there is one): no row of zeros.
            cadenceStat.setVisibility(fresh?View.VISIBLE:View.GONE);resistanceStat.setVisibility(fresh?View.VISIBLE:View.GONE);heartStat.setVisibility(heard?View.VISIBLE:View.GONE);
            cCadence.setVisibility(fresh?View.VISIBLE:View.GONE);cResistance.setVisibility(fresh?View.VISIBLE:View.GONE);cHeart.setVisibility(heard?View.VISIBLE:View.GONE);
            put(cadence,unit(rpm,"rpm"));put(resistance,res);put(heart,unit(bpm,"bpm"));
            put(cCadence,reading(rpm,"rpm"));put(cResistance,reading(res,"resistance"));put(cHeart,reading(bpm,"bpm"));
            for(TextView b:new TextView[]{start,cStart}){b.setContentDescription("Start "+riderName(who)+"’s ride");Ui.enable(b,ride!=null && !who.isEmpty());}
        }
    }
    private static CharSequence unit(String value,String unit){return "—".equals(value)?value:Ui.withUnit(value,unit,sp(22),null);}
    /** Pause is the dark pill with a hairline; Resume is red. */
    private void paintPause(TextView b,int h){
        boolean red=!a.active;if(Boolean.valueOf(red).equals(b.getTag()))return;b.setTag(red);
        b.setBackground(u.pressable(red?u.shape(RED,h):u.outline(DARK,DARK_EDGE,h),h));
    }
    /** Swaps between the lobby and riding layouts and repaints the rider. */
    private void layout(boolean ridingNow,String who){
        shownProfiles=Household.profiles();shownRiding=ridingNow;shownRider=who;
        cWho.removeAllViews();TextView av=u.avatar(who,27);av.setTextSize(sp(18));cWho.addView(av,new FrameLayout.LayoutParams(-1,-1));cWho.setContentDescription(riderName(who)+", current rider");
        showRows();
    }
    /** Auto resistance's chip (ResistanceControl hides itself while Auto is off): in the expanded bar, after the readings. */
    private ResistanceControl chip;
    void resistanceChip(ResistanceControl c){chip=c;placeChip();}
    private void placeChip(){
        if(chip==null)return;
        LinearLayout row=compact?null:Boolean.TRUE.equals(shownRiding)?riding:lobby;
        if(row!=null && chip.getParent()==row)return;
        if(chip.getParent() instanceof ViewGroup)((ViewGroup)chip.getParent()).removeView(chip);
        if(row==null)return;
        chip.fill(false);
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-2,-2);p.gravity=Gravity.CENTER_VERTICAL;p.leftMargin=u.m(48);
        int at=-1;for(int i=0;i<row.getChildCount();i++)if(row.getChildAt(i).getLayoutParams() instanceof LinearLayout.LayoutParams && ((LinearLayout.LayoutParams)row.getChildAt(i).getLayoutParams()).weight>0){at=i;break;}
        row.addView(chip,Math.max(0,at),p);
    }

    // ---------------------------------------------------------------- Gestures: swipe up for the Ride sheet (or to expand), down to compress
    @Override public boolean onInterceptTouchEvent(MotionEvent e){
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:downX=e.getX();downY=e.getY();swiped=false;break;
            case MotionEvent.ACTION_MOVE:
                float dy=e.getY()-downY,dx=e.getX()-downX;
                if(!swiped && Math.abs(dy)>slop*2 && Math.abs(dy)>Math.abs(dx)*1.3f){swiped=true;swipe(dy<0);return true;}
        }
        return false;
    }
    @Override public boolean onTouchEvent(MotionEvent e){
        if(e.getActionMasked()==MotionEvent.ACTION_DOWN){downX=e.getX();downY=e.getY();swiped=false;return true;} // empty bar areas still take the swipe
        if(e.getActionMasked()==MotionEvent.ACTION_MOVE && !swiped){float dy=e.getY()-downY;if(Math.abs(dy)>slop*2){swiped=true;swipe(dy<0);}}
        return true;
    }
    private void swipe(boolean up){
        if(up){if(compact)setCompact(false,true);else act.menu();}
        else if(!compact)setCompact(true,true);
    }
    void stop(){if(pulse!=null){pulse.cancel();pulse=null;}}
    /** Holds the live dot's pulse while the shell is out of sight, and lets it go again in front. */
    void hold(boolean held){if(pulse!=null){if(held)pulse.pause();else pulse.resume();}}
}
