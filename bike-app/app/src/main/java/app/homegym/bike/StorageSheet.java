package app.homegym.bike;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.os.StatFs;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructStat;
import android.util.Log;
import android.widget.TextView;
import java.io.File;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import static app.homegym.bike.Ui.*;

/**
 * What this app takes on the bike, from allocated blocks. Website data is the app's own browser engine (GeckoView): its profile
 * (files/mozilla: cookies, site storage, everyone's sign-ins) and its network cache (cache/<profile>).
 */
final class StorageSheet {
    private static final ExecutorService worker=Executors.newSingleThreadExecutor();
    private static final Handler main=new Handler(Looper.getMainLooper());
    private static boolean cleaning;
    private StorageSheet(){}
    static long free(Context c){return new StatFs(c.getFilesDir().getAbsolutePath()).getAvailableBytes();}
    static String bytes(long bytes){return bytes>=1024L*1024*1024?String.format(Locale.US,"%.2f GB",bytes/(1024.0*1024*1024)):String.format(Locale.US,"%.0f MB",bytes/(1024.0*1024));}
    private static final class Count {
        int entries;boolean approximate;
        long size(File file){
            if(file==null)return 0;if(++entries>100000){approximate=true;return 0;}
            try{
                StructStat st=Os.lstat(file.getPath());if(OsConstants.S_ISLNK(st.st_mode))return 0;
                if(OsConstants.S_ISREG(st.st_mode))return st.st_blocks*512L;
                if(!OsConstants.S_ISDIR(st.st_mode))return 0;
                long bytes=0;File[] children=file.listFiles();if(children==null){approximate=true;return 0;}
                for(File child:children)bytes+=size(child);return bytes;
            }catch(android.system.ErrnoException missing){if(file.exists())approximate=true;return 0;}
        }
    }
    static final class Snapshot {
        final long available,data,websites,cache,installed;final boolean approximate;
        Snapshot(Context c){
            Count count=new Count();File root=new File(c.getApplicationInfo().dataDir);
            available=free(c);websites=count.size(new File(c.getFilesDir(),"mozilla"));
            data=Math.max(0,count.size(c.getFilesDir())-websites)+count.size(new File(root,"shared_prefs"));
            cache=pageCache(count,c.getCacheDir());
            installed=count.size(new File(c.getApplicationInfo().sourceDir))+count.size(new File(c.getApplicationInfo().nativeLibraryDir));
            approximate=count.approximate;
        }
        /** GeckoView's network and image cache (cache/<profile>.default) and its temporary files. */
        private static long pageCache(Count count,File cacheDir){
            long bytes=count.size(new File(cacheDir,"gecko_temp"));
            File[] dirs=cacheDir.listFiles();
            if(dirs!=null)for(File d:dirs)if(d.isDirectory() && d.getName().endsWith(".default"))bytes+=count.size(d);
            return bytes;
        }
    }
    /** Clears GeckoView's network and image caches. Sign-ins, site storage and rides stay. Main thread. */
    private static void clearCaches(Context context,java.util.function.Consumer<Boolean> done){
        try{GeckoHost.clear(context.getApplicationContext(),false).accept(v->done.accept(true),e->{Log.w("StorageSheet","Page caches not cleared",e);done.accept(false);});}
        catch(RuntimeException e){Log.w("StorageSheet","Page caches not cleared",e);done.accept(false);}
    }
    static Ui.Sheet show(MainActivity a){
        Ui u=a.u;Ui.Sheet s=u.sheet("Bike storage","Clear downloaded pages when you need space. They download again as you use the app.");
        TextView numbers=u.caption("Measuring…");s.body.addView(u.space(18));s.body.addView(numbers);
        TextView note=u.caption("");s.body.addView(u.space(18));s.body.addView(note);
        Runnable refresh=()->worker.execute(()->{
            final Snapshot snapshot;
            try{snapshot=new Snapshot(a.getApplicationContext());}catch(RuntimeException e){main.post(()->{if(s.dialog.isShowing())MainActivity.setText(numbers,"Couldn’t finish measuring app storage. Close and reopen this sheet to try again.");});return;}
            main.post(()->{
                if(!s.dialog.isShowing())return;
                MainActivity.setText(numbers,"Free on the bike: "+bytes(snapshot.available)+"\n\nRides & app data: "+bytes(snapshot.data)+"\nWebsite data & sign-ins: "+bytes(snapshot.websites)+"\nPage cache: "+bytes(snapshot.cache)+"\nInstalled app: "+bytes(snapshot.installed));
                MainActivity.setText(note,(snapshot.available<750L*1024*1024?"Space is getting low. ":"")+"Clearing keeps sign-ins, ride history and charts. Other apps and Android use the rest of the bike’s storage."+(snapshot.approximate?" Some sizes are approximate.":""));
            });
        });
        s.action("Clear caches",Style.GHOST,()->{
            if(cleaning)return;
            u.sheet("Clear page caches?","Sign-ins and rides stay saved. Some pages will take longer to open the next time.")
                .action("Cancel",Style.GHOST,null,true).action("Clear caches",Style.PRIMARY,()->{
                    if(cleaning)return;cleaning=true;long before=free(a);MainActivity.setText(note,"Clearing caches…");
                    clearCaches(a,allCleared->main.postDelayed(()->{
                        cleaning=false;long gained=Math.max(0,free(a)-before);
                        if(a.isFinishing() || a.isDestroyed())return;
                        a.notice(!allCleared?"Some caches couldn’t be cleared. You can try again.":gained>=1024*1024?"Cleared caches · "+bytes(gained)+" more free":"Caches cleared");refresh.run();
                    },1200));
                },true).show();
        },false).action("Done",Style.PRIMARY,null,true).show(760);refresh.run();return s;
    }
}
