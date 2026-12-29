package app.homegym.bike;

import android.content.*;
import android.util.Log;

/**
 * After a reboot or an update (MY_PACKAGE_REPLACED), starts this process, so RideApp registers the wake watcher (Android 8+
 * sends screen-on only to registered receivers) and schedules the watchdog, and starts RideService's always-on foreground
 * service (the watch link, and what keeps the process here for the next wake). It opens nothing itself; as the home app,
 * Ride Together is what Android shows at boot anyway. Before 0.14 this receiver did nothing but start the process, and the
 * service didn't come back after a process death, so one crash left the bike with no wake return until someone pressed Home.
 */
public final class BootReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context c,Intent i){
        String why=i==null || i.getAction()==null?"start":i.getAction().substring(i.getAction().lastIndexOf('.')+1);
        Log.i("RideKeeper","Process started by "+why);
        RideService.keep(c.getApplicationContext(),why);
    }
}
