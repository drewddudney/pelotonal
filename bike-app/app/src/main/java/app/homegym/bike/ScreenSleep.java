package app.homegym.bike;

import android.app.*;
import android.os.*;
import android.util.Log;
import android.view.*;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Proxy;
import java.util.*;

/**
 * Puts the screen to sleep when the bike is left alone (IdleRules). Rides and shows keep the screen on, and a forgotten one must
 * not hold it on all night. Once idle, every screen of the app lets go of the display, so Android's own sleep timer runs, and a
 * black cover with the backlight at its lowest goes over whatever is showing until that timer is up (the app may not switch
 * the display off itself). A touch, a key or the pedals bring the screen back as it was.
 */
final class ScreenSleep implements Application.ActivityLifecycleCallbacks {
    private static final String TAG="ScreenSleep";
    private static ScreenSleep installed;
    private static volatile long lastUsed=SystemClock.elapsedRealtime();
    private final Handler main=new Handler(Looper.getMainLooper());
    /** Screens that are showing, also behind a video box. */
    private final Set<Activity> started=Collections.newSetFromMap(new WeakHashMap<>());
    private final Set<Activity> flagged=Collections.newSetFromMap(new WeakHashMap<>());
    private final Set<View> views=Collections.newSetFromMap(new WeakHashMap<>());
    private Dialog cover;
    private boolean asleep;
    private final Runnable tick=new Runnable(){public void run(){
        if(WakeWatcher.front()==null)return; // onActivityResumed starts it again
        if(idle()){if(!asleep)sleep();}else if(asleep)wake();
        main.postDelayed(this,1000);
    }};

    static void install(Application app){
        if(installed!=null)return;
        installed=new ScreenSleep();app.registerActivityLifecycleCallbacks(installed);
    }
    /** Someone is using the bike: a touch, the pedals, a ride starting. Any thread. */
    static void used(){lastUsed=SystemClock.elapsedRealtime();}
    static boolean asleep(){return installed!=null && installed.asleep;}
    /** The bike has been left alone for as long as what's on screen allows. Main thread. */
    static boolean idle(){
        boolean showPlaying=false;
        if(installed!=null)for(Activity a:installed.started){
            if(a instanceof WatchActivity)showPlaying|=((WatchActivity)a).videoPlaying();
            else if(a instanceof ScenicActivity)showPlaying|=((ScenicActivity)a).videoPlaying();
        }
        RideService r=RideService.running;
        boolean riding=r!=null && r.engine.active,readings=r!=null && r.latest!=null && r.latest.fresh();
        long limit=IdleRules.limit(showPlaying,riding,readings);
        return IdleRules.idle(lastUsed,SystemClock.elapsedRealtime(),limit);
    }

    private void sleep(){
        Activity front=WakeWatcher.front();if(front==null)return;
        asleep=true;
        for(Activity a:started)release(a);
        try{
            Dialog d=new Dialog(front,android.R.style.Theme_Black_NoTitleBar_Fullscreen);
            View black=new View(front);black.setBackgroundColor(0xff000000);black.setContentDescription("Screen asleep. Tap to wake.");
            black.setOnTouchListener((v,e)->{int how=e.getActionMasked();if(how==MotionEvent.ACTION_UP || how==MotionEvent.ACTION_CANCEL){used();wake();}return true;});
            d.setContentView(black);d.setOnKeyListener((x,code,e)->{used();wake();return true;});
            Window w=d.getWindow();
            if(w!=null){
                WindowManager.LayoutParams p=w.getAttributes();p.screenBrightness=0f;w.setAttributes(p);
                w.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY|
                    View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
            }
            d.show();cover=d;
        }catch(RuntimeException e){Log.w(TAG,"No cover this time",e);} // Android's own timer still runs
        int timeout=android.provider.Settings.System.getInt(front.getContentResolver(),android.provider.Settings.System.SCREEN_OFF_TIMEOUT,-1);
        Log.i(TAG,"Left alone: screen dark over "+front.getClass().getSimpleName()+", Android's display timeout "+timeout/1000+" s");
        WatchLinkLog.line("Bike left alone: screen dark, Android's display timeout "+timeout/1000+" s");
    }
    private void wake(){
        if(!asleep)return;
        asleep=false;Dialog d=cover;cover=null;
        if(d!=null)try{d.dismiss();}catch(RuntimeException ignored){}
        for(Activity a:flagged)if(!a.isDestroyed())a.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        for(View v:views)v.setKeepScreenOn(true);
        flagged.clear();views.clear();
    }
    /** Lets go of the display, remembering what held it. MainActivity decides for itself every second (keepScreenOn). */
    private void release(Activity a){
        Window w=a.getWindow();
        if(!(a instanceof MainActivity) && (w.getAttributes().flags&WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)!=0){
            flagged.add(a);w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
        release(w.getDecorView()); // a layout may hold it through a view
    }
    private void release(View v){
        if(v.getKeepScreenOn()){views.add(v);v.setKeepScreenOn(false);}
        if(v instanceof ViewGroup){ViewGroup g=(ViewGroup)v;for(int i=0;i<g.getChildCount();i++)release(g.getChildAt(i));}
    }
    /** Hears touches and keys on any screen, and passes every one on untouched. */
    private static void listen(Activity a){
        Window w=a.getWindow();Window.Callback real=w.getCallback();
        if(real==null || Proxy.isProxyClass(real.getClass()))return;
        w.setCallback((Window.Callback)Proxy.newProxyInstance(Window.Callback.class.getClassLoader(),new Class<?>[]{Window.Callback.class},(proxy,method,args)->{
            if(method.getName().startsWith("dispatch") && !method.getName().equals("dispatchPopulateAccessibilityEvent"))used();
            try{return method.invoke(real,args);}catch(InvocationTargetException e){throw e.getCause();}
        }));
    }

    @Override public void onActivityStarted(Activity a){started.add(a);}
    @Override public void onActivityResumed(Activity a){used();wake();listen(a);main.removeCallbacks(tick);main.postDelayed(tick,1000);}
    @Override public void onActivityPaused(Activity a){if(WakeWatcher.front()==null)wake();}
    @Override public void onActivityStopped(Activity a){started.remove(a);}
    @Override public void onActivityDestroyed(Activity a){started.remove(a);flagged.remove(a);}
    @Override public void onActivityCreated(Activity a,Bundle b){}
    @Override public void onActivitySaveInstanceState(Activity a,Bundle b){}
}
