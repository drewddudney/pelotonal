package app.homegym.bike;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.os.StatFs;
import android.system.Os;
import android.system.OsConstants;
import android.system.StructStat;
import android.util.Log;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.File;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import static app.homegym.bike.Ui.*;

/**
 * Storage accounting reads allocated blocks, so sparse files aren't counted as full multi-GB files. Website data is Ride
 * Together's own browser engine (GeckoView): its profile (files/mozilla: cookies, site storage, everyone's sign-ins) and its
 * network cache (cache/<profile>). What the bike's system WebView kept before the app had its own engine is counted with the
 * website data until it's gone.
 */
final class StorageSheet {
    private static final ExecutorService worker=Executors.newSingleThreadExecutor();
    private static final Handler main=new Handler(Looper.getMainLooper());
    private static boolean cleaning;
    private StorageSheet(){}
    static long free(Context c){return new StatFs(c.getFilesDir().getAbsolutePath()).getAvailableBytes();}
    static long total(Context c){return new StatFs(c.getFilesDir().getAbsolutePath()).getTotalBytes();}
    /** So little that an update or a game soon has no room: gold wherever the number stands. */
    static boolean low(long free){return free<750L*1024*1024;}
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
        final long total,available,games,data,websites,cache,installed;final boolean approximate;
        Snapshot(Context c){
            Count count=new Count();File external=c.getExternalFilesDir(null),root=new File(c.getApplicationInfo().dataDir),gecko=new File(c.getFilesDir(),"mozilla");
            total=total(c);available=free(c);games=count.size(external==null?null:new File(external,"roms"));
            long profile=count.size(gecko),engine=count.size(GeckoEngine.root(c)); // the web engine is part of the app, kept outside its APK
            data=Math.max(0,count.size(c.getFilesDir())-profile-engine)+count.size(new File(root,"shared_prefs"))+Math.max(0,count.size(external)-games);
            cache=pageCache(count,c.getCacheDir())+count.size(new File(c.getCacheDir(),"thumbnails"));
            websites=profile+count.size(new File(root,"app_webview"))+count.size(new File(c.getCacheDir(),"WebView"));
            long app=count.size(new File(c.getApplicationInfo().sourceDir))+count.size(new File(c.getApplicationInfo().nativeLibraryDir))+engine;
            String[] splits=c.getApplicationInfo().splitSourceDirs;if(splits!=null)for(String split:splits)app+=count.size(new File(split));installed=app;approximate=count.approximate;
        }
        /** GeckoView's network and image cache (cache/<profile>.default) and its temporary files. */
        private static long pageCache(Count count,File cacheDir){
            long bytes=count.size(new File(cacheDir,"gecko_temp"));
            File[] dirs=cacheDir.listFiles();
            if(dirs!=null)for(File d:dirs)if(d.isDirectory() && d.getName().endsWith(".default"))bytes+=count.size(d);
            return bytes;
        }
    }
    /** Legacy class art was cached as flat files. The Home library keeps images in memory. */
    private static long clearOldThumbnails(Context c){
        File[] files=new File(c.getCacheDir(),"thumbnails").listFiles();
        long bytes=0;
        if(files!=null)for(File f:files){
            if(!f.getName().matches("[0-9a-f]{24}") || !f.isFile() || java.nio.file.Files.isSymbolicLink(f.toPath()))continue;
            long size=f.length();
            if(f.delete())bytes+=size;
        }
        return bytes;
    }

    interface Cleared{void done(boolean allCleared,long thumbnails);}
    /**
     * What "Clear Caches" clears, without asking: GeckoView's network and image caches (it clears its own live cache) and the
     * class thumbnails. Sign-ins, site storage, rides, games and saves stay. An update short of room calls this itself. Main
     * thread; {@code done} runs on the main thread.
     */
    static void clearCaches(Context context,Cleared done){
        Context c=context.getApplicationContext();boolean[] pagesCleared={true};
        Runnable rest=()->worker.execute(()->{
            long thumbnails=0;boolean thumbnailOk=true;
            try{thumbnails=clearOldThumbnails(c);}catch(RuntimeException e){thumbnailOk=false;}
            UpdateLink.removeTree(new File(c.getCacheDir(),"WebView")); // the system WebView's, from before the app had its own engine
            final long cleared=thumbnails;final boolean all=pagesCleared[0] && thumbnailOk;main.post(()->done.done(all,cleared));
        });
        try{GeckoHost.clear(c,false).accept(v->rest.run(),e->{Log.w("StorageSheet","Page caches not cleared",e);pagesCleared[0]=false;rest.run();});}
        catch(RuntimeException e){Log.w("StorageSheet","Page caches not cleared",e);pagesCleared[0]=false;rest.run();}
    }
    /**
     * Ride Together's storage folder by folder, largest first, for the Mac (bike/build.sh status --storage): each top-level folder
     * of the app's data (files/ and cache/ one level down) and of its external folder (Dolphin's user folder and the games), and
     * the installed app. Allocated blocks, like the sheet. Folders under 1 MB are left out.
     */
    static Map<String,Object> folders(Context c){
        Count count=new Count();ArrayList<Map.Entry<String,Long>> sizes=new ArrayList<>();
        File root=new File(c.getApplicationInfo().dataDir),files=c.getFilesDir(),cache=c.getCacheDir(),external=c.getExternalFilesDir(null);
        File[] top=root.listFiles();
        if(top!=null)for(File f:top)if(!f.getName().equals(files.getName()) && !f.getName().equals(cache.getName()))sizes.add(new AbstractMap.SimpleEntry<>(f.getName(),count.size(f)));
        for(File dir:new File[]{files,cache,external}){
            File[] children=dir==null?null:dir.listFiles();if(children==null)continue;
            String label=dir==external?"external":dir.getName();
            for(File f:children)sizes.add(new AbstractMap.SimpleEntry<>(label+"/"+f.getName(),count.size(f)));
        }
        // The web engine's profile one site at a time: what's in it decides what can be trimmed without signing anyone out.
        Count deep=new Count();inside(deep,new File(files,"mozilla"),"files/mozilla",4,sizes); // its own count: it walks some files 4 times
        long app=count.size(new File(c.getApplicationInfo().sourceDir))+count.size(new File(c.getApplicationInfo().nativeLibraryDir));
        sizes.add(new AbstractMap.SimpleEntry<>("installed app",app));
        sizes.sort((x,y)->Long.compare(y.getValue(),x.getValue()));
        LinkedHashMap<String,Object> out=new LinkedHashMap<>();
        for(Map.Entry<String,Long> e:sizes)if(e.getValue()>=1024L*1024)out.put(e.getKey(),e.getValue());
        if(count.approximate || deep.approximate)out.put("approximate",true);
        return out;
    }
    /** Folders inside {@code dir} down to {@code depth} levels, each as "label/name/…" (the report drops those under 1 MB). */
    private static void inside(Count count,File dir,String label,int depth,ArrayList<Map.Entry<String,Long>> sizes){
        if(depth<=0)return;File[] children=dir.listFiles();if(children==null)return;
        for(File f:children){
            if(!f.isDirectory())continue;
            String name=label+"/"+f.getName();sizes.add(new AbstractMap.SimpleEntry<>(name,count.size(f)));
            inside(count,f,name,depth-1,sizes);
        }
    }
    /** What is free as the large number, the whole storage as one bar with Pelotonal's five parts in it, and the one thing that can go: the caches. */
    static Ui.Sheet show(MainActivity a){
        Ui u=a.u;Ui.Sheet s=u.sheet("Storage",null);final int own=5;
        TextView left=u.number("—",sp(112));left.setGravity(android.view.Gravity.CENTER_HORIZONTAL);LinearLayout.LayoutParams lp=Ui.tight(left,.1f,Ui.lp(-1,-2));lp.topMargin+=u.m(30);s.body.addView(left,lp);
        TextView of=u.text("Measuring…",sp(24),TERTIARY,MEDIUM);of.setGravity(android.view.Gravity.CENTER_HORIZONTAL);s.body.addView(u.space(16));s.body.addView(of,Ui.lp(-1,-2));
        Ui.Meter bar=u.meter();s.body.addView(u.space(36));s.body.addView(bar,Ui.lp(-1,u.m(18)));s.body.addView(u.space(20));
        String[] names={"Pelotonal","Games","Rides, settings and saves","Websites and sign-ins","Temporary web files","Android and other apps"};
        float[] tones={1f,.8f,.63f,.48f,.35f};int mine=readable(u.accent(),RAISED);int[] colors=new int[own+1];TextView[] sizes=new TextView[own+1];
        for(int i=0;i<=own;i++){
            colors[i]=i<own?mix(mine,tones[i]):THUMB;LinearLayout r=u.row();r.setMinimumHeight(u.m(52));
            android.view.View dot=u.dot(colors[i],0);r.addView(dot,Ui.lp(u.m(14),u.m(14)));r.addView(u.space(18));r.addView(u.text(names[i],sp(24),TEXT,MEDIUM),Ui.weight(1));
            sizes[i]=u.rowValue("");sizes[i].setFontFeatureSettings("tnum");r.addView(sizes[i]);s.body.addView(r,Ui.lp(-1,-2));
        }
        String keeps="Clearing keeps rides, sign-ins, games and saves.";TextView note=u.text(keeps,sp(22),TERTIARY,MEDIUM);note.setLineSpacing(u.m(4),1f);note.setPadding(0,u.m(18),0,0);s.body.addView(note);
        String[] came={""}; // of clearing: it stands in the sheet, which covers the shell's own notes
        Runnable refresh=()->worker.execute(()->{
            final Snapshot now;
            try{now=new Snapshot(a.getApplicationContext());}catch(RuntimeException e){main.post(()->{if(s.dialog.isShowing()){MainActivity.setText(of,"Couldn’t measure the storage. Close this and try again.");clearable(u,s,true);}});return;}
            main.post(()->{
                if(!s.dialog.isShowing())return;
                boolean low=low(now.available);long[] parts={now.installed,now.games,now.data,now.websites,now.cache,0};long rest=now.total-now.available;for(long part:parts)rest-=part;parts[own]=Math.max(0,rest);
                MainActivity.setText(left,bytes(now.available));left.setTextColor(low?GOLD:TEXT);MainActivity.setText(of,low?"free on this bike · Space is getting low":"free on this bike");
                float[] shares=new float[parts.length];for(int i=0;i<parts.length;i++){shares[i]=parts[i]/(float)now.total;MainActivity.setText(sizes[i],bytes(parts[i]));}
                bar.segments(shares,colors);
                boolean some=!bytes(0).equals(bytes(now.cache));clearable(u,s,some);
                MainActivity.setText(note,!came[0].isEmpty()?came[0]:(some?keeps:"")+(some && now.approximate?" ":"")+(now.approximate?"Some sizes are approximate.":""));note.setVisibility(note.length()>0?android.view.View.VISIBLE:android.view.View.GONE);
            });
        });
        s.action("Clear Caches",Style.SECONDARY,()->{
            if(cleaning)return;
            u.sheet("Clear Caches?","Rides, sign-ins, games and saves stay. Some web pages take longer to open the next time.")
                .action("Cancel",Style.SECONDARY,null,true).action("Clear",Style.PRIMARY,()->{
                    if(cleaning)return;cleaning=true;long before=free(a);MainActivity.setText(note,"Clearing…");
                    clearCaches(a,(allCleared,thumbnails)->main.postDelayed(()->{
                        cleaning=false;long gained=Math.max(0,free(a)-before);
                        if(a.isFinishing() || a.isDestroyed())return;
                        came[0]=!allCleared?"Some caches couldn’t be cleared. You can try again.":"Caches cleared"+(gained>=1024*1024?" · "+bytes(gained)+" more free":"");
                        if(s.dialog.isShowing())refresh.run();else a.notice(came[0]);
                    },1200));
                },true).show();
        },false).action("Done",Style.PRIMARY,null,true).show(600);
        Ui.enable(s.actions.getChildAt(0),false);refresh.run();return s;
    }
    /** "Clear Caches" is there once something can be cleared. Without it "Done" is as wide as the one answer of any other sheet. */
    private static void clearable(Ui u,Ui.Sheet s,boolean some){
        android.view.View clear=s.actions.getChildAt(0),done=s.actions.getChildAt(1);Ui.enable(clear,some);clear.setVisibility(some?android.view.View.VISIBLE:android.view.View.GONE);
        LinearLayout.LayoutParams p=(LinearLayout.LayoutParams)done.getLayoutParams();p.width=some?0:u.m(560);p.weight=some?1:0;p.leftMargin=some?u.m(16):0;done.setLayoutParams(p);
    }
    /** The rider's colour, darker: the parts of one bar. */
    private static int mix(int color,float share){return 0xff000000|Math.round((color>>16&255)*share)<<16|Math.round((color>>8&255)*share)<<8|Math.round((color&255)*share);}
}
