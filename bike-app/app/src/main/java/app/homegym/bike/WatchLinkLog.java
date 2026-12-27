package app.homegym.bike;
import android.content.Context;
import android.os.SystemClock;
import android.util.Log;
import java.io.*;
import java.text.SimpleDateFormat;
import java.util.*;
import java.util.concurrent.*;

/**
 * The watch link's own diary, kept where adb can read it without root, and longer than Android's own log keeps anything:
 * getExternalFilesDir(null)/watch-link.log, rotated to watch-link.1.log at about 1 MB.
 * <pre>adb shell cat /sdcard/Android/data/app.homegym.bike/files/watch-link.log</pre>
 * It records the GATT server starting and stopping, every watch connecting and disconnecting (with its address), what each
 * watch writes (one line per watch and characteristic every 10 s, with a count), every heart reading dropped and why, and the
 * heart source the ride uses. Writing happens on its own thread, so Bluetooth callbacks never wait on the disk.
 */
final class WatchLinkLog {
    static final String NAME="watch-link.log",OLD="watch-link.1.log";
    static final long MAX_BYTES=1_000_000L,EVERY_MS=10000L;
    private static volatile File dir;
    private static final ExecutorService disk=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"watch-link-log");t.setDaemon(true);return t;});
    private static final LinkTally tally=new LinkTally(EVERY_MS);
    private static volatile String lastSource="";

    private WatchLinkLog(){}
    /** Where the log goes; the first context to ask sets it. */
    static void init(Context c){
        if(dir!=null || c==null)return;
        try{File d=c.getApplicationContext().getExternalFilesDir(null);if(d!=null)dir=d;}catch(RuntimeException ignored){}
    }
    /** One line, now. */
    static void line(String text){
        final String stamped=new SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS",Locale.US).format(new Date())+"  "+text;
        final File d=dir;if(d==null)return;
        try{disk.execute(()->append(d,stamped));}catch(RejectedExecutionException ignored){}
    }
    private static void append(File d,String text){
        File f=new File(d,NAME);
        try{
            if(f.length()>MAX_BYTES){File old=new File(d,OLD);if(old.exists() && !old.delete())Log.w("WatchLink","Couldn't drop the old watch-link log");if(!f.renameTo(old))Log.w("WatchLink","Couldn't rotate the watch-link log");}
            try(Writer w=new OutputStreamWriter(new FileOutputStream(f,true),"UTF-8")){w.write(text);w.write('\n');}
        }catch(IOException|RuntimeException e){Log.w("WatchLink","watch-link.log: "+e);}
    }
    /** A watch wrote to a characteristic: the first write logs, then one line per 10 s per watch and characteristic, with the count. */
    static void write(String address,String characteristic,boolean response,boolean prepared,int offset,byte[] value){
        int n=tally.count("w|"+address+"|"+characteristic,SystemClock.elapsedRealtime());if(n==0)return;
        StringBuilder b=new StringBuilder("write ").append(characteristic).append(" from ").append(address)
            .append(response?" (with response)":" (without response)").append(" len ").append(value==null?0:value.length);
        if(prepared || offset!=0)b.append(" prepared/offset ").append(offset);
        if("C0DE0002".equals(characteristic) && value!=null && value.length==3)b.append(" rider ").append(value[1]).append(" bpm ").append(value[2]&0xff);
        else b.append(" value ").append(hex(value));
        if(n>1)b.append("  ×").append(n).append(" since the last line");
        line(b.toString());
    }
    /** A heart reading that didn't reach the ride, and why. One line per reason (numbers aside) every 10 s, with the count. */
    static void dropped(String why){
        int n=tally.count("d|"+why.replaceAll("\\d+","#"),SystemClock.elapsedRealtime());if(n==0)return; // the same reason with other numbers is the same line
        line("heart dropped: "+why+(n>1?"  ×"+n+" since the last line":""));
    }
    /** The ride's heart rate came from somewhere new (the watch or a strap): logged when it changes. */
    static void source(String source){
        if(source==null || source.equals(lastSource))return;
        line("heart source: "+source+(lastSource.isEmpty()?"":" (was "+lastSource+")"));lastSource=source;
    }
    /** A watch disconnected: its counters start over, and the line says how many writes it made. */
    static void disconnected(String address,int status){
        long writes=tally.forget("w|"+address+"|");
        line("disconnected "+address+" status "+status+", "+writes+" write"+(writes==1?"":"s")+" this connection");
        lastSource="";
    }
    static String hex(byte[] v){if(v==null)return "null";StringBuilder b=new StringBuilder();for(byte x:v)b.append(String.format(Locale.US,"%02x",x&0xff));return b.length()==0?"(empty)":b.toString();}
}
