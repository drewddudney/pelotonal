package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.SystemClock;
import android.text.TextPaint;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * What floats at the bottom of every page, over its fade into black: the dock in the middle, and the ride at its sides.
 *
 * With no ride, a page other than Home has the ride menu and Start Ride at the right (Home has its own), and whatever the bike and
 * a heart strap report at the left. During a ride, going or paused, the dock is marks without words on every page, so that none of
 * them moves from page to page, and the pills beside it are wider: the left one has the clock, the miles and the power, the right
 * one the cadence, the resistance, the ride menu and Pause; Home, which is all about the ride then, only needs the menu and Pause.
 * While Auto is on, its switch floats over the right side ({@link ResistanceControl}). Only Home has a button in the person's colour
 * here: on every other page that is the page's own next thing.
 *
 * A swipe up opens the ride menu. A swipe down puts the dock away for this kind of page and leaves a handle; Start Ride and a ride's
 * own pills always stay. Missing readings are "—". It only shows and forwards taps: recording lives in RideService. Everything
 * between the pills belongs to the page underneath.
 */
final class RideBar extends FrameLayout {
    interface Actions {
        void toggle();void menu();void heart();void go(MainActivity.Screen screen);
    }
    /** Mockup px: how high this strip is, and how far what's in it floats over the screen's edge. */
    static final int HEIGHT=232, LIFT=26, TALL=98;
    /** Mockup px in a pill: where its first figure starts, and the room for its figures (at the right they end before two buttons). */
    private static final int IN=30, LEFT=BarRules.SIDE-IN-24, RIGHT=BarRules.SIDE-IN-183;
    private final MainActivity a;private final Ui u;private final Actions act;private final SharedPreferences state;
    private final Studio.Dock dock;private final View handle;
    private final FrameLayout left,right;private final LinearLayout controls;
    private final Cell clock,miles,power,cadence,resistance;private final TextPaint figures;
    private final ImageView pauseRound;private final Pill pause,start;private long began;
    private View lobby;private TextView lobbyRpm,lobbyResistance,lobbyHeart;
    private MainActivity.Screen screen=MainActivity.Screen.HOME;
    private RideTarget target;
    private Boolean shownRiding,shownActive;private boolean longRide;private String shownRider="";private RiderProfiles shownProfiles;private Race shownRace;private MainActivity.Screen shownScreen;
    private boolean hidden;private float downX,downY;private boolean swiped;private final int slop;

