package app.homegym.bike;

import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.ServiceConnection;
import android.os.Handler;
import android.os.IBinder;
import android.os.Parcel;
import android.os.SystemClock;
import android.provider.Settings;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/** Sensor adapter for the TITAN Bike+. Motor commands belong exclusively to RideService. */
final class BikeTelemetry {
    interface Listener { void sample(Sample value); void status(String value); }
    static final class Sample {
        final double watts;
        final long cadence;
        final int resistance,currentResistance;
        final long receivedAt;
        final BikeHardware.Snapshot hardware;
        Sample(BikeHardware.Snapshot value){hardware=value;watts=value.frame.rawPower/100.0;cadence=value.frame.cadence;resistance=value.frame.target;currentResistance=value.frame.current;receivedAt=value.at;}
        boolean fresh() { return hardware.metricsFresh(SystemClock.elapsedRealtime()); }
    }
    static final String ACTION="com.onepeloton.affernetservice.IBikeInterface";
    private final Context context;
    private final Listener listener;
    private final Handler main=new Handler(android.os.Looper.getMainLooper());
    private volatile IBinder remote;
    private volatile boolean active;
    private volatile long generation;
    private ServiceConnection connection;
    private boolean bound;
    private volatile boolean readings;
    private volatile Sample observed;
    private final BikeHardware.Tracker packets=new BikeHardware.Tracker();
    private volatile boolean knownVersion;
    private ScheduledExecutorService poller;
    private int errors,retries;
    private long staleAt=-1;
    private final Runnable retry=this::bind;
    private final Runnable timeout=()->recover("Bike sensors did not answer");
    BikeTelemetry(Context c, Listener l) { context=c; listener=l; }
    /** Refuse a command based on a superseded frame, including a fault/knob event not delivered to the UI thread yet. */
    IBinder motorConnection(Sample sample){
        return active && readings && sample!=null && sample==observed && sample.hardware!=null
            && sample.hardware.epoch==generation && sample.hardware.problem(SystemClock.elapsedRealtime()).isEmpty()?remote:null;
    }
    boolean superseded(Sample sample){return active && sample!=null && sample.hardware!=null && sample.hardware.epoch==generation && observed!=null && observed!=sample;}
    void start() {
        if(active) return;
        active=true;
        if(!"titan".equals(Settings.Global.getString(context.getContentResolver(), "peloton_platform"))) {
            listener.status("This device is not a connected Bike+"); return;
        }
        poller=Executors.newSingleThreadScheduledExecutor();
        poller.scheduleWithFixedDelay(this::read,0,300,TimeUnit.MILLISECONDS);
        bind();
    }
    /** Main-thread connection epochs reject callbacks and samples from an old binding. */
    private void bind(){
        if(!active)return;
        release();final long epoch=generation;readings=false;errors=0;staleAt=-1;
        try{knownVersion=context.getPackageManager().getPackageInfo("com.onepeloton.affernetservice",0).getLongVersionCode()==AutoResistance.CHECKED_VERSION;}
        catch(android.content.pm.PackageManager.NameNotFoundException missing){knownVersion=false;}
        connection=new ServiceConnection(){
            private boolean current(){return active && generation==epoch && connection==this;}
            public void onServiceConnected(ComponentName name,IBinder service){
                if(!current())return;remote=service;errors=0;
                // A binding is not proof of working readings; the first valid sample confirms it.
            }
            public void onServiceDisconnected(ComponentName name){if(current())recover("Bike disconnected");}
            public void onBindingDied(ComponentName name){if(current())recover("Bike connection closed");}
            public void onNullBinding(ComponentName name){if(current())recover("Bike sensor service unavailable");}
        };
        listener.status(retries==0?"Connecting to bike…":"Reconnecting to bike…");
        try{
            bound=context.bindService(new Intent(ACTION).setPackage("com.onepeloton.affernetservice"),connection,Context.BIND_AUTO_CREATE);
            if(!bound){recover("Bike sensor service unavailable");return;}
            main.postDelayed(timeout,10000);
        }catch(Exception e){recover("Unable to open bike sensor connection");}
    }
    private void recover(String reason){
        if(!active)return;
        release();readings=false;errors=0;
        long delay=Math.min(30000L,1000L<<Math.min(retries++,5));
        listener.status(reason+" · retrying in "+(delay/1000)+" s");
        main.removeCallbacks(retry);main.postDelayed(retry,delay);
    }
    private void release(){
        generation++;remote=null;observed=null;main.removeCallbacks(timeout);
        ServiceConnection old=connection;connection=null;
        if(bound && old!=null)try{context.unbindService(old);}catch(IllegalArgumentException ignored){}
        bound=false;
    }
    private void read() {
        long epoch=generation;IBinder service=remote;
        if(service==null || !active) return;
        Parcel request=Parcel.obtain(), result=Parcel.obtain();
        try {
            request.writeInterfaceToken(ACTION);
            // Only transaction 14 is allowed here; RideService alone may send transaction 7.
            if(!service.transact(14,request,result,0)) throw new IllegalStateException("Read rejected");
            BikeHardware.Frame frame=BikePacketReader.read(result,knownVersion);
            if(generation!=epoch || service!=remote || !active)return;
            if(packetEpoch!=epoch){packets.reset();packetEpoch=epoch;}
            Sample sample=new Sample(packets.observe(frame,SystemClock.elapsedRealtime(),epoch));observed=sample;
            main.post(()->{
                if(!active || generation!=epoch || remote!=service || observed!=sample)return;
                errors=0;long now=SystemClock.elapsedRealtime();
                if(sample.hardware.fresh(now)){
                    staleAt=-1;retries=0;
                    if(!readings){readings=true;main.removeCallbacks(timeout);}
                }else if(readings){
                    if(staleAt<0)staleAt=now;
                    if(now-staleAt>=1500){listener.sample(sample);recover("Bike packets stopped");return;}
                }
                listener.sample(sample);
            });
        } catch(Exception e) {
            observed=null; // no motor writes while a malformed or failed response waits for recovery
            main.post(()->{if(active && generation==epoch && remote==service){if(++errors==1)listener.status("Bike data unavailable");if(errors>=5)recover("Bike readings unavailable");}});
        } finally { request.recycle(); result.recycle(); }
    }
    private long packetEpoch=-1; // touched only by the serial polling worker
    void stop() {
        active=false;release();
        if(poller!=null) { poller.shutdownNow(); poller=null; }
        main.removeCallbacksAndMessages(null);
    }
}
