package app.homegym;

import android.annotation.SuppressLint;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothGatt;
import android.bluetooth.BluetoothGattCallback;
import android.bluetooth.BluetoothGattCharacteristic;
import android.bluetooth.BluetoothGattDescriptor;
import android.bluetooth.BluetoothGattService;
import android.bluetooth.BluetoothManager;
import android.bluetooth.BluetoothProfile;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanFilter;
import android.bluetooth.le.ScanRecord;
import android.bluetooth.le.ScanResult;
import android.bluetooth.le.ScanSettings;
import android.content.Context;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.ParcelUuid;
import java.util.Collections;
import java.util.HashSet;
import java.util.UUID;

/**
 * Standard Bluetooth heart-rate straps (Heart Rate service 0x180D), read-only. One remembered strap per person;
 * {@link #find} lists nearby straps so a lifter can pick theirs once.
 */
@SuppressLint("MissingPermission")
final class HeartMonitor {
    interface Listener {
        void heart(int bpm);
        void strapStatus(String text);
    }
    interface Found {
        void found(String address,String name);
        void finished(String problem);
    }
    private static UUID id(String s){return UUID.fromString("0000"+s+"-0000-1000-8000-00805f9b34fb");}
    static final UUID SERVICE=id("180d"),MEASUREMENT=id("2a37"),CONFIG=id("2902");
    static final int MIN_BPM=30,MAX_BPM=240;
    static final String CONNECTED="Strap connected";
    private static final long SCAN_MS=12000;

    private final Context context;
    private final Listener listener;
    private final Handler main=new Handler(Looper.getMainLooper());
    private BluetoothGatt gatt;
    private String address="";

    HeartMonitor(Context c,Listener l) {
        context=c.getApplicationContext();
        listener=l;
    }

    /**
     * Standard Heart Rate Measurement (0x2A37) from a strap. Flags bit 0 selects uint8 or uint16 LE; when the
     * strap reports skin contact (bit 2) but has none (bit 1 clear), there is no reading. Returns 30..240 bpm, or 0.
     */
    static int heartMeasurement(byte[] data) {
        if(data==null || data.length<2)return 0;
        int flags=data[0]&0xff;
        if((flags&0x04)!=0 && (flags&0x02)==0)return 0;
        int bpm;
        if((flags&0x01)!=0) {
            if(data.length<3)return 0;
            bpm=(data[1]&0xff)|((data[2]&0xff)<<8);
        } else {
            bpm=data[1]&0xff;
        }
        return bpm>=MIN_BPM && bpm<=MAX_BPM?bpm:0;
    }

    private static BluetoothAdapter adapter(Context c) {
        BluetoothManager m=(BluetoothManager)c.getSystemService(Context.BLUETOOTH_SERVICE);
        return m==null?null:m.getAdapter();
    }

    String address(){return address;}

    /** Connects to (and keeps reconnecting to) the strap at {@code next}; empty disconnects. */
    void use(String next) {
        if(next==null)next="";
        if(next.equals(address) && (gatt!=null || next.isEmpty()))return;
        stop();
        address=next;
        if(address.isEmpty())return;
        try {
            BluetoothAdapter a=adapter(context);
            if(a==null || !a.isEnabled()){listener.strapStatus("Turn on Bluetooth to use the heart rate strap");return;}
            BluetoothDevice d=a.getRemoteDevice(address);
            if(Build.VERSION.SDK_INT>=Build.VERSION_CODES.M)
                gatt=d.connectGatt(context,true,callback,BluetoothDevice.TRANSPORT_LE); // auto-connect whenever the strap is worn
            else
                gatt=d.connectGatt(context,true,callback);
            listener.strapStatus("Waiting for the strap");
        } catch(SecurityException e) {
            listener.strapStatus("Bluetooth permission is needed");
        } catch(IllegalArgumentException e) {
            listener.strapStatus("Couldn’t open the heart rate strap");
        }
    }

    void stop() {
        BluetoothGatt old=gatt;
        gatt=null;
        address="";
        try{if(old!=null){old.disconnect();old.close();}}catch(RuntimeException ignored){}
    }

