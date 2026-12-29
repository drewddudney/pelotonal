package app.homegym.bike;

import android.app.*;
import android.content.*;
import android.graphics.PixelFormat;
import android.os.*;
import android.util.Log;
import android.view.*;

/**
 * Brings Ride Together back when the bike wakes. Peloton's own app opens its activation screen as the screen comes on, so a
 * moment later (HomeRules.WAKE_DELAY_MS) Ride Together moves back in front, as it was left: once per wake, not if anyone has
 * touched another app since, never in a loop. Every Ride Together screen counts as Ride Together in front, so it is never
 * covered by the shell. It needs "Display over other apps" (Android 10 blocks
 * background starts otherwise), which is allowed once from the Control Center. Screen-on reaches only registered receivers,
 * so RideApp installs this at every process start, and BootReceiver starts the process after a reboot.
 */
final class WakeWatcher extends BroadcastReceiver implements Application.ActivityLifecycleCallbacks {
    private static final String TAG="WakeWatcher";
    private static WakeWatcher installed;
    private final Application app;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final HomeRules.Wake wake=new HomeRules.Wake();
    private int resumed;
    private boolean displayOff;
    /** The Ride Together screen most recently in front (the wake return brings that one back). */
    private volatile Class<?> lastScreen;
    /** The last video screen (Watch mode, the class player) in front: it runs in its own task, so the wake return brings that task back. */
    private volatile java.lang.ref.WeakReference<Activity> lastVideo=new java.lang.ref.WeakReference<>(null);
    /** The Ride Together screen resumed now, if any (the Mac's screen copy, UpdateLink). */
    private volatile java.lang.ref.WeakReference<Activity> front=new java.lang.ref.WeakReference<>(null);
    private volatile View watch;
    private final Runnable unwatch=this::removeWatch;

    private WakeWatcher(Application app){
        this.app=app;
        PowerManager power=(PowerManager)app.getSystemService(Context.POWER_SERVICE);
        displayOff=power==null || !power.isInteractive();
    }
    static void install(Application app){
        if(installed!=null)return;
        installed=new WakeWatcher(app);
        IntentFilter f=new IntentFilter();
        for(String a:new String[]{Intent.ACTION_SCREEN_ON,Intent.ACTION_SCREEN_OFF,Intent.ACTION_USER_PRESENT,Intent.ACTION_CLOSE_SYSTEM_DIALOGS})f.addAction(a);
        app.registerReceiver(installed,f);app.registerActivityLifecycleCallbacks(installed);
        Log.i(TAG,"Listening for the bike waking (process "+android.os.Process.myPid()+")");
    }
    /** One of Ride Together's screens (the shell, Watch mode, the player) is in front. */
    static boolean inFront(){return installed!=null && installed.resumed>0;}
    static Class<?> lastResumed(){return installed==null?null:installed.lastScreen;}
    /** Watch mode or the class player, if it was the last of Ride Together's screens in front and is still open full screen. */
    static Activity lastVideo(){
        WakeWatcher w=installed;if(w==null)return null;Activity a=w.lastVideo.get();
        if(a==null || a.isFinishing() || a.isDestroyed() || a.isInPictureInPictureMode() || w.lastScreen!=a.getClass())return null;
        return a;
    }
    /** The Ride Together screen in front now (resumed), or null: none is, or the bike is asleep. */
    static Activity front(){
        WakeWatcher w=installed;Activity a=w==null || w.resumed==0?null:w.front.get();
        return a==null || a.isFinishing() || a.isDestroyed()?null:a;
    }
    /** The black sleep cover leaves its activity resumed. Android can also darken the display before pausing it. */
    static boolean manualVisible(){
        if(installed==null)return BuildFlags.QA; // The standalone preview has no wake watcher.
        Activity a=front();
        return a!=null && !installed.displayOff && !ScreenSleep.asleep() && !a.isInPictureInPictureMode();
    }

