package app.homegym.bike;

import android.bluetooth.*;
import android.bluetooth.le.*;
import android.content.Context;
import android.os.*;
import java.util.*;

/**
 * Standard Bluetooth heart-rate straps (Heart Rate service 0x180D), read-only. One remembered strap per rider;
 * {@link #find} lists nearby straps so a rider can pick theirs once.
 */
final class HeartMonitor {
    interface Listener {void heart(double bpm);void strapStatus(String text);}
    interface Found {void found(String address,String name);void finished(String problem);}
    private static UUID id(String s){return UUID.fromString("0000"+s+"-0000-1000-8000-00805f9b34fb");}
    static final UUID SERVICE=id("180d"),MEASUREMENT=id("2a37"),CONFIG=id("2902");
    private final Context context;private final Listener listener;private final Handler main=new Handler(Looper.getMainLooper());
    private BluetoothGatt gatt;private String address="";
    HeartMonitor(Context c,Listener l){context=c.getApplicationContext();listener=l;}

    private static BluetoothAdapter adapter(Context c){BluetoothManager m=(BluetoothManager)c.getSystemService(Context.BLUETOOTH_SERVICE);return m==null?null:m.getAdapter();}
    /** Connects to (and keeps reconnecting to) the strap at {@code next}; empty disconnects. */
    void use(String next){
        if(next==null)next="";
        if(next.equals(address) && (gatt!=null || next.isEmpty()))return;
        stop();address=next;if(address.isEmpty())return;
        BluetoothAdapter a=adapter(context);
        if(a==null || !a.isEnabled()){listener.strapStatus("Turn on Bluetooth to use the heart rate strap");return;}
        try{
            BluetoothDevice d=a.getRemoteDevice(address);
            gatt=d.connectGatt(context,true,callback,BluetoothDevice.TRANSPORT_LE); // auto-connect whenever the strap is worn
            listener.strapStatus("Waiting for the strap");
        }catch(IllegalArgumentException|SecurityException e){listener.strapStatus("Couldn’t open the heart rate strap");}
    }
    void stop(){
        try{if(gatt!=null){gatt.disconnect();gatt.close();}}catch(SecurityException ignored){}
        gatt=null;address="";
    }
    private final BluetoothGattCallback callback=new BluetoothGattCallback(){
        @Override public void onConnectionStateChange(BluetoothGatt g,int status,int state){
            try{
                if(state==BluetoothProfile.STATE_CONNECTED){g.discoverServices();main.post(()->listener.strapStatus("Strap connected"));}
                else if(state==BluetoothProfile.STATE_DISCONNECTED)main.post(()->listener.strapStatus("Strap not in range"));
            }catch(SecurityException e){main.post(()->listener.strapStatus("Bluetooth permission is needed"));}
        }
        @Override public void onServicesDiscovered(BluetoothGatt g,int status){
            BluetoothGattService s=g.getService(SERVICE);BluetoothGattCharacteristic c=s==null?null:s.getCharacteristic(MEASUREMENT);
            if(c==null){main.post(()->listener.strapStatus("This device isn’t a heart rate strap"));return;}
            try{
                g.setCharacteristicNotification(c,true);
                BluetoothGattDescriptor d=c.getDescriptor(CONFIG);
                if(d!=null){d.setValue(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE);g.writeDescriptor(d);}
            }catch(SecurityException e){main.post(()->listener.strapStatus("Bluetooth permission is needed"));}
        }
        @Override public void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c){
            if(!MEASUREMENT.equals(c.getUuid()))return;
            int bpm=BlePackets.heartMeasurement(c.getValue());
            if(bpm>0)main.post(()->listener.heart(bpm)); // no skin contact or a bad packet: no reading
        }
    };

    static String scanPermission(){
        return Build.VERSION.SDK_INT>=31?"Allow nearby devices to find heart rate straps":"Location permission is needed to find heart rate straps";
    }
    /** Lists nearby straps for up to 12 s. Android 10 and 11 also need Location on. */
    static Runnable find(Context c,Found found){
        Handler main=new Handler(Looper.getMainLooper());BluetoothAdapter a=adapter(c);
        if(a==null || !a.isEnabled()){found.finished("Turn on Bluetooth first.");return ()->{};}
        BluetoothLeScanner scanner=a.getBluetoothLeScanner();
        if(scanner==null){found.finished("Bluetooth scanning isn’t available.");return ()->{};}
        HashSet<String> seen=new HashSet<>();
        ScanCallback cb=new ScanCallback(){
            @Override public void onScanResult(int type,ScanResult r){
                String address=r.getDevice().getAddress();if(!seen.add(address))return;
                String name=r.getScanRecord()!=null && r.getScanRecord().getDeviceName()!=null?r.getScanRecord().getDeviceName():"Heart rate strap";
                main.post(()->found.found(address,name));
            }
            @Override public void onScanFailed(int code){main.post(()->found.finished("Scanning failed ("+code+")."));}
        };
        Runnable stop=()->{
            main.removeCallbacksAndMessages(null);
            try{scanner.stopScan(cb);}
            catch(SecurityException denied){/* access ended during the scan */}
            catch(RuntimeException gone){/* the platform scanner is no longer available */}
        };
        try{
            scanner.startScan(Collections.singletonList(new ScanFilter.Builder().setServiceUuid(new ParcelUuid(SERVICE)).build()),
                new ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),cb);
        }catch(SecurityException e){found.finished(scanPermission());return ()->{};}
        catch(IllegalStateException off){found.finished("Turn on Bluetooth first.");return ()->{};}
        main.postDelayed(()->{stop.run();found.finished(seen.isEmpty()?"No straps found. Wear the strap (wet the pads) and try again.":null);},12000);
        return stop;
    }
}
