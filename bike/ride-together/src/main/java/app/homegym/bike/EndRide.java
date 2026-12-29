package app.homegym.bike;

import android.content.Context;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * The one way a ride is ended by hand, shared by the app, the class player and Watch mode: "End Ride?" over the ride's four
 * numbers, Save in the rider's color, Keep Riding beside it, and Discard in red words on the left, which asks again. Saved or
 * discarded, RideService pauses the music. The question is about the ride that was open when it was asked: when that ends some
 * other way (on the rider's watch), the question closes, and none of its answers reaches the next ride.
 */
final class EndRide {
    private EndRide(){}
    interface Done {void saved();void discarded();void failed();}

    /**
     * Pauses the ride and asks to save, keep or discard it. Returns null when there's nothing to finish. From the Ride sheet (whose
     * host can resume the ride its own way), a ride that was recording is picked up again by "Keep Riding"; elsewhere it stays paused.
     */
    static Ui.Sheet ask(Context c,Ui u,RideService ride,Done done){
        if(ride==null || (ride.engine.durationMs==0 && !ride.engine.active))return null;
        boolean wasActive=ride.engine.active;String session=ride.sessionId;
        ride.userPause();
        RideEngine e=ride.engine;boolean measured=Leaderboard.measured(e.workJoules,e.measuredMs,e.durationMs);
        Ui.Sheet s=u.sheet("End Ride?",measured?null:"No bike readings, so no distance");
        LinearLayout stats=u.row();stats.setGravity(Gravity.TOP);
        stats.addView(stat(u,"Time",Ui.clock(e.durationMs),null),Ui.weight(1));
        stats.addView(stat(u,"Distance",measured?Ui.miles(e.distanceMeters):"—","mi"),Ui.weight(1));
        stats.addView(stat(u,"Calories",measured?HistoryScreen.whole(e.calories()):"—","cal"),Ui.weight(1));
        stats.addView(stat(u,"Heart Rate",e.heartMs>0?String.format(Locale.US,"%.0f",e.averageHeart()):"—","avg bpm"),Ui.weight(1));
        s.body.addView(u.space(36));s.body.addView(stats,new LinearLayout.LayoutParams(-1,-2));s.body.addView(u.space(8));
        // "Keep Riding" resumes only where the host's own Resume is at hand (the Ride sheet); elsewhere the ride stays paused, and says so.
        // The watch may have resumed it while the question stood: the ride does what the button says, whatever it did in the meantime.
        RideMenu.Callbacks host=wasActive && done instanceof RideMenu.Callbacks?(RideMenu.Callbacks)done:null;
        String lost=Ui.clock(e.durationMs)+(measured?" · "+Ui.miles(e.distanceMeters)+" mi":"");
        s.leading("Discard",Style.DANGER,()->during(u,ride,session,u.sheet("Discard This Ride?",lost+" won’t be saved")
                .action("Cancel",Style.SECONDARY,null,true)
                .action("Discard",Style.DANGER,()->{if(!session.equals(ride.sessionId))return;if(ride.discard())done.discarded();else done.failed();},true)).show())
            .action(host!=null?"Keep Riding":"Keep Paused",Style.SECONDARY,()->{
                boolean goes=host!=null;if(!session.equals(ride.sessionId) || goes==ride.engine.active)return;if(goes)host.toggle();else ride.userPause();
            },true)
            .action("Save",Style.PRIMARY,()->{if(!session.equals(ride.sessionId))return;if(ride.saveRide())done.saved();else done.failed();},true);
        return during(u,ride,session,s).show(700);
    }
    /** What {@link Done#failed} says, on every screen. */
    static Ui.Sheet notSaved(Ui u){return u.sheet("Ride Not Saved","Something went wrong saving. The ride is still paused, so nothing is lost.").action("OK",Style.PRIMARY,null,true).show();}
    /** Closes {@code s} as soon as its ride is over; a note that says why goes on over the page. (On the sheet's own view: the screens set the dialog's one dismiss listener themselves.) */
    private static Ui.Sheet during(Ui u,RideService ride,String session,Ui.Sheet s){
        RideService.Listener over=()->{if(!session.equals(ride.sessionId))s.frame.post(()->{
            TextView note=s.frame.findViewWithTag("note");s.dialog.dismiss();if(note!=null)u.note((android.app.Activity)u.context,note.getText().toString());
        });};
        s.frame.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
            public void onViewAttachedToWindow(View v){ride.addListener(over);}
            public void onViewDetachedFromWindow(View v){ride.removeListener(over);}
        });
        return s;
    }
    /** What a number is, and under it the number with its unit; "—" alone when there's nothing measured. */
    private static LinearLayout stat(Ui u,String label,String value,String unit){
        LinearLayout c=u.column();c.addView(u.metricLabel(label));c.addView(u.space(12));
        TextView n=u.number(unit==null || "—".equals(value)?value:Ui.withUnit(value,unit,sp(22),MEDIUM),N_STAT);n.setSingleLine(true);n.setTextColor("—".equals(value)?IDLE:TEXT);
        c.addView(n,Ui.tight(n,.08f,Ui.wrap()));return c;
    }
}