    @Override public void onReceive(Context c,Intent i){
        String action=i.getAction();if(action==null)return;
        switch(action){
            case Intent.ACTION_SCREEN_OFF:displayOff=true;main.removeCallbacks(countdown);removeWatch();wake.screenOff();break;
            case Intent.ACTION_SCREEN_ON:{displayOff=false;UpdateLink.woke(app); // an update put off with "Later" is offered again
                KeyguardManager k=(KeyguardManager)c.getSystemService(Context.KEYGUARD_SERVICE);if(wake.screenOn(k!=null && k.isKeyguardLocked()))begin();break;}
            case Intent.ACTION_USER_PRESENT:if(wake.userPresent())begin();break;
            case Intent.ACTION_CLOSE_SYSTEM_DIALOGS:{String why=i.getStringExtra("reason");if("homekey".equals(why) || "recentapps".equals(why))wake.touched();break;} // they're choosing for themselves
        }
    }
    private Household house(){return new Household(app.getSharedPreferences("household",Context.MODE_PRIVATE));}
    private void begin(){
        boolean on=house().wakeOpen(),allowed=BikeHome.canComeBack(app);
        if(!on || !allowed){note("stayed put: "+HomeRules.skip(on,allowed,false,false));return;}
        main.removeCallbacks(unwatch);watchTouches();main.postDelayed(countdown,HomeRules.WAKE_DELAY_MS);
    }
    private final Runnable countdown=this::decide;
    private void decide(){
        String skip=HomeRules.skip(house().wakeOpen(),BikeHome.canComeBack(app),inFront(),wake.touchedSinceWake());
        if(skip==null)note(BikeHome.bringBack(app)?"brought back":"Android refused the come-back");else note("stayed put: "+skip);
        // The watcher is the visible window newer Android asks of a background start; it goes once the move has landed.
        main.postDelayed(unwatch,skip==null?1500:0);
    }
    private static void note(String what){Log.i(TAG,"Bike woke: "+what);}
    /** A 1 px window that hears (but never takes) a touch anywhere else: someone using another app calls the come-back off. */
    private void watchTouches(){
        if(watch!=null)return;
        View v=new View(app);
        v.setOnTouchListener((x,e)->{if(e.getActionMasked()==MotionEvent.ACTION_OUTSIDE)wake.touched();return false;});
        WindowManager.LayoutParams p=new WindowManager.LayoutParams(1,1,WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE|WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL|WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH,PixelFormat.TRANSLUCENT);
        p.gravity=Gravity.TOP|Gravity.START;p.setTitle("Ride Together wake");
        try{((WindowManager)app.getSystemService(Context.WINDOW_SERVICE)).addView(v,p);watch=v;}
        catch(RuntimeException e){Log.w(TAG,"No touch watcher this wake",e);} // the come-back still happens, once
    }
    private void removeWatch(){
        View v=watch;watch=null;if(v==null)return;
        try{((WindowManager)app.getSystemService(Context.WINDOW_SERVICE)).removeView(v);}catch(RuntimeException ignored){}
    }

    @Override public void onActivityResumed(Activity a){
        resumed++;lastScreen=a.getClass();front=new java.lang.ref.WeakReference<>(a);
        if(a instanceof WatchActivity || BuildFlags.EXTRAS.player(a.getClass().getName()))lastVideo=new java.lang.ref.WeakReference<>(a);
    }
    @Override public void onActivityPaused(Activity a){resumed=Math.max(0,resumed-1);if(front.get()==a)front=new java.lang.ref.WeakReference<>(null);}
    @Override public void onActivityCreated(Activity a,Bundle b){}
    @Override public void onActivityStarted(Activity a){}
    @Override public void onActivityStopped(Activity a){}
    @Override public void onActivitySaveInstanceState(Activity a,Bundle b){}
    @Override public void onActivityDestroyed(Activity a){}
}
