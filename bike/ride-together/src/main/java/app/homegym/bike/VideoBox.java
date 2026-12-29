package app.homegym.bike;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.Rect;
import android.graphics.drawable.Icon;
import android.util.Log;
import android.util.Rational;
import java.lang.ref.WeakReference;
import java.util.ArrayList;

/**
 * The video box: Watch mode or the class player shrunk into Android's own picture-in-picture window, which floats over Ride
 * Together's screens and other apps. One box at a time (a new one closes the old). The box is just video: it
 * never starts, pauses or relabels a ride. Its window carries two actions, play/pause and close; tapping it shows Android's
 * controls, whose middle button expands it back to the full screen. Main process, main thread.
 *
 * Android decides where the box sits (bottom right by default on the Bike+'s Android 10). The rider can drag it, for example
 * to the top right, and Android puts the next box from the same screen back there.
 */
final class VideoBox {
    private VideoBox(){}
    /** What a box screen does when its window's buttons are pressed, or another box replaces it. */
    interface Host {
        /** Play/pause from the box's own button: the rider's choice, kept until they press it again. */
        void toggleBox();
        /** Close the box (its place is remembered first where the screen remembers places). */
        void closeBox();
        /** Back or forward by this many seconds, on the show's own video. Never the ride: seeking adds no ride time. */
        void seekBox(int seconds);
    }
    static final String ACTION="app.homegym.bike.action.VIDEO_BOX";
    static final int TOGGLE=1,CLOSE=2,BACK=3,FORWARD=4;
    static final int SEEK_SECONDS=10;
    private static final String TAG="VideoBox";
    private static WeakReference<Activity> current=new WeakReference<>(null);
    private static BroadcastReceiver receiver;

    /** Picture-in-picture is available on this tablet (the Bike+ lists it; some builds strip it). */
    static boolean supported(Context c){return c.getPackageManager().hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE);}
    /** Where it isn't, and when Android didn't open the box: {@code what} ("The show") stays full screen. */
    static Ui.Sheet missing(Ui u){return u.sheet("No Mini Player","This bike can’t keep a video over other pages.").action("OK",Ui.Style.PRIMARY,null,true).show();}
    static Ui.Sheet refused(Ui u,String what){return u.sheet("Mini Player Didn’t Open",what+" goes on here.").action("OK",Ui.Style.PRIMARY,null,true).show();}
    /** The open box's screen, or null. */
    static Activity current(){Activity a=current.get();return a==null || a.isFinishing() || a.isDestroyed()?null:a;}
    /** A screen became a box. Any other box closes: Android shows one picture-in-picture window at a time. */
    static void opened(Activity a){
        Activity old=current();
        if(old!=null && old!=a && old instanceof Host){Log.i(TAG,"A new box replaces the old one");((Host)old).closeBox();}
        current=new WeakReference<>(a);listen(a.getApplicationContext());
        Log.i(TAG,"Box open: "+a.getClass().getSimpleName());
    }
    /** Where a box screen's window is on screen now (empty unless it's in picture-in-picture). */
    static Rect bounds(Activity a){
        Rect r=new Rect();if(!a.isInPictureInPictureMode())return r;
        android.view.View d=a.getWindow().getDecorView();int[] at=new int[2];d.getLocationOnScreen(at);r.set(at[0],at[1],at[0]+d.getWidth(),at[1]+d.getHeight());return r;
    }
    /**
     * How long a screen that isn't shown waits before it goes with its box. Android says "no longer a box" when the rider makes it large
     * and when they close it. Closed with its X, the screen has been stopped before that (Android 10 to 16) and stays so; made large, it is
     * started again at once.
     */
    static final long GONE_MS=1200;
    /** The screen left the box (expanded to full screen, or closed). */
    static void closed(Activity a){
        if(current.get()!=a)return;
        current=new WeakReference<>(null);Log.i(TAG,"Box closed");
    }
    /** Android decides where a box first appears (bottom right on the Bike+); the first few boxes say it can be dragged anywhere. */
    static final int TIPS=3;static final long TIP_MS=4500;
    static boolean tipDue(Context c){
        SharedPreferences p=c.getSharedPreferences("household",Context.MODE_PRIVATE);int n=p.getInt("box-tips",0);
        if(n>=TIPS)return false;p.edit().putInt("box-tips",n+1).apply();return true;
    }
    static final String TIP="Drag it anywhere";
    /** Closes the open box, if any (opening Watch mode or the class player full screen, or a new box). */
    static void close(){Activity a=current();if(a instanceof Host)((Host)a).closeBox();}

    /** What the box's window shows: 16:9, the play/pause and close buttons, and where the video sits now (for the animation). */
    static PictureInPictureParams params(Context c,boolean playing,Rect source){
        // Back 10 s, play/pause, forward 10 s: Android 10 shows three. Android's own close and expand stay as they are.
        ArrayList<RemoteAction> actions=new ArrayList<>();
        actions.add(new RemoteAction(Icon.createWithResource(c,R.drawable.ic_replay),"Back 10 s","Back 10 seconds",action(c,BACK)));
        actions.add(new RemoteAction(Icon.createWithResource(c,playing?R.drawable.ic_pause:R.drawable.rt_ic_play),playing?"Pause":"Play",playing?"Pause the video":"Play the video",action(c,TOGGLE)));
        actions.add(new RemoteAction(Icon.createWithResource(c,R.drawable.ic_forward),"Forward 10 s","Forward 10 seconds",action(c,FORWARD)));
        PictureInPictureParams.Builder b=new PictureInPictureParams.Builder().setAspectRatio(new Rational(16,9)).setActions(actions);
        if(source!=null && !source.isEmpty())b.setSourceRectHint(source);
        return b.build();
    }
    /** The box's buttons, as Android's picture-in-picture window sends them (QA sends the very same ones). */
    static PendingIntent action(Context c,int cmd){
        return PendingIntent.getBroadcast(c,cmd,new Intent(ACTION).setPackage(c.getPackageName()).putExtra("cmd",cmd),PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
    }
    private static void listen(Context app){
        if(receiver!=null)return;
        receiver=new BroadcastReceiver(){@Override public void onReceive(Context c,Intent i){
            Activity a=current();int cmd=i.getIntExtra("cmd",0);
            if(!(a instanceof Host)){Log.i(TAG,"Box button "+cmd+" with no box open");return;}
            if(cmd==TOGGLE)((Host)a).toggleBox();else if(cmd==CLOSE)((Host)a).closeBox();
            else if(cmd==BACK)((Host)a).seekBox(-SEEK_SECONDS);else if(cmd==FORWARD)((Host)a).seekBox(SEEK_SECONDS);
        }};
        // Keep these buttons private on the Android 10 bike as well as on newer tablets.
        androidx.core.content.ContextCompat.registerReceiver(app,receiver,new IntentFilter(ACTION),
                androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED);
    }
}
