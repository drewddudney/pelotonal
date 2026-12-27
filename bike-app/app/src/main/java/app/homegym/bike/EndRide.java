package app.homegym.bike;

import android.content.Context;
import android.view.Gravity;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * The one "end workout" flow, shared by the app, Watch mode and Scenic: "End workout?" over the ride's four numbers
 * (eyebrow over condensed number), Save as the white pill, Keep riding as words, and Discard in red words on the left, which
 * asks again. Saved or discarded, RideService pauses the music.
 */
final class EndRide {
    private EndRide(){}
    interface Done {void saved();void discarded();void failed();}

    /**
     * Pauses the ride and asks to save, keep or discard it. Returns null when there's nothing to finish. From the Ride sheet (whose
     * host can resume the ride its own way), a ride that was recording is picked up again by "Keep riding"; elsewhere it stays paused.
     */
    static Ui.Sheet ask(Context c,Ui u,RideService ride,Done done){
        if(ride==null || (ride.engine.durationMs==0 && !ride.engine.active))return null;
        boolean wasActive=ride.engine.active;
        ride.userPause();
        RideEngine e=ride.engine;boolean measured=Leaderboard.measured(e.workJoules,e.measuredMs,e.durationMs);
        Ui.Sheet s=u.sheet("End workout?",measured?null:"No bike readings, so no distance");
        LinearLayout stats=u.row();stats.setGravity(Gravity.TOP);
        stats.addView(stat(u,"Time",Ui.clock(e.durationMs),null),Ui.weight(1));
        stats.addView(stat(u,"Distance",measured?Ui.miles(e.distanceMeters):"—","mi"),Ui.weight(1));
        stats.addView(stat(u,"Calories",measured?Long.toString(Math.round(e.calories())):"—","kcal"),Ui.weight(1));
        stats.addView(stat(u,"Heart rate",e.heartMs>0?String.format(Locale.US,"%.0f",e.averageHeart()):"—","avg bpm"),Ui.weight(1));
        s.body.addView(u.space(36));s.body.addView(stats,new LinearLayout.LayoutParams(-1,-2));s.body.addView(u.space(8));
        // "Keep riding" resumes only where the host's own Resume is at hand (the Ride sheet); elsewhere the ride stays paused, and says so.
        RideMenu.Callbacks host=wasActive && done instanceof RideMenu.Callbacks?(RideMenu.Callbacks)done:null;
        String lost=Ui.clock(e.durationMs)+(measured?"  ·  "+Ui.miles(e.distanceMeters)+" mi":"");
        s.leading("Discard",Style.DANGER,()->u.sheet("Discard this ride?",lost+" won’t be saved")
                .action("Cancel",Style.SECONDARY,null,true)
                .action("Discard",Style.DANGER,()->{if(ride.discard())done.discarded();else done.failed();},true).show())
            .action(host!=null?"Keep riding":"Keep paused",Style.SECONDARY,host!=null?host::toggle:null,true)
            .action("Save",Style.PRIMARY,()->{if(ride.saveRide())done.saved();else done.failed();},true);
        flush(s);
        return s.show(700);
    }
    /** The leading words (Discard) on the content edge, not inset by a button's padding. */
    private static void flush(Ui.Sheet s){android.view.View lead=s.actions.getChildAt(0);lead.setPadding(0,0,lead.getPaddingRight(),0);}
    /** A metric label over a condensed number and its unit; "—" alone when there's nothing measured. */
    private static LinearLayout stat(Ui u,String label,String value,String unit){
        LinearLayout c=u.column();c.addView(u.metricLabel(label));c.addView(u.space(12));
        TextView n=u.number(unit==null || "—".equals(value)?value:Ui.withUnit(value,unit,sp(22),null),N_STAT);n.setSingleLine(true);n.setTextColor("—".equals(value)?IDLE:TEXT);
        c.addView(n,Ui.tight(n,.08f,Ui.wrap()));return c;
    }
}