    RideBar(MainActivity a,Actions act){
        super(a);this.a=a;this.u=a.u;this.act=act;slop=ViewConfiguration.get(a).getScaledTouchSlop();
        state=a.getSharedPreferences("shell",Context.MODE_PRIVATE); // this device's layout only; never synced
        setClipChildren(false);
        dock=new Studio.Dock(u,act::go);floating(dock,-2,Gravity.CENTER_HORIZONTAL,0);
        FrameLayout h=new FrameLayout(a);View grip=new View(a);grip.setBackground(u.shape(THUMB,3));
        FrameLayout.LayoutParams low=new FrameLayout.LayoutParams(u.m(64),u.m(6),Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL);low.bottomMargin=u.m(23);h.addView(grip,low);
        h.setContentDescription("Show the pages");h.setClickable(true);h.setOnClickListener(v->hide(false,true));h.setVisibility(GONE);
        handle=h;addView(h,new FrameLayout.LayoutParams(u.m(240),u.m(84),Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL));

        // The ride, beside the dock. A second quick tap on Start Ride lands on one of these when the ride is already going: it isn't meant for them.
        Runnable menu=()->{if(settled())act.menu();};
        Runnable toggle=()->{if(settled() && a.riding() && target!=null && target.matches(a.rideService))act.toggle();};
        left=glass();clock=new Cell(left,"",BarRules.CLOCK);miles=new Cell(left,"miles",BarRules.leastMiles(false));power=new Cell(left,"watts",BarRules.WATTS);
        floating(left,BarRules.SIDE,Gravity.START,Studio.EDGE);
        right=glass();cadence=new Cell(right,"rpm","000");resistance=new Cell(right,"resistance","000");
        u.end(right,inner(R.drawable.ic_expand_less,"Ride menu",menu),99,7,84,84);
        pauseRound=u.end(right,inner(R.drawable.ic_pause,"Pause ride",toggle),7,7,84,84);
        floating(right,BarRules.SIDE,Gravity.END,Studio.EDGE);
        figures=new TextPaint(clock.value.getPaint());
        // The same two controls by themselves: on Home during a ride, and Start Ride on every other page before one.
        controls=u.row();controls.addView(u.moreButton("Ride menu",menu),new LinearLayout.LayoutParams(u.m(TALL),u.m(TALL)));controls.addView(Studio.gap(u,16));
        pause=(Pill)u.button("Pause",R.drawable.ic_pause,Style.GLASS,toggle);pause.setTextSize(sp(28));pause.setPadding(u.m(18),0,u.m(18),0);controls.addView(pause,new LinearLayout.LayoutParams(u.m(210),u.m(TALL)));
        start=(Pill)u.button("Start Ride",R.drawable.rt_ic_play,Style.GLASS,()->{
            if(a.riding() || target==null || !target.matches(a.rideService))return;
            began=SystemClock.uptimeMillis();act.toggle();
        });
        start.setTextSize(sp(28));start.setPadding(u.m(18),0,u.m(18),0);controls.addView(start,new LinearLayout.LayoutParams(u.m(236),u.m(TALL)));
        floating(controls,-2,Gravity.END,Studio.EDGE);
        lobby=lobbyPill();floating(lobby,-2,Gravity.START,Studio.EDGE);
        setFocusable(false);
    }
    private boolean settled(){return BarRules.meant(SystemClock.uptimeMillis()-began);}
    private void floating(View v,int width,int side,int margin){
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(width<0?width:u.m(width),u.m(TALL),Gravity.BOTTOM|side);p.bottomMargin=u.m(LIFT);
        if(side==Gravity.END)p.rightMargin=u.m(margin);else if(side==Gravity.START)p.leftMargin=u.m(margin);addView(v,p);
    }
    private FrameLayout glass(){FrameLayout f=new FrameLayout(a);f.setBackground(u.note(200));f.setClickable(true);return f;}
    /** A round control inside a pill of glass. */
    private ImageView inner(int icon,String says,Runnable run){
        ImageView v=u.iconButton(icon,says,56,0,TEXT,run);v.setBackground(u.pressable(u.shape(0x1fffffff,200),200));int pad=u.m(24);v.setPadding(pad,pad,pad,pad);return v;
    }
    /** A live figure over what it is, at its own place in a pill. Only what changed is set: the bike reports several times a second. */
    private final class Cell {
        final TextView value,label;private final float own;private String least,room;private long needed;private float most;
        Cell(FrameLayout pill,String word,String least){
            this.least=room=least;value=u.number("—",sp(BarRules.FIGURE));value.setTextColor(IDLE);value.setSingleLine(true);u.at(pill,value,0,0,-2,-2);
            label=u.text(word,sp(BarRules.WORD),SECONDARY,MEDIUM);label.setSingleLine(true);u.at(pill,label,0,0,-2,-2);own=label.getPaint().measureText(word);
        }
        /** Its figure is written in another way from now on, and has that one's room at once. */
        void least(String s){least=room=s;}
        /** Whether it needs more or less room from now on. */
        boolean set(String s){
            if(!s.contentEquals(value.getText())){value.setText(s);value.setTextColor("—".equals(s)?IDLE:TEXT);}
            String needs=BarRules.room(s,least);long now=SystemClock.elapsedRealtime();if(needs.length()>=room.length())needed=now;
            String next=BarRules.keep(room,needs,now-needed);if(next.equals(room))return false;room=next;needed=now;return true;
        }
        /** As wide as its figure or the word under it. A ride's name has no room of its own: it may run on under the space beside the clock. */
        float wide(float scale){return Math.max(own,figures.measureText(room)*scale);}
        /** Puts it at {@code x}, on the same two lines as the others, with {@code space} until the next one starts. */
        void stand(float x,float scale,float space){
            float size=BarRules.FIGURE*scale;value.setTextSize(sp(size));place(value,x,54-RideScreen.ASCENT*size,Math.round(space)+u.m(4));
            most=space-u.m(14);word();
        }
        void name(String s){if(!s.contentEquals(label.getText())){label.setText(s);word();}}
        /** The word on its line; a ride's name that's too wide is a little smaller. */
        private void word(){
            label.setTextSize(sp(BarRules.WORD));float w=label.getPaint().measureText(label.getText().toString()),size=BarRules.WORD*(own>0 || w<=most?1:Math.max(.8f,most/w));
            label.setTextSize(sp(size));place(label,x(value),81-RideScreen.ASCENT*size,-2);
        }
        private float x(View v){return ((FrameLayout.LayoutParams)v.getLayoutParams()).leftMargin;}
        private void place(View v,float x,float y,int width){
            FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)v.getLayoutParams();p.leftMargin=Math.round(x);p.topMargin=u.m(y);p.width=width;v.setLayoutParams(p);
        }
    }
    /** One size for the figures of both pills, and in each pill the same space between any two. */
    private void arrange(){
        float gap=u.m(BarRules.GAP),scale=Math.min(BarRules.scale(u.m(LEFT),gap,clock.wide(1),miles.wide(1),power.wide(1)),BarRules.scale(u.m(RIGHT),gap,cadence.wide(1),resistance.wide(1),0));
        float[] one=BarRules.starts(u.m(LEFT),clock.wide(scale),miles.wide(scale),power.wide(scale)),two=BarRules.starts(u.m(RIGHT),cadence.wide(scale),resistance.wide(scale),0);
        clock.stand(u.m(IN)+one[0],scale,one[1]-one[0]);miles.stand(u.m(IN)+one[1],scale,one[2]-one[1]);power.stand(u.m(IN)+one[2],scale,u.m(LEFT)-one[2]);
        cadence.stand(u.m(IN)+two[0],scale,two[1]-two[0]);resistance.stand(u.m(IN)+two[1],scale,two[2]-two[1]);
    }
    /**
     * Before a ride: what the bike and a strap report, only while they do. Heart rate opens its settings. Each has the room of the
     * longest it says, and the words are as large as all three together allow.
     */
    private View lobbyPill(){
        LinearLayout r=u.row();r.setBackground(u.note(200));r.setClickable(true);r.setPadding(u.m(26),0,u.m(26),0);
        TextView[] all={lobbyRpm=u.text("",sp(24),SECONDARY,SEMIBOLD),lobbyResistance=u.text("",sp(24),SECONDARY,SEMIBOLD),lobbyHeart=u.text("",sp(24),SECONDARY,SEMIBOLD)};
        String[] longest={"000 rpm","Resistance 000","000 bpm"};float[] wide=new float[3];for(int i=0;i<3;i++)wide[i]=all[i].getPaint().measureText(longest[i]);
        float size=24*BarRules.scale(u.m(BarRules.LOBBY-2*26-2*22),0,wide);
        for(int i=0;i<3;i++){
            TextView t=all[i];t.setTextSize(sp(size));t.setSingleLine(true);t.setGravity(Gravity.CENTER_VERTICAL);t.setMinWidth((int)t.getPaint().measureText(longest[i]));
            LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-2,-1);if(i>0)p.leftMargin=u.m(22);r.addView(t,p);
        }
        lobbyHeart.setContentDescription("Heart rate settings");lobbyHeart.setClickable(true);lobbyHeart.setOnClickListener(v->act.heart());
        return r;
    }

    // ---------------------------------------------------------------- The page in front
    void screen(MainActivity.Screen s){
        screen=s;hide(state.getBoolean("bar-compact:"+s.name(),false),false);update();
    }
    /** Puts the dock away (or back). Remembered for this kind of page when {@code remember}. */
    void setCompact(boolean on,boolean remember){hide(on,remember);}
    private void hide(boolean on,boolean remember){
        if(remember)state.edit().putBoolean("bar-compact:"+screen.name(),on).apply();
        if(on==hidden && dock.getVisibility()==(on?GONE:VISIBLE))return;hidden=on;
        dock.animate().cancel();handle.setVisibility(on?VISIBLE:GONE);update();
        if(!remember || !Ui.motion()){dock.setTranslationY(0);dock.setAlpha(1f);dock.setVisibility(on?GONE:VISIBLE);return;}
        float off=u.m(TALL+LIFT);dock.setVisibility(VISIBLE);if(!on)dock.setTranslationY(off);
        dock.animate().translationY(on?off:0).setDuration(220).setInterpolator(EASE).withEndAction(()->{if(hidden)dock.setVisibility(GONE);dock.setTranslationY(0);}).start();
    }

    /** How much of a web page's bottom this strip covers, in mockup px: with the dock away too, for Start Ride and a ride's pills stay. */
    int covers(){return LIFT+TALL+18;}

    // ---------------------------------------------------------------- Live
    /** Called with every ride change (up to a few times a second); views only change when their words do. */
    void update(){
        boolean riding=a.riding(),home=screen==MainActivity.Screen.HOME;RideService ride=a.rideService;
        if(target==null ? ride!=null : !target.matches(ride)){
            RideTarget.cancel(start);RideTarget.cancel(pause);RideTarget.cancel(pauseRound);
            target=ride==null?null:new RideTarget(ride);
        }
        if(shownRiding==null || riding!=shownRiding || !a.rider.equals(shownRider) || shownProfiles!=Household.profiles() || shownRace!=Household.race() || shownScreen!=screen){
            shownRiding=riding;shownRider=a.rider;shownProfiles=Household.profiles();shownRace=Household.race();shownScreen=screen;shownActive=null;
            show(left,riding && !home);show(right,riding && !home);show(controls,riding==home);show(pause,riding);show(start,!riding);
            start.setCompoundDrawablesRelative(u.sized(R.drawable.rt_ic_play,readable(u.accent(),NOTE),26,26),null,null,null);dock.show(screen,a.rider,!riding);
            if(!riding)for(Cell c:new Cell[]{clock,miles,power,cadence,resistance})c.room=c.least; // the next ride starts with the usual room
            arrange();
        }
        BikeTelemetry.Sample s=a.latest;boolean fresh=s!=null && s.fresh();
        if(riding){
            show(lobby,false);
            boolean hour=BarRules.anHour(a.accumulatedMs),other=hour!=longRide;if(other){longRide=hour;miles.least(BarRules.leastMiles(hour));}
            if(other | clock.set(Ui.clock(a.accumulatedMs)) | miles.set(a.measuredMs>0?BarRules.miles(a.distanceMeters,hour):"—") | power.set(fresh?BarRules.watts(s.watts):"—")
                | cadence.set(fresh?Long.toString(s.cadence):"—") | resistance.set(fresh?Integer.toString(s.resistance):"—"))arrange();
            clock.name(a.active?a.rideKindShort():"Paused");
            if(shownActive==null || shownActive!=a.active){
                shownActive=a.active;String says=a.active?"Pause ride":"Resume ride";
                clock.label.setTextColor(a.active?SECONDARY:WARN);
                u.relabel(pause,a.active?"Pause":"Resume",a.active?R.drawable.ic_pause:R.drawable.rt_ic_play);pause.style(a.active?Style.GLASS:Style.START);pause.setContentDescription(says);
                pauseRound.setImageDrawable(u.icon(a.active?R.drawable.ic_pause:R.drawable.rt_ic_play,a.active?TEXT:readable(u.accent(),NOTE)));pauseRound.setContentDescription(says);
            }
            Ui.enable(pause,ride!=null);Ui.enable(pauseRound,ride!=null);
        }else{
            boolean heard=ride!=null && ride.heartFresh(),turning=fresh && s.cadence>0;
            show(lobbyRpm,turning);show(lobbyResistance,turning);show(lobbyHeart,heard);show(lobby,!home && !hidden && (turning || heard));
            int apart=turning?u.m(22):0;LinearLayout.LayoutParams p=(LinearLayout.LayoutParams)lobbyHeart.getLayoutParams();if(p.leftMargin!=apart){p.leftMargin=apart;lobbyHeart.setLayoutParams(p);}
            if(turning){MainActivity.setText(lobbyRpm,s.cadence+" rpm");MainActivity.setText(lobbyResistance,"Resistance "+s.resistance);}
            if(heard)MainActivity.setText(lobbyHeart,Math.round(ride.heart.bpm)+" bpm");
            start.setContentDescription("Start "+riderName(a.rider)+"’s ride");Ui.enable(start,ride!=null && !a.rider.isEmpty());
        }
    }
    private static void show(View v,boolean on){int want=on?VISIBLE:GONE;if(v.getVisibility()!=want)v.setVisibility(want);}

    // ---------------------------------------------------------------- Gestures: swipe up for the ride menu (or to bring the dock back), down to put it away
    /** Start Ride has just gone and the ride's pill has no size yet: a second quick tap there is nobody's, and never the page's behind the bar. */
    @Override public boolean onTouchEvent(MotionEvent e){return !settled() || super.onTouchEvent(e);}
    @Override public boolean onInterceptTouchEvent(MotionEvent e){
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:downX=e.getX();downY=e.getY();swiped=false;break;
            case MotionEvent.ACTION_MOVE:
                float dy=e.getY()-downY,dx=e.getX()-downX;
                if(!swiped && Math.abs(dy)>slop*2 && Math.abs(dy)>Math.abs(dx)*1.3f){swiped=true;if(dy<0){if(hidden)hide(false,true);else act.menu();}else if(!hidden)hide(true,true);return true;}
        }
        return false;
    }
}
