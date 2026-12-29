package app.homegym.bike;

import android.content.Context;
import android.content.pm.PackageInfo;
import android.system.Os;
import android.system.OsConstants;
import android.util.Log;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/**
 * The web engine on the bike: GeckoView's libxul.so (147 MB), which an APK may leave out (EngineRules says why). The
 * APK's assets/engine.json names the one it needs; the Mac sends it (UpdateLink's {@code POST /engine}) into
 * files/engine/<sha256>/libxul.so with a "verified" marker, and GeckoHost starts GeckoView only once that's there, pointing its
 * loader at it. Without it everything else works; the web screens say the engine is missing.
 *
 * Every Gecko process (the main one and its :tab, :gpu … helpers) loads libxul.so from that file: GeckoHost passes its path in
 * the runtime's environment (MOZ_ANDROID_LIBDIR_OVERRIDE, which GeckoView 158's libmozglue.so reads before it opens libxul.so,
 * and which GeckoView hands every child process with the rest of the runtime's extras). The other Gecko libraries stay in the
 * APK. Apps targeting Android 10 may load libraries from their own files (only running programs from there is blocked).
 */
final class GeckoEngine {
    private static final String TAG="GeckoEngine";
    /** Held while files/engine changes: an upload being stored, startup's cleanup. Never on the main thread for long. */
    static final Object FILES=new Object();
    private static boolean read;private static EngineRules.Need need;private static boolean unreadable;
    private static volatile boolean ready;
    private GeckoEngine(){}

    /** What this APK needs (assets/engine.json), or null when the engine is inside the APK (no engine.json). */
    static synchronized EngineRules.Need need(Context c){
        if(read)return need;
        read=true;
        try(InputStream in=c.getAssets().open(EngineRules.ASSET)){
            ByteArrayOutputStream b=new ByteArrayOutputStream();byte[] buf=new byte[4096];int n;while((n=in.read(buf))>0 && b.size()<65536)b.write(buf,0,n);
            need=EngineRules.need(b.toString("UTF-8"));
            if(need==null){unreadable=true;Log.e(TAG,"engine.json doesn't name an engine");}
        }catch(FileNotFoundException e){need=null; // an APK with the engine inside
        }catch(IOException e){unreadable=true;Log.e(TAG,"Couldn't read engine.json",e);}
        return need;
    }
    static File root(Context c){return new File(c.getFilesDir(),EngineRules.DIR);}
    static File dir(Context c,String sha){return new File(root(c),sha);}
    static File lib(Context c,String sha){return new File(dir(c,sha),EngineRules.LIB);}
    static File marker(Context c,String sha){return new File(dir(c,sha),EngineRules.MARKER);}
    private static String text(File f){
        if(!f.isFile() || f.length()>256)return null;
        try(InputStream in=new FileInputStream(f)){byte[] b=new byte[(int)f.length()];int got=0,n;while(got<b.length && (n=in.read(b,got,b.length-got))>0)got+=n;return new String(b,0,got,StandardCharsets.US_ASCII);}
        catch(IOException e){return null;}
    }
    /** The engine stored as {@code sha} is checked and whole ({@code bytes}: the size expected, -1 for the marker's). Two file reads, no hashing. */
    static boolean verified(Context c,String sha,long bytes){
        return EngineRules.sha(sha) && EngineRules.verified(sha,bytes,text(marker(c,sha)),lib(c,sha).length());
    }
    /**
     * GeckoView may start: the engine this APK needs is on the bike and was checked when it arrived (or it's inside the APK).
     * Once true it stays true for the process: the engine in use is never removed or rewritten while the app runs.
     */
    static boolean ready(Context c){
        if(ready)return true;
        EngineRules.Need n=need(c);
        boolean ok;synchronized(GeckoEngine.class){ok=n==null?!unreadable:verified(c,n.sha256,n.bytes);}
        if(ok)ready=true;
        return ok;
    }
    /** The libxul.so GeckoView should load, or null for the APK's own (an APK with the engine inside). Only when ready. */
    static String library(Context c){EngineRules.Need n=need(c);return n==null?null:lib(c,n.sha256).getAbsolutePath();}
    /** Every checked engine on the bike: the one in use and any sent ahead for a newer version. */
    static List<String> verifiedEngines(Context c){
        ArrayList<String> out=new ArrayList<>();String[] names=root(c).list();
        if(names!=null)for(String name:names)if(verified(c,name,-1))out.add(name);
        return out;
    }
    static long storedBytes(Context c){return size(root(c));}
    private static long size(File f){
        if(f.isFile())return f.length();
        long sum=0;File[] children=f.listFiles();if(children!=null)for(File child:children)sum+=size(child);return sum;
    }
    /** GET /status's "engine" (EngineRules.status). */
    static Map<String,Object> status(Context c){
        return EngineRules.status(need(c),ready(c),verifiedEngines(c),storedBytes(c));
    }