    private final BluetoothGattCallback callback=new BluetoothGattCallback() {
        @Override public void onConnectionStateChange(BluetoothGatt g,int status,int state) {
            if(g!=gatt)return;
            try {
                if(state==BluetoothProfile.STATE_CONNECTED) {
                    g.discoverServices();
                    main.post(()->{if(g==gatt)listener.strapStatus(CONNECTED);});
                } else if(state==BluetoothProfile.STATE_DISCONNECTED) {
                    main.post(()->{if(g==gatt)listener.strapStatus("Strap not in range");});
                }
            } catch(SecurityException e) {
                main.post(()->{if(g==gatt)listener.strapStatus("Bluetooth permission is needed");});
            }
        }
        @Override public void onServicesDiscovered(BluetoothGatt g,int status) {
            if(g!=gatt)return;
            BluetoothGattService s=g.getService(SERVICE);
            BluetoothGattCharacteristic c=s==null?null:s.getCharacteristic(MEASUREMENT);
            if(c==null){main.post(()->{if(g==gatt)listener.strapStatus("This device isn’t a heart rate strap");});return;}
            try {
                g.setCharacteristicNotification(c,true);
                BluetoothGattDescriptor d=c.getDescriptor(CONFIG);
                if(d!=null) {
                    d.setValue(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE);
                    g.writeDescriptor(d);
                }
            } catch(SecurityException e) {
                main.post(()->{if(g==gatt)listener.strapStatus("Bluetooth permission is needed");});
            }
        }
        @Override public void onCharacteristicChanged(BluetoothGatt g,BluetoothGattCharacteristic c) {
            if(g!=gatt || !MEASUREMENT.equals(c.getUuid()))return;
            int bpm=heartMeasurement(c.getValue());
            if(bpm>0)main.post(()->{if(g==gatt)listener.heart(bpm);}); // no skin contact or a bad packet: no reading
        }
    };

    /** Lists nearby straps for up to 12 s. Android 6–11 need location permission to scan. */
    static Runnable find(Context c,Found found) {
        Handler main=new Handler(Looper.getMainLooper());
        final BluetoothLeScanner scanner;
        try {
            BluetoothAdapter a=adapter(c);
            if(a==null || !a.isEnabled()){found.finished("Turn on Bluetooth first.");return ()->{};}
            scanner=a.getBluetoothLeScanner();
        } catch(SecurityException e) {
            found.finished("Location or Bluetooth permission is needed to look for straps.");
            return ()->{};
        }
        if(scanner==null){found.finished("Bluetooth scanning isn’t available.");return ()->{};}
        HashSet<String> seen=new HashSet<>();
        ScanCallback cb=new ScanCallback() {
            @Override public void onScanResult(int type,ScanResult r) {
                if(r==null || r.getDevice()==null)return;
                String address=r.getDevice().getAddress();
                if(address==null || !seen.add(address))return;
                ScanRecord rec=r.getScanRecord();
                String name=rec!=null && rec.getDeviceName()!=null?rec.getDeviceName().trim():"";
                if(name.isEmpty()) {
                    try{String dn=r.getDevice().getName();if(dn!=null)name=dn.trim();}
                    catch(SecurityException ignored){}
                }
                if(name.isEmpty())name="Heart rate strap";
                String label=name;
                main.post(()->found.found(address,label));
            }
            @Override public void onScanFailed(int code){main.post(()->found.finished("Scanning failed ("+code+")."));}
        };
        Runnable stop=()->{
            main.removeCallbacksAndMessages(null);
            try{scanner.stopScan(cb);}catch(RuntimeException ignored){}
        };
        try {
            scanner.startScan(
                Collections.singletonList(new ScanFilter.Builder().setServiceUuid(new ParcelUuid(SERVICE)).build()),
                new ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(),
                cb);
        } catch(SecurityException e) {
            found.finished("Location or Bluetooth permission is needed to look for straps.");
            return ()->{};
        }
        main.postDelayed(()->{
            stop.run();
            found.finished(seen.isEmpty()?"No straps found. Wear the strap (wet the pads) and try again.":null);
        },SCAN_MS);
        return stop;
    }
}
