package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.InsetDrawable;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.MotionEvent;
import android.widget.*;
import java.util.function.Supplier;
import static app.homegym.bike.Ui.*;

/**
 * Who has the resistance, as a switch with two halves: Manual (the knob) and Auto. The half that has it is filled, Auto's in the
 * colour of the rider. One tap changes it: Auto holds what the rider is riding now, or goes on with a class, a track or the
 * intervals; Manual ends it for the ride. A turn of the knob moves the switch back to Manual by itself. A tap on Auto while it's on
 * opens what it should do, also when the knob was turned while the finger was on its way.
 *
 * Lying on the riding page, on the Auto page and over the shell's ride bar, upright beside the dial in a deck. Both halves are large
 * enough for a hand that's pedalling, and they never change places: Manual is where it was, whatever Auto does.
 */
final class AutoSwitch extends LinearLayout {
    /** What the two halves do. Manual does the same at any time; Auto starts it, or while it's on, opens what it should do. */
    interface Does {void manual(RideService r);void start(RideService r);void more(RideService r);}
    private final Ui u;private final Supplier<RideService> service;
    private final TextView manual,auto;private final GradientDrawable left,right;
    private final Touch.Toggle tap=new Touch.Toggle(400);
    private AutoWords.Who shown;private int mine;private String saidManual="",saidAuto="";private boolean names;
    /** {@code width} and {@code height} of one half and the size of its words, in mockup px. */
    AutoSwitch(Activity a,Ui u,Supplier<RideService> service,float width,float height,float words,boolean upright){
        this(a,u,service,width,height,words,upright,new Does(){
            public void manual(RideService r){r.manualResistance();}
            public void start(RideService r){ResistanceControl.start(a,u,r);}
            public void more(RideService r){ResistanceControl.show(a,u,r);}
        });
    }
    /** Where the halves do something else as well. */
    AutoSwitch(Context c,Ui u,Supplier<RideService> service,float width,float height,float words,boolean upright,Does does){
        super(c);this.u=u;this.service=service;setOrientation(upright?VERTICAL:HORIZONTAL);
        float round=(upright?40:200)/1.5f;int in=u.m(4);setPadding(in,in,in,in);
        GradientDrawable track=u.shape(SURFACE,upright?44/1.5f:200);setBackground(track);u.grey(this,track);
        left=u.shape(0,round);right=u.shape(0,round);
        manual=half("Manual",words,left,round,()->{RideService r=service.get();if(r!=null)does.manual(r);tap.told(false,SystemClock.elapsedRealtime());update();});
        auto=half("Auto",words,right,round,()->{
            RideService r=service.get();if(r==null)return;
            switch(tap.tap(r.resistance.enabled,SystemClock.elapsedRealtime())){
                case ON:does.more(r);break;
                case OFF:does.start(r);break;
                default:
            }
            update();
        });
        addView(manual,new LayoutParams(u.m(width),u.m(height)));addView(auto,new LayoutParams(u.m(width),u.m(height)));
        update();
    }
    private TextView half(String word,float px,GradientDrawable fill,float round,Runnable tap){
        TextView t=u.text(word,sp(px),TEXT,SEMIBOLD);t.setSingleLine(true);t.setGravity(Gravity.CENTER);t.setBackground(fill);return u.tappable(t,round,tap);
    }
    /** A press may start Auto only for the rider, ride and program under that finger. Manual stays available. */
    static void down(Touch.Toggle tap,Supplier<RideService> service){
        long now=SystemClock.elapsedRealtime();
        RideService r=service.get();
        if(r==null){tap.down(now,()->false);return;}
        AutoSource source=r.autoSource();
        Touch.Mark mark=new Touch.Mark(r.resistance,r.sessionId,r.rider);
        tap.down(now,()->service.get()==r && mark.matches(r.resistance,r.sessionId,r.rider) && r.autoSource()==source);
    }
    /** A tap on Auto is for what it said when the finger came down. */
    @Override public boolean dispatchTouchEvent(MotionEvent e){
        int does=e.getActionMasked();if(does==MotionEvent.ACTION_DOWN)down(tap,service);
        boolean taken=super.dispatchTouchEvent(e);
        if(does==MotionEvent.ACTION_UP || does==MotionEvent.ACTION_CANCEL)post(tap.afterClick());
        return taken;
    }
    /** Both halves also take a tap {@code outer} mockup px beyond the switch, above and below it: nothing else is there, and a hand that's pedalling misses less. */
    AutoSwitch reach(float outer){
        int side=getPaddingLeft(),out=u.m(outer),in=side+out;boolean upright=getOrientation()==VERTICAL;
        setBackground(new InsetDrawable(getBackground(),0,out,0,out));setPadding(side,0,side,0);
        for(TextView half:new TextView[]{manual,auto}){
            int top=upright && half==auto?0:in,bottom=upright && half==manual?0:in;half.getLayoutParams().height+=top+bottom;
            half.setBackground(new InsetDrawable(half.getBackground(),0,top,0,bottom));half.setForeground(new InsetDrawable(half.getForeground(),0,top,0,bottom));half.setPadding(0,top,0,bottom);
        }
        return this;
    }
    /** Floats over a page, where nothing else tells of Auto: none of the page's words show through it, and each half says what happened to it. */
    AutoSwitch floating(){setBackground(u.note(200));names=true;shown=null;update();return this;}
    /** Whether Auto can be switched on at all; Manual always can. */
    void able(boolean on){if(auto.isEnabled()!=on)Ui.enable(auto,on);}
    /** Called with every ride change; it's painted again only when somebody else has the resistance. */
    void update(){
        RideService r=service.get();AutoResistance p=r==null?null:r.resistance;AutoWords.Who who=AutoWords.who(p);int color=u.accent();boolean on=who==AutoWords.Who.AUTO;
        tap.shows(on,SystemClock.elapsedRealtime());
        String hand="Manual",motor="Auto";
        if(names && who==AutoWords.Who.KNOB)hand=AutoWords.brief(p,-1);
        else if(names && who!=AutoWords.Who.MANUAL)motor=r.autoJustResumed()?AutoWords.RESUMED:AutoWords.brief(p,p.goal(r.engine.durationMs));
        if(!hand.equals(saidManual)){saidManual=hand;manual.setText(hand);manual.setContentDescription("Manual resistance"+(hand.equals("Manual")?"":", "+hand));}
        if(!motor.equals(saidAuto)){saidAuto=motor;auto.setText(motor);auto.setContentDescription("Auto resistance"+(motor.equals("Auto")?"":", "+motor));}
        if(who==shown && color==mine)return;
        shown=who;mine=color;
        left.setColor(on?0:THUMB);right.setColor(on?color:0);
        manual.setTextColor(TEXT);auto.setTextColor(on?ink(color):who==AutoWords.Who.STOPPED?WARN:TEXT);
        manual.setSelected(!on);auto.setSelected(on);
    }
}
