package app.homegym.bike;

import android.app.Application;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.content.*;
import android.util.Log;

/**
 * Keeps the Apple Watch link up without anyone opening the Control Center. RideApp installs this at every process start (the
 * home screen, the boot receiver, the watchdog), and it starts RideService's broadcast straight away; it starts it again
 * when the tablet's Bluetooth comes on, and tells RideService when Bluetooth goes off. The link used to need "Connect watch"
 * each time Ride Together's process started, so a restart mid-ride (Android ending the process under memory pressure) left the watch with nothing to connect to.
 */
final class WatchLink extends BroadcastReceiver {
    private static final String TAG="WatchLink";
    private static WatchLink installed;
    private WatchLink(){}

    static void install(Application app){
        if(installed!=null)return;
        installed=new WatchLink();
        app.registerReceiver(installed,new IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED));
        start(app);
    }
    static boolean bluetoothOn(Context c){
        try{BluetoothManager m=(BluetoothManager)c.getSystemService(Context.BLUETOOTH_SERVICE);BluetoothAdapter a=m==null?null:m.getAdapter();return a!=null && a.isEnabled();}
        catch(SecurityException e){return false;}
    }
    /** Starts the link if it's on and can run; otherwise RideService says why (Bluetooth) when it next runs. */
    static void start(Context c){
        Household house=new Household(c.getSharedPreferences("household",Context.MODE_PRIVATE));
        if(!house.watchLink() || !bluetoothOn(c))return;
        try{c.startForegroundService(new Intent(c,RideService.class).setAction(RideService.ACTION_WATCH));}
        catch(RuntimeException e){Log.w(TAG,"Couldn't start the watch link",e);}
    }
    @Override public void onReceive(Context c,Intent i){
        int state=i.getIntExtra(BluetoothAdapter.EXTRA_STATE,BluetoothAdapter.ERROR);
        if(state==BluetoothAdapter.STATE_ON)start(c.getApplicationContext());
        else if(state==BluetoothAdapter.STATE_TURNING_OFF || state==BluetoothAdapter.STATE_OFF){RideService r=RideService.running;if(r!=null)r.bluetoothOff();}
    }
}
