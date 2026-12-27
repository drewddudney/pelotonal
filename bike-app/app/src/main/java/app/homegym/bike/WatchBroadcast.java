package app.homegym.bike;
import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.Context;
import android.os.*;
import android.util.Log;
import java.util.*;
import java.util.concurrent.ConcurrentHashMap;

/**
 * The Bluetooth side of the bike that watches and phones connect to; the README describes it. The standard cycling services
 * are readings only. The app's own service adds a watch's heart rate in, the ride state and now playing out, and ride and
 * music commands in, which RideService applies exactly as its own buttons would. There is no resistance control here, ever.
 */
final class WatchBroadcast {
    interface Status {void update(String text);void failed(String text);default void interrupted(String text){failed(text);}void heart(String device,int riderByte,int bpm);void command(int cmd,int wearer,String device);default void profile(String device,int wearer,int maxHeart){}}
    private static final String TAG="WatchLink";
    /** The app's own service and its characteristics. */
    static final UUID HEART_SERVICE=UUID.fromString("c0de0001-686f-6d65-6779-6d2d62696b65"),HEART_IN=UUID.fromString("c0de0002-686f-6d65-6779-6d2d62696b65"),
        RIDE_STATE=UUID.fromString("c0de0003-686f-6d65-6779-6d2d62696b65"),NOW_PLAYING=UUID.fromString("c0de0004-686f-6d65-6779-6d2d62696b65"),
        COMMAND=UUID.fromString("c0de0005-686f-6d65-6779-6d2d62696b65"),PROFILE=UUID.fromString("c0de0006-686f-6d65-6779-6d2d62696b65");
    private static UUID id(String s){return UUID.fromString("0000"+s+"-0000-1000-8000-00805f9b34fb");}
    private final Context context;private final Status status;private final Handler main=new Handler(Looper.getMainLooper());
    private BluetoothAdapter adapter;private BluetoothGattServer server;private BluetoothLeAdvertiser advertiser;
    private String priorName;private final String name;private volatile boolean running;
    private volatile BikeTelemetry.Sample reading;
    private final Map<BluetoothDevice,Set<UUID>> subscriptions=new ConcurrentHashMap<>();
    private final ArrayDeque<Delivery> queue=new ArrayDeque<>();private boolean busy;
    private BluetoothDevice pending;
    private final BluetoothGattCharacteristic power=measurement("2a63"),indoor=measurement("2ad2"),rideState=notifying(RIDE_STATE),nowPlaying=notifying(NOW_PLAYING);
    /** What the watch reads and is notified of (main thread sets; binder threads read). */
    private volatile byte[] rideStateValue=new byte[0],nowPlayingValue=new byte[0];
    /** Each connected watch's ATT MTU (23 until it negotiates more), and whether its first heart reading has been logged. */
    private final Map<BluetoothDevice,Integer> mtu=new ConcurrentHashMap<>();
    private final Set<BluetoothDevice> heardFrom=ConcurrentHashMap.newKeySet();
    private static BluetoothGattCharacteristic measurement(String uuid){
        BluetoothGattCharacteristic c=new BluetoothGattCharacteristic(id(uuid),BluetoothGattCharacteristic.PROPERTY_READ|BluetoothGattCharacteristic.PROPERTY_NOTIFY,BluetoothGattCharacteristic.PERMISSION_READ);
        c.addDescriptor(new BluetoothGattDescriptor(id("2902"),BluetoothGattDescriptor.PERMISSION_READ|BluetoothGattDescriptor.PERMISSION_WRITE));return c;
    }
    private static BluetoothGattCharacteristic notifying(UUID uuid){
        BluetoothGattCharacteristic c=new BluetoothGattCharacteristic(uuid,BluetoothGattCharacteristic.PROPERTY_READ|BluetoothGattCharacteristic.PROPERTY_NOTIFY,BluetoothGattCharacteristic.PERMISSION_READ);
        c.addDescriptor(new BluetoothGattDescriptor(id("2902"),BluetoothGattDescriptor.PERMISSION_READ|BluetoothGattDescriptor.PERMISSION_WRITE));return c;
    }
    /** "…:5A:22": enough to tell two watches apart in the log. */
    static String shortName(BluetoothDevice d){String a=d==null?"":d.getAddress();return a==null || a.length()<5?"watch":"…"+a.substring(a.length()-5);}
    WatchBroadcast(Context c,Status s){context=c;status=s;name=c.getString(R.string.app_name)+" Bike";WatchLinkLog.init(c);}
    /** Only a watch app asks for the ride state; any cycling app may read the sensors. */
    boolean rideConnected(){for(Set<UUID> s:subscriptions.values())if(s.contains(RIDE_STATE))return running;return false;}
    /** "C0DE0002" or "2A63": a characteristic's name in watch-link.log. */
    static String shortUuid(UUID u){String s=u==null?"?":u.toString().toUpperCase(Locale.US);return s.startsWith("0000") && s.endsWith("-0000-1000-8000-00805F9B34FB")?s.substring(4,8):s.length()>=8?s.substring(0,8):s;}
    private static String address(BluetoothDevice d){String a=d==null?null:d.getAddress();return a==null?"?":a;}
    private final AdvertiseCallback advertising=new AdvertiseCallback(){
        @Override public void onStartSuccess(AdvertiseSettings s){WatchLinkLog.line("advertising as "+name);main.post(()->{if(running)status.update("Ready for a watch");});}
        @Override public void onStartFailure(int code){WatchLinkLog.line("advertising failed ("+code+")");main.post(()->{if(running)status.failed("Watch broadcast could not start ("+code+")");});}
    };
    void start(){
        try{
            BluetoothManager manager=(BluetoothManager)context.getSystemService(Context.BLUETOOTH_SERVICE);adapter=manager==null?null:manager.getAdapter();
            if(adapter==null || !adapter.isEnabled()){status.failed("Turn on the tablet’s Bluetooth");return;}
            advertiser=adapter.getBluetoothLeAdvertiser();
            if(advertiser==null){status.failed("Watch broadcasting is unavailable on this device");return;}
            running=true;server=manager.openGattServer(context,callback);
            WatchLinkLog.line(server==null?"GATT server could not open":"GATT server open; adding 1818, 1826 and C0DE0001");
            if(server==null){running=false;status.failed("Unable to open watch broadcast");return;}
            BluetoothGattService s=new BluetoothGattService(id("1818"),BluetoothGattService.SERVICE_TYPE_PRIMARY);s.addCharacteristic(power);
            s.addCharacteristic(readonly("2a65",new byte[4]));s.addCharacteristic(readonly("2a5d",new byte[]{0}));server.addService(s);
        }catch(SecurityException e){status.failed("Allow Bluetooth permission to connect watches");}
        catch(RuntimeException e){transportFailed(e);}
    }
    private BluetoothGattCharacteristic readonly(String uuid,byte[] bytes){BluetoothGattCharacteristic c=new BluetoothGattCharacteristic(id(uuid),BluetoothGattCharacteristic.PROPERTY_READ,BluetoothGattCharacteristic.PERMISSION_READ);c.setValue(bytes);return c;}
    private final BluetoothGattServerCallback callback=new BluetoothGattServerCallback(){
        @Override public void onServiceAdded(int code,BluetoothGattService s){WatchLinkLog.line("service "+shortUuid(s==null?null:s.getUuid())+(code==BluetoothGatt.GATT_SUCCESS?" added":" failed ("+code+")"));main.post(()->{
            if(!running)return;
            try{
            // Service-added callbacks can outlive a radio restart. Checking start() alone is not sufficient.
            if(adapter==null || !adapter.isEnabled() || server==null || advertiser==null){status.interrupted("Bluetooth is restarting · watch link will reconnect");return;}
            if(code!=BluetoothGatt.GATT_SUCCESS){status.failed("Watch service could not start");return;}
            if(s==null){status.failed("Watch service was interrupted");return;}
            if(s.getUuid().equals(id("1818"))){
                BluetoothGattService f=new BluetoothGattService(id("1826"),BluetoothGattService.SERVICE_TYPE_PRIMARY);f.addCharacteristic(indoor);
                f.addCharacteristic(readonly("2acc",new byte[]{(byte)0x82,0x40,0,0,0,0,0,0}));server.addService(f);
            }else if(s.getUuid().equals(id("1826"))){
                BluetoothGattService h=new BluetoothGattService(HEART_SERVICE,BluetoothGattService.SERVICE_TYPE_PRIMARY);
                h.addCharacteristic(new BluetoothGattCharacteristic(HEART_IN,BluetoothGattCharacteristic.PROPERTY_WRITE|BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE,BluetoothGattCharacteristic.PERMISSION_WRITE));
                h.addCharacteristic(rideState);h.addCharacteristic(nowPlaying);
                h.addCharacteristic(new BluetoothGattCharacteristic(COMMAND,BluetoothGattCharacteristic.PROPERTY_WRITE|BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE,BluetoothGattCharacteristic.PERMISSION_WRITE));
                // The wearer's max heart rate, for riders who haven't set their own on the bike.
                h.addCharacteristic(new BluetoothGattCharacteristic(PROFILE,BluetoothGattCharacteristic.PROPERTY_WRITE|BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE,BluetoothGattCharacteristic.PERMISSION_WRITE));
                server.addService(h);
            }else{
                try{
                    priorName=adapter.getName();adapter.setName(name);
                    // The app's own service identifies this bike even to a phone that remembers another name for it.
                    AdvertiseData data=new AdvertiseData.Builder().addServiceUuid(new ParcelUuid(id("1818"))).addServiceUuid(new ParcelUuid(id("1826"))).addServiceUuid(new ParcelUuid(HEART_SERVICE)).build();
                    AdvertiseData scan=new AdvertiseData.Builder().setIncludeDeviceName(true).build();
                    advertiser.startAdvertising(new AdvertiseSettings.Builder().setConnectable(true).setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED).build(),data,scan,advertising);
                }catch(SecurityException e){status.failed("Bluetooth permission is needed");}
            }
            }catch(SecurityException e){status.failed("Bluetooth permission is needed");}
            catch(RuntimeException e){transportFailed(e);}
        });}
        @Override public void onConnectionStateChange(BluetoothDevice d,int code,int state){main.post(()->{
            if(!running)return;
            if(state==BluetoothProfile.STATE_CONNECTED){mtu.put(d,23);heardFrom.remove(d);Log.i(TAG,"Watch connected ("+shortName(d)+")");WatchLinkLog.line("connected "+address(d)+" status "+code);}
            if(state==BluetoothProfile.STATE_DISCONNECTED){
                WatchLinkLog.disconnected(address(d),code);
                subscriptions.remove(d);mtu.remove(d);heardFrom.remove(d);Log.i(TAG,"Watch disconnected ("+shortName(d)+", status "+code+")");
                if(d.equals(pending)){busy=false;pending=null;pump();}
            }
            status.update(subscriptions.isEmpty()?"Ready for a watch":"Watch connected");
        });}
        @Override public void onCharacteristicReadRequest(BluetoothDevice d,int request,int offset,BluetoothGattCharacteristic c){
            byte[] value=c.getValue();BikeTelemetry.Sample s=reading;
            if(c.getUuid().equals(power.getUuid()) || c.getUuid().equals(indoor.getUuid())){value=s!=null && s.fresh()?(c.getUuid().equals(power.getUuid())?BlePackets.power(s.watts):BlePackets.indoor(s.watts,s.cadence,s.resistance)):null;}
            else if(c.getUuid().equals(RIDE_STATE))value=rideStateValue;
            else if(c.getUuid().equals(NOW_PLAYING))value=nowPlayingValue;
            if(server==null)return;
            if(value==null){server.sendResponse(d,request,BluetoothGatt.GATT_FAILURE,offset,null);return;}
            if(offset>value.length){server.sendResponse(d,request,BluetoothGatt.GATT_INVALID_OFFSET,offset,null);return;}
            server.sendResponse(d,request,BluetoothGatt.GATT_SUCCESS,offset,Arrays.copyOfRange(value,offset,value.length));
        }
        @Override public void onDescriptorReadRequest(BluetoothDevice d,int request,int offset,BluetoothGattDescriptor descriptor){
            if(server==null)return;Set<UUID> set=subscriptions.get(d);boolean enabled=set!=null && set.contains(descriptor.getCharacteristic().getUuid());
            server.sendResponse(d,request,offset==0?BluetoothGatt.GATT_SUCCESS:BluetoothGatt.GATT_INVALID_OFFSET,offset,offset==0?(enabled?BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE:BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE):null);
        }
        @Override public void onDescriptorWriteRequest(BluetoothDevice d,int request,BluetoothGattDescriptor descriptor,boolean prepared,boolean respond,int offset,byte[] value){main.post(()->{
            if(server==null)return;boolean ok=!prepared && offset==0 && (Arrays.equals(value,BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE)||Arrays.equals(value,BluetoothGattDescriptor.DISABLE_NOTIFICATION_VALUE));
            UUID which=descriptor.getCharacteristic().getUuid();boolean on=Arrays.equals(value,BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE);
            WatchLinkLog.line((ok?(on?"subscribed ":"unsubscribed "):"refused a descriptor write on ")+shortUuid(which)+" by "+address(d)+(ok?"":" ("+WatchLinkLog.hex(value)+")"));
            if(ok){Set<UUID> set=subscriptions.computeIfAbsent(d,k->ConcurrentHashMap.newKeySet());if(on)set.add(which);else set.remove(which);status.update("Watch connected");}
            if(respond)server.sendResponse(d,request,ok?BluetoothGatt.GATT_SUCCESS:BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED,offset,null);
            // A watch that just subscribed gets the current ride state and now playing straight away.
            if(ok && on && (RIDE_STATE.equals(which) || NOW_PLAYING.equals(which))){
                byte[] now=RIDE_STATE.equals(which)?rideStateValue:nowPlayingValue;Integer m=mtu.get(d);
                if(now.length>0 && now.length<=(m==null?23:m)-3){queue.addFirst(new Delivery(d,RIDE_STATE.equals(which)?rideState:nowPlaying,now,SystemClock.elapsedRealtime()));pump();}
            }
        });}
        @Override public void onMtuChanged(BluetoothDevice d,int value){mtu.put(d,value);WatchLinkLog.line("mtu "+value+" for "+address(d));}
        @Override public void onCharacteristicWriteRequest(BluetoothDevice d,int request,BluetoothGattCharacteristic c,boolean prepared,boolean respond,int offset,byte[] value){
            boolean whole=!prepared && offset==0;
            WatchLinkLog.write(address(d),shortUuid(c==null?null:c.getUuid()),respond,prepared,offset,value);
            if(HEART_IN.equals(c.getUuid())){
                int[] heart=whole?BlePackets.watchHeart(value):null;
                if(respond && server!=null)server.sendResponse(d,request,heart!=null?BluetoothGatt.GATT_SUCCESS:BluetoothGatt.GATT_WRITE_NOT_PERMITTED,offset,null);
                if(heart==null){Log.w(TAG,"Ignored a heart packet from "+shortName(d)+" the bike doesn't understand: "+hex(value));WatchLinkLog.dropped("a packet the bike doesn't understand from "+address(d)+": "+WatchLinkLog.hex(value)+(whole?"":" (prepared/offset write)"));return;}
                if(heardFrom.add(d))Log.i(TAG,"First heart reading from "+shortName(d)+" since it connected: "+heart[1]+" bpm, labelled "+Ui.riderName(Household.profiles().wearer(heart[0])));
                String who=shortName(d)+"@"+(d==null?"":d.getAddress());
                main.post(()->{if(running)status.heart(who,heart[0],heart[1]);else WatchLinkLog.dropped("the watch link was stopping");});
                return;
            }
            if(PROFILE.equals(c.getUuid())){
                int[] profile=whole?BlePackets.watchProfile(value):null;
                if(respond && server!=null)server.sendResponse(d,request,profile!=null?BluetoothGatt.GATT_SUCCESS:BluetoothGatt.GATT_WRITE_NOT_PERMITTED,offset,null);
                if(profile==null){Log.w(TAG,"Ignored a profile packet from "+shortName(d)+": "+hex(value));return;}
                String who=shortName(d)+"@"+(d==null?"":d.getAddress());
                main.post(()->{if(running)status.profile(who,profile[0],profile[1]);});
                return;
            }
            if(COMMAND.equals(c.getUuid())){
                int[] cmd=whole?BlePackets.watchCommand(value):null;
                if(respond && server!=null)server.sendResponse(d,request,cmd!=null?BluetoothGatt.GATT_SUCCESS:BluetoothGatt.GATT_WRITE_NOT_PERMITTED,offset,null);
                if(cmd==null){Log.w(TAG,"Ignored a command packet from "+shortName(d)+": "+hex(value));return;}
                String who=shortName(d)+"@"+(d==null?"":d.getAddress());
                // Another rider's watch, and unknown numbers, are ignored there, and logged.
                main.post(()->{if(running)status.command(cmd[0],cmd[1],who);});
                return;
            }
            if(respond && server!=null)server.sendResponse(d,request,BluetoothGatt.GATT_WRITE_NOT_PERMITTED,offset,null);
        }
        @Override public void onNotificationSent(BluetoothDevice d,int code){main.post(()->{busy=false;pending=null;pump();});}
    };
    private static String hex(byte[] v){if(v==null)return "null";StringBuilder b=new StringBuilder();for(byte x:v)b.append(String.format(Locale.US,"%02x ",x&0xff));return b.toString().trim();}
    /** The ride state (C0DE0003) the watch reads; `notify` sends it to subscribed watches now (main thread). */
    void publishRideState(byte[] value,boolean notify){rideStateValue=value;if(notify)notifyAll(rideState,value);}
    /** Now playing (C0DE0004); notified when it changes (main thread). */
    void publishNowPlaying(byte[] value){nowPlayingValue=value;notifyAll(nowPlaying,value);}
    /** State and now-playing notifications go ahead of telemetry; a watch whose MTU can't take the whole value reads it instead. */
    private void notifyAll(BluetoothGattCharacteristic c,byte[] value){
        if(!running)return;
        for(Map.Entry<BluetoothDevice,Set<UUID>> e:subscriptions.entrySet()){
            if(!e.getValue().contains(c.getUuid()))continue;
            Integer m=mtu.get(e.getKey());if(value.length>(m==null?23:m)-3)continue;
            queue.addFirst(new Delivery(e.getKey(),c,value,SystemClock.elapsedRealtime()));
        }
        while(queue.size()>32)queue.removeLast();
        pump();
    }
    void publish(BikeTelemetry.Sample sample){
        reading=sample;if(!running || sample==null || !sample.fresh()){queue.removeIf(Delivery::telemetry);return;}
        for(Map.Entry<BluetoothDevice,Set<UUID>> entry:subscriptions.entrySet())for(BluetoothGattCharacteristic c:new BluetoothGattCharacteristic[]{power,indoor})
            if(entry.getValue().contains(c.getUuid())){
                if(queue.size()>=32){Iterator<Delivery> it=queue.iterator();while(it.hasNext())if(it.next().telemetry()){it.remove();break;}} // the oldest reading goes, never a state
                queue.addLast(new Delivery(entry.getKey(),c,c==power?BlePackets.power(sample.watts):BlePackets.indoor(sample.watts,sample.cadence,sample.resistance),sample.receivedAt));
            }
        pump();
    }
    private void pump(){
        if(!running || busy || server==null)return;
        while(!queue.isEmpty()){
            Delivery d=queue.removeFirst();if(d.telemetry() && SystemClock.elapsedRealtime()-d.at>RideEngine.FRESH_MS)continue; // stale readings aren't sent
            try{boolean sent;if(Build.VERSION.SDK_INT>=33)sent=server.notifyCharacteristicChanged(d.device,d.characteristic,false,d.value)==0;else{d.characteristic.setValue(d.value);sent=server.notifyCharacteristicChanged(d.device,d.characteristic,false);}
                if(sent){busy=true;pending=d.device;return;}
            }catch(SecurityException e){status.update("Bluetooth permission is needed");return;}
            catch(RuntimeException e){transportFailed(e);return;}
        }
    }
    void stop(){
        if(running)WatchLinkLog.line("GATT server and advertising stopped");
        running=false;queue.clear();subscriptions.clear();main.removeCallbacksAndMessages(null);
        try{if(advertiser!=null)advertiser.stopAdvertising(advertising);}catch(RuntimeException ignored){}
        try{if(server!=null)server.close();}catch(RuntimeException ignored){}
        try{if(adapter!=null && adapter.isEnabled() && priorName!=null && name.equals(adapter.getName()))adapter.setName(priorName);}catch(RuntimeException ignored){}
        server=null;advertiser=null;
    }
    private void transportFailed(RuntimeException failure){
        Log.w(TAG,"Bluetooth changed during a watch-link operation",failure);
        status.interrupted("Bluetooth is restarting · watch link will reconnect");
    }
    private final class Delivery{final BluetoothDevice device;final BluetoothGattCharacteristic characteristic;final byte[] value;final long at;
        Delivery(BluetoothDevice d,BluetoothGattCharacteristic c,byte[] v,long a){device=d;characteristic=c;value=v;at=a;}
        boolean telemetry(){return characteristic==power || characteristic==indoor;}}
}
