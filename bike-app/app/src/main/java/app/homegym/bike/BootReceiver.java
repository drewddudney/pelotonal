package app.homegym.bike;

import android.content.*;
import android.util.Log;

/**
 * After a reboot or an update, starts this process, so RideApp registers the wake watcher (Android sends screen-on only to
 * registered receivers) and schedules the watchdog, and starts RideService's foreground service (the watch link, and what
 * keeps the process here for the next wake). It opens no screen itself.
 */
public final class BootReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context c,Intent i){
        String why=i==null || i.getAction()==null?"start":i.getAction().substring(i.getAction().lastIndexOf('.')+1);
        Log.i("RideKeeper","Process started by "+why);
        RideService.keep(c.getApplicationContext(),why);
    }
}
