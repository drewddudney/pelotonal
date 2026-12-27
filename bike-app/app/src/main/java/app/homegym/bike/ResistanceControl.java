package app.homegym.bike;

import android.app.Activity;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * Auto resistance's chip, shown only while Auto is on for the ride (RideService.resistance.enabled): quiet words, no pill. Its
 * state after a green dot ("● Auto · 32"; tap: the settings sheet) and a one-tap "Manual". It lives in the Ride bar on the shell
 * (RideBar.resistanceChip) and in the deck on Watch mode (inDeck), never as a strip over the screen or its menu buttons. With Auto off there's no chip: the settings are in the Ride sheet and the Control Center (show).
 */
final class ResistanceControl extends LinearLayout {
    private final Ui u;
    private final java.util.function.Supplier<RideService> service;
    private final LinearLayout auto;
    private final TextView label,manual;
    private GradientDrawable indicator;
    private boolean boxed;
    ResistanceControl(Activity a,Ui u,java.util.function.Supplier<RideService> service){
        super(a);this.u=u;this.service=service;setOrientation(HORIZONTAL);setGravity(Gravity.CENTER_VERTICAL);
        auto=u.row();
        View dot=new View(a);GradientDrawable d=new GradientDrawable();indicator=d;d.setShape(GradientDrawable.OVAL);d.setColor(GREEN);dot.setBackground(d);
        auto.addView(dot,new LinearLayout.LayoutParams(u.m(8),u.m(8)));auto.addView(u.space(10));
        label=u.text("Auto resistance",sp(22),TEXT,SEMIBOLD);label.setSingleLine(true);auto.addView(label);
        auto.setPadding(u.m(4),u.m(12),u.m(4),u.m(12));
        u.tappable(auto,8,()->{RideService r=service.get();if(r!=null)show(a,u,r);});
        manual=u.text("Manual",sp(20),SECONDARY,SEMIBOLD);manual.setPadding(u.m(12),u.m(12),u.m(4),u.m(12));
        u.tappable(manual,8,()->{RideService r=service.get();if(r!=null)r.manualResistance();update();});
        addView(auto,Ui.wrap());addView(u.space(20));addView(manual,Ui.wrap());
        update();
    }
    /** Filling a narrow column: slightly smaller words. */
    void fill(boolean narrow){label.setTextSize(sp(narrow?20:22));manual.setTextSize(sp(narrow?18:20));}
    void update(){
        RideService r=service.get();boolean on=r!=null && (r.resistance.enabled || r.resistance.locked());
        MainActivity.setText(label,r==null?"Auto resistance":r.resistanceLabel());
        int color=r!=null && r.resistance.locked()?WARN:GREEN;if(indicator.getColor()==null || indicator.getColor().getDefaultColor()!=color)indicator.setColor(color);
        auto.setContentDescription("Auto resistance settings");manual.setContentDescription("Manual resistance");
        int v=on && !boxed?View.VISIBLE:View.GONE;if(getVisibility()!=v)setVisibility(v);
    }
    /** In the video box nothing shows over the video. */
    void boxed(boolean inBox){boxed=inBox;update();}
    /** Watch mode: first in the ride deck's controls at the bottom right, where it stays with the numbers it changes. */
    static ResistanceControl inDeck(Activity a,Ui u,LinearLayout into,java.util.function.Supplier<RideService> service){
        ResistanceControl control=new ResistanceControl(a,u,service);
        LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(-2,-2);p.gravity=Gravity.CENTER_VERTICAL|Gravity.END;
        into.addView(control,0,p);return control;
    }
    /**
     * The settings, in the sheet style: labels and values only. Hold or Intervals as underlined words, slim sliders (label left,
     * value right), then the actions. The state shows only when it says more than the button: Auto running, a fault, or why it
     * can't start.
     */
    static Ui.Sheet show(Activity a,Ui u,RideService ride){
        AutoResistance policy=ride.resistance;
        Ui.Sheet s=u.sheet("Auto resistance",null);
        LinearLayout col=s.body;
        String readiness=ride.latest==null || ride.latest.hardware==null?"Waiting for fresh bike packets":ride.latest.hardware.problem(android.os.SystemClock.elapsedRealtime());
        boolean blocked=ride.resistanceVersion()!=AutoResistance.CHECKED_VERSION || !readiness.isEmpty();
        LinearLayout status=u.status(policy.enabled?GREEN:policy.locked()?WARN:IDLE,readiness.isEmpty()?policy.why:readiness);((TextView)status.getChildAt(2)).setTextSize(sp(22));
        status.setPadding(0,u.m(24),0,0);status.setVisibility(policy.enabled || policy.locked() || blocked?View.VISIBLE:View.GONE);col.addView(status);col.addView(u.space(16));
        final String[] profile={"intervals".equals(policy.profile)?"intervals":"hold"};
        final int[] hold={policy.hold},work={policy.work},ceiling={new Household(a.getSharedPreferences("household",0)).resistanceCeiling(ride.rider)};
        FrameLayout modes=new FrameLayout(a);
        Runnable[] paint={null};
        paint[0]=()->{modes.removeAllViews();modes.addView(u.segmented(new String[]{"Hold","Intervals"},profile[0].equals("intervals")?1:0,i->{profile[0]=i==1?"intervals":"hold";paint[0].run();}));};
        paint[0].run();col.addView(modes);col.addView(u.space(8));col.addView(u.divider());
        slider(u,col,"Hold / recovery target",hold,0,100);slider(u,col,"Interval work target",work,0,100);
        col.addView(u.space(14));col.addView(u.divider());
        slider(u,col,"Rider maximum",ceiling,1,100);
        col.addView(u.caption("Goes up only after two minutes of riding at a steady cadence, one point at a time. Turn the knob and it stops."));
        Runnable apply=()->ride.resistanceSettings(profile[0],hold[0],work[0],ceiling[0]);
        s.leading("Manual",Style.SECONDARY,ride::manualResistance);
        View lead=s.actions.getChildAt(0);lead.setPadding(0,0,lead.getPaddingRight(),0); // words on the content edge
        boolean enabling=!policy.enabled;
        s.action(enabling?"Enable for this ride":"Apply targets",Style.PRIMARY,()->{
            apply.run();
            // A sheet opened while Auto was on cannot re-arm it after a knob/fault event behind the sheet.
            if(enabling && !ride.enableResistance()){
                String why=ride.latest==null || ride.latest.hardware==null?"Waiting for fresh bike packets":ride.latest.hardware.problem(android.os.SystemClock.elapsedRealtime());
                MainActivity.setText((TextView)status.getChildAt(2),why.isEmpty()?policy.why:why);status.setVisibility(View.VISIBLE);return;
            }
            s.dialog.dismiss();
        },false);
        if(blocked)Ui.enable(s.actions.getChildAt(s.actions.getChildCount()-1),false);
        RideMenu.keepImmersive(a,s);s.show(760);return s;
    }
    /** A setting's name on the left and its value on the right, then the slim slider across. */
    private static void slider(Ui u,LinearLayout col,String label,int[] value,int min,int max){
        LinearLayout top=u.row();top.setPadding(0,u.m(18),0,0);
        top.addView(u.text(label,sp(24),TEXT,MEDIUM),Ui.weight(1));
        TextView v=u.text(Integer.toString(value[0]),sp(24),TEXT,SEMIBOLD);top.addView(v);col.addView(top);
        SeekBar bar=MixerSheet.slider(u);bar.setMin(min);bar.setMax(max);bar.setProgress(value[0]);bar.setContentDescription(label);
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onProgressChanged(SeekBar b,int n,boolean from){value[0]=n;v.setText(Integer.toString(n));}
            public void onStartTrackingTouch(SeekBar b){}public void onStopTrackingTouch(SeekBar b){}
        });col.addView(bar,new LinearLayout.LayoutParams(-1,u.m(56)));col.addView(u.space(4));
    }
}
