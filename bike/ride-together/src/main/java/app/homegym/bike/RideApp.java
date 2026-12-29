package app.homegym.bike;

import android.app.Application;

/**
 * The process, however it starts (the home screen, BootReceiver, the watchdog, RideService's sticky restart): it has the wake
 * watcher listening, the watch link up and the watchdog scheduled, an update from the Mac that has just replaced this
 * version is recorded as installed, and web engines no version needs any more are removed (GeckoEngine).
 */
public class RideApp extends Application {
    @Override public void onCreate(){
        super.onCreate();
        initialize(this);
    }
    public static void initialize(Application app){
        Household.initialize(app);
        UpdateLink.reconcile(app);GeckoEngine.prune(app);WakeWatcher.install(app);
        ScreenSleep.install(app);WatchLink.install(app);Watchdog.schedule(app);BuildFlags.EXTRAS.started(app);
    }
}
