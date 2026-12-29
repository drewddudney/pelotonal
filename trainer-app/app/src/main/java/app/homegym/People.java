package app.homegym;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.AtomicFile;
import android.util.Log;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** The pictures of the people of this house. They are looked after on the home server; this trainer keeps the last good list and the
 *  pictures in its own files, so they are there without the server too. They are only a look: names, colours and sign-in stay with
 *  Household, and whatever goes wrong here leaves everything as it was.
 *  Main thread only; questions, downloads and writing are on "people", reading and decoding on "faces". */
final class People {
    /** A workout is on the screen: nothing is asked, read or decoded then. */
    interface Quiet {boolean now();}
    interface Watcher {void people();}

    private static final int BYTES=184320,LEAST=256,LARGEST=1024;   // what the home server keeps: a square JPEG
    private static final int SIZES=3;                       // ready to draw in 64, 128 and 256 px
    private static final Handler UI=new Handler(Looper.getMainLooper());
    private static final ExecutorService ASK=one("people"),FILES=one("faces");
    private static ExecutorService one(String name){return Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,name);t.setDaemon(true);return t;});}

    /** One picture, ready to draw in the sizes that somebody asked for. */
    private static final class Face {
        final String etag;
        final Bitmap[] at=new Bitmap[SIZES];
        final boolean[] asked=new boolean[SIZES];
        boolean odd;                                       // the bytes are right, but it cannot be drawn
        Face(String etag){this.etag=etag;}
    }
    private static File folder;
    private static Quiet quiet;
    private static PeopleList said,list;                    // the last word of the server, and what of it can be shown
    private static final Set<String> here=new HashSet<>();  // the pictures in our files
    private static final Map<String,Long> later=new HashMap<>();     // a picture that did not come, and when it is worth another try
    private static final Map<String,Face> faces=new HashMap<>();
    private static final List<Watcher> watchers=new ArrayList<>();
    private static boolean busy=true;                       // until our files have been read
    private static long next;
    private static String told;
    private People(){}

    static void open(Context c,Quiet q) {
        quiet=q;
        if(folder!=null)return;
        folder=new File(c.getNoBackupFilesDir(),"people");
        FILES.execute(()->{
            PeopleList kept=null;
            Set<String> found=new HashSet<>();
            try {
                kept=PeopleList.read(new JSONObject(new String(new AtomicFile(new File(folder,"people.json")).readFully(),"UTF-8")));
                if(kept!=null)for(String etag:kept.pictures())if(file(etag).isFile())found.add(etag);
            } catch(IOException | JSONException none) { /* the first start, or a damaged copy: the server has it all */ }
            PeopleList start=kept;
            UI.post(()->{
                here.addAll(found);
                busy=false;
                if(start!=null)show(start.over(null,here));
            });
        });
    }
    /** The page is going: it must not be kept alive from here. */
    static void close(Quiet q){if(quiet==q)quiet=null;}
    private static boolean quiet(){return quiet==null || quiet.now();}
    private static File file(String etag){return new File(folder,etag+".jpg");}

    static void watch(Watcher w){watchers.add(w);}
    static void unwatch(Watcher w){watchers.remove(w);}
    private static void tell(){for(Watcher w:new ArrayList<>(watchers))if(watchers.contains(w))w.people();}

    // ---------------------------------------------------------------- what the pages ask

    static String initials(String uid,String name) {
        return PeopleList.initials(list==null?null:list.get(uid),name);
    }
    /** For somebody without a colour of his own: the one that every other device shows. */
    static int color(String uid,int other) {
        PeopleList.Person p=list==null?null:list.get(uid);
        return p==null?other:p.color;
    }
    /** Changes with the picture. */
    static String etag(String uid) {
        PeopleList.Person p=list==null?null:list.get(uid);
        return p==null || p.etag==null?"":p.etag;
    }
    /** The picture for a disc of this size, null = the letters. One that is not ready is made ready, but never beside a workout: there only
     *  what was ready before it is shown. */
    static Bitmap picture(String uid,int size) {
        Face f=faces.get(uid);
        if(f==null)return null;
        int i=size<=64?0:size<=128?1:2;
        if(f.at[i]==null && !f.asked[i] && !quiet())make(uid,f,i);
        for(int k=i;k<SIZES;k++)if(f.at[k]!=null)return f.at[k];
        for(int k=i-1;k>=0;k--)if(f.at[k]!=null)return f.at[k];
        return null;
    }
    /** There is a picture, it is only not ready yet. */
    static boolean coming(String uid){Face f=faces.get(uid);return f!=null && !f.odd;}
    /** The list has another name or colour than the pages: worth asking for the household at once. Only once for every list, for the two may
     *  differ for good. */
    static boolean newer(Household shown) {
        if(list==null || shown==null || list.rev.equals(told) || !list.differs(shown.members))return false;
        told=list.rev;
        return true;
    }

    // ---------------------------------------------------------------- the home server

    /** Is it time to ask again? A page may call this as often as it likes. */
    static void look() {
        long now=SystemClock.elapsedRealtime();
        if(busy || now<next || quiet())return;
        busy=true;
        ASK.execute(()->{
            PeopleList found=null;
            int status=0;
            // A snapshot of its own: it proves that the home server spoke and not the copy on this trainer. The household's must never have this question
            // in it, for an old server's "no" would make all of the household be read again.
            try(HouseholdRoute.Snapshot own=new HouseholdRoute.Snapshot(true)) {
                JSONObject answer=PiClient.people();
                status=200;
                found=PeopleList.read(answer);
            } catch(PiClient.HttpError no) {
                status=no.status;
            } catch(Exception away) {
                Log.i("GymLink","people: "+away.getClass().getSimpleName());
            }
            PeopleList answer=found;
            long pause=PeopleList.pause(status,found!=null);
            UI.post(()->{
                next=now+pause;
                if(answer!=null) {
                    said=answer;
                    later.keySet().retainAll(said.pictures());
                    settle();
                }
                fetch();
            });
        });
    }
    /** The pictures that are not here yet, one after the other. */
    private static void fetch() {
        long now=SystemClock.elapsedRealtime();
        PeopleList.Person whose=null;
        if(said!=null && !quiet())for(PeopleList.Person p:said.missing(here))if(whose==null && (!later.containsKey(p.etag) || now>=later.get(p.etag)))whose=p;
        if(whose==null){busy=false;return;}
        String etag=whose.etag,path="/local/gym/photo/"+whose.uid+"?v="+etag.substring(0,16);
        ASK.execute(()->{
            int status=0;
            boolean good=false;
            File part=new File(folder,"new.part");
            try {
                folder.mkdirs();
                PiClient.download(path,part,BYTES);
                status=200;
                byte[] bytes=whole(part);
                good=etag.equals(PeopleList.hash(bytes)) && bounds(bytes)!=null && part.renameTo(file(etag));
            } catch(PiClient.HttpError no) {
                status=no.status;
            } catch(Exception away) {
                Log.i("GymLink","picture: "+away.getClass().getSimpleName());
            } finally {part.delete();}
            boolean kept=good;
            long pause=PeopleList.pause(status,false);
            UI.post(()->{
                if(kept){here.add(etag);settle();}
                else later.put(etag,SystemClock.elapsedRealtime()+pause);
                fetch();
            });
        });
    }
    /** What is known now, on the pages and in our files. */
    private static void settle() {
        PeopleList now=(said==null?list:said).over(list,here);
        if(now.same(list))return;
        show(now);
        Set<String> used=now.pictures();
        ASK.execute(()->{
            try {
                folder.mkdirs();
                AtomicFile to=new AtomicFile(new File(folder,"people.json"));
                FileOutputStream out=to.startWrite();
                try {out.write(now.write().toString().getBytes("UTF-8"));to.finishWrite(out);}
                catch(IOException | JSONException failed){to.failWrite(out);throw failed;}
                File[] files=folder.listFiles();
                if(files!=null)for(File f:files)if(f.getName().endsWith(".jpg") && !used.contains(f.getName().replace(".jpg","")))f.delete();
            } catch(IOException | JSONException full){Log.w("GymLink","people not kept: "+full.getClass().getSimpleName());}
        });
    }
    private static void show(PeopleList now) {
        list=now;
        here.retainAll(now.pictures());
        Map<String,Face> before=new HashMap<>(faces);
        faces.clear();
        for(PeopleList.Person p:now.all)if(p.pictured()) {
            Face f=before.get(p.uid);
            faces.put(p.uid,f!=null && f.etag.equals(p.etag)?f:new Face(p.etag));
            picture(p.uid,64);                             // the lift screen takes only what is ready before the workout
        }
        tell();
    }

    // ---------------------------------------------------------------- our files

    private static void make(String uid,Face f,int size) {
        f.asked[size]=true;
        FILES.execute(()->{
            byte[] bytes=null;
            Bitmap picture=null;
            try {
                bytes=whole(file(f.etag));
                if(!f.etag.equals(PeopleList.hash(bytes)))bytes=null;       // cut off by a loss of power, for example
                else picture=decode(bytes,64<<size);
            } catch(IOException gone) { /* it is fetched again */ }
            boolean right=bytes!=null;
            Bitmap ready=picture;
            UI.post(()->{
                if(faces.get(uid)!=f)return;
                f.at[size]=ready;
                f.odd=right && ready==null;
                if(right){tell();return;}
                here.remove(f.etag);
                settle();
            });
        });
    }
    private static byte[] whole(File f) throws IOException {
        byte[] all=new byte[(int)Math.min(f.length(),BYTES)];
        try(java.io.DataInputStream in=new java.io.DataInputStream(new FileInputStream(f))){in.readFully(all);}
        return all;
    }
    /** null = not a picture that belongs in a circle. */
    private static BitmapFactory.Options bounds(byte[] bytes) {
        BitmapFactory.Options o=new BitmapFactory.Options();
        o.inJustDecodeBounds=true;
        BitmapFactory.decodeByteArray(bytes,0,bytes.length,o);
        return "image/jpeg".equals(o.outMimeType) && o.outWidth==o.outHeight && o.outWidth>=LEAST && o.outWidth<=LARGEST?o:null;
    }
    private static Bitmap decode(byte[] bytes,int least) {
        BitmapFactory.Options o=bounds(bytes);
        if(o==null)return null;
        o.inJustDecodeBounds=false;
        o.inSampleSize=1;
        while(o.outWidth/(2*o.inSampleSize)>=least)o.inSampleSize*=2;
        return BitmapFactory.decodeByteArray(bytes,0,bytes.length,o);
    }
}
