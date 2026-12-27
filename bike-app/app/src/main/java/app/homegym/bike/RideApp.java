package app.homegym.bike;

import android.app.Application;

/**
 * The process, however it starts (the home screen, BootReceiver, the watchdog, RideService's sticky restart): it has the wake
 * watcher listening, the watch link up and the watchdog scheduled.
 */
public final class RideApp extends Application {
    @Override public void onCreate(){
        super.onCreate();
        // GeckoView runs web pages in processes of their own; none of this belongs there.
        if(!getPackageName().equals(Application.getProcessName()))return;
        Household.initialize(this);
        GymSync.get(this).request();
        WakeWatcher.install(this);ScreenSleep.install(this);WatchLink.install(this);Watchdog.schedule(this);
    }
}