    /**
     * At every start of the main process (RideApp), off the main thread: files/engine keeps the engine this version needs and one
     * sent ahead for a newer version (EngineRules.prune); old engines, half-received files and strays go.
     */
    static void prune(Context context){
        Context app=context.getApplicationContext();
        if(!app.getPackageName().equals(android.app.Application.getProcessName()))return; // Gecko's helper processes share these files
        new Thread(()->{
            try{
                EngineRules.Need n=need(app);long installedAt=0;
                try{PackageInfo own=app.getPackageManager().getPackageInfo(app.getPackageName(),0);installedAt=own.lastUpdateTime;}catch(Exception ignored){}
                synchronized(FILES){
                    File root=root(app);File[] entries=root.listFiles();if(entries==null)return;
                    ArrayList<EngineRules.Stored> stored=new ArrayList<>();
                    for(File f:entries){
                        boolean dir=f.isDirectory(),ok=dir && verified(app,f.getName(),-1);
                        stored.add(new EngineRules.Stored(dir?f.getName():"/"+f.getName(),ok,ok?marker(app,f.getName()).lastModified():0));
                    }
                    for(String name:EngineRules.prune(stored,n==null?null:n.sha256,installedAt)){
                        File f=new File(root,name.startsWith("/")?name.substring(1):name);
                        Log.i(TAG,"Removing "+(EngineRules.sha(name)?"engine "+name.substring(0,12):f.getName())+" ("+UpdateRules.mb(size(f))+")");
                        UpdateLink.removeTree(f);
                    }
                    String[] kept=root.list();
                    if(kept!=null)for(String name:kept){File part=new File(dir(app,name),EngineRules.PART);if(part.exists() && part.delete())Log.i(TAG,"Removed a half-received engine");}
                }
                Log.i(TAG,n==null?"The web engine is inside the APK":ready(app)?"Web engine "+n.sha256.substring(0,12)+" is ready":"Web engine "+n.sha256.substring(0,12)+" ("+UpdateRules.mb(n.bytes)+") isn’t on the bike yet: send it from the Mac (bike-link.py push or engine)");
            }catch(RuntimeException e){Log.w(TAG,"Couldn't tidy the engine folder",e);}
        },"Engine folder").start();
    }

    /** Flushes a folder's entries (a rename or a new file) to storage; best effort. */
    static void syncDir(File dir){
        try{FileDescriptor fd=Os.open(dir.getPath(),OsConstants.O_RDONLY,0);try{Os.fsync(fd);}finally{Os.close(fd);}}
        catch(Exception e){Log.w(TAG,"Couldn't sync "+dir.getName(),e);}
    }
    /** Writes the "verified" marker for a stored engine: a temporary file, synced, then renamed over. */
    static void writeMarker(Context c,String sha,long bytes) throws IOException {
        File dir=dir(c,sha),tmp=new File(dir,EngineRules.MARKER+".tmp"),marker=marker(c,sha);
        try(FileOutputStream out=new FileOutputStream(tmp)){out.write(EngineRules.marker(sha,bytes).getBytes(StandardCharsets.US_ASCII));out.getFD().sync();}
        if(!tmp.renameTo(marker)){tmp.delete();throw new IOException("couldn’t write the engine’s marker");}
        syncDir(dir);
    }
}
