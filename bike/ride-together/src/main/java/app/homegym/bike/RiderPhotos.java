package app.homegym.bike;

import android.content.Context;
import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.os.Handler;
import android.os.Looper;
import android.util.LruCache;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Each rider's profile photo, set on their iPhone and synced through iCloud (RiderPhoto records) or the home's own server.
 * Avatars use it when present and fall back to the initial. Owned by the profile-photo work; the shell only calls it.
 *
 * Files: photos/&lt;rider&gt;.jpg in the app's files dir, plus photos/index.json naming the record and change tag each
 * one came from (PhotoRecords). CloudSync and HomeServer download them; this class decodes them off the UI thread, crops them to
 * circles and keeps a small cache of decoded bitmaps per size.
 */
final class RiderPhotos {
    private RiderPhotos(){}
    private static final AtomicInteger VERSION=new AtomicInteger();
    private static final Object FILES=new Object();
    private static final Handler MAIN=new Handler(Looper.getMainLooper());
    private static final ExecutorService DECODER=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"RiderPhotos");t.setDaemon(true);return t;});
    /** Decoded, square, exactly-sized bitmaps keyed "rider@px#version"; about 8 MB. */
    private static final LruCache<String,Bitmap> CACHE=new LruCache<String,Bitmap>(8*1024*1024){@Override protected int sizeOf(String k,Bitmap b){return b.getByteCount();}};
    /** Whether each rider has a photo file, checked once and then kept current by store/remove. */
    private static final ConcurrentHashMap<String,Boolean> PRESENT=new ConcurrentHashMap<>();
    /** Drawables waiting for a decode in flight, by cache key (UI thread only). */
    private static final HashMap<String,List<Circle>> WAITING=new HashMap<>();

    /** A circular drawable of {@code rider}'s photo at {@code px} pixels, or null when there's no photo yet. Cheap; safe on the UI thread. */
    static Drawable circle(Context c,String rider,int px){
        if(c==null || rider==null || rider.isEmpty() || px<=0)return null;
        File f=file(c,rider);
        Boolean present=PRESENT.get(rider);
        if(present==null){present=f.isFile() && f.length()>0;PRESENT.put(rider,present);}
        if(!present)return null;
        String key=rider+"@"+px+"#"+VERSION.get();
        Bitmap ready=CACHE.get(key);
        Circle d=new Circle(ready);
        if(ready==null)decode(rider,f,px,key,d);
        return d;
    }
    /** Bumps when a photo arrives or is removed, so screens can redraw avatars. */
    static int version(){return VERSION.get();}

    /** Decodes once per key on the background thread; every drawable asking meanwhile gets the bitmap when it's ready. */
    private static void decode(String rider,File f,int px,String key,Circle d){
        synchronized(WAITING){
            List<Circle> waiting=WAITING.get(key);
            if(waiting!=null){waiting.add(d);return;}
            waiting=new ArrayList<>();waiting.add(d);WAITING.put(key,waiting);
        }
        DECODER.execute(()->{
            Bitmap b=null;
            synchronized(FILES){
                try{b=square(f,px);}catch(Throwable ignored){}
                // An unreadable file goes, so the avatar shows the initial and the next sync downloads the photo again.
                if(b==null && f.isFile() && f.delete()){PRESENT.put(rider,false);VERSION.incrementAndGet();}
            }
            final Bitmap done=b;
            MAIN.post(()->{
                List<Circle> list;
                synchronized(WAITING){list=WAITING.remove(key);}
                if(done!=null && key.endsWith("#"+VERSION.get()))CACHE.put(key,done);
                if(list!=null)for(Circle w:list)w.set(done);
            });
        });
    }
    /** The photo centre-cropped to a square of exactly {@code px} pixels, decoded at the smallest size that's still sharp. */
    private static Bitmap square(File f,int px){
        BitmapFactory.Options bounds=new BitmapFactory.Options();bounds.inJustDecodeBounds=true;
        BitmapFactory.decodeFile(f.getPath(),bounds);
        if(bounds.outWidth<=0 || bounds.outHeight<=0)return null;
        int sample=1;while(Math.min(bounds.outWidth,bounds.outHeight)/(sample*2)>=px)sample*=2;
        BitmapFactory.Options o=new BitmapFactory.Options();o.inSampleSize=sample;o.inPreferredConfig=Bitmap.Config.ARGB_8888;
        Bitmap b=BitmapFactory.decodeFile(f.getPath(),o);
        if(b==null)return null;
        int side=Math.min(b.getWidth(),b.getHeight());
        Bitmap sq=side==b.getWidth() && side==b.getHeight()?b:Bitmap.createBitmap(b,(b.getWidth()-side)/2,(b.getHeight()-side)/2,side,side);
        Bitmap out=side==px?sq:Bitmap.createScaledBitmap(sq,px,px,true);
        if(sq!=b && sq!=out)sq.recycle();
        if(b!=out && b!=sq)b.recycle();
        out.prepareToDraw();
        return out;
    }

    /** A bitmap drawn as a circle through a BitmapShader, scaled to whatever bounds it's given. Dark until its bitmap arrives. */
    private static final class Circle extends Drawable {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG);
        private final Paint pending=new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Matrix matrix=new Matrix();
        private Bitmap bitmap;private BitmapShader shader;
        Circle(Bitmap b){pending.setColor(Ui.SURFACE);set(b);}
        void set(Bitmap b){
            if(b==null || b.isRecycled()){invalidateSelf();return;}
            bitmap=b;shader=new BitmapShader(b,Shader.TileMode.CLAMP,Shader.TileMode.CLAMP);paint.setShader(shader);
            fit();invalidateSelf();
        }
        @Override protected void onBoundsChange(Rect bounds){fit();}
        private void fit(){
            if(bitmap==null)return;
            Rect r=getBounds();if(r.isEmpty())return;
            float s=Math.max(r.width()/(float)bitmap.getWidth(),r.height()/(float)bitmap.getHeight());
            matrix.setScale(s,s);matrix.postTranslate(r.left+(r.width()-bitmap.getWidth()*s)/2f,r.top+(r.height()-bitmap.getHeight()*s)/2f);
            shader.setLocalMatrix(matrix);
        }
        @Override public void draw(Canvas canvas){
            Rect r=getBounds();if(r.isEmpty())return;
            canvas.drawCircle(r.exactCenterX(),r.exactCenterY(),Math.min(r.width(),r.height())/2f,bitmap==null?pending:paint);
        }
        @Override public void setAlpha(int alpha){paint.setAlpha(alpha);pending.setAlpha(alpha);invalidateSelf();}
        @Override public void setColorFilter(ColorFilter filter){paint.setColorFilter(filter);invalidateSelf();}
        @Override public int getOpacity(){return PixelFormat.TRANSLUCENT;}
    }

    // ---- Files, written by the worker threads of CloudSync and HomeServer ----
    private static File dir(Context c){return new File(c.getFilesDir(),"photos");}
    private static File file(Context c,String rider){return new File(dir(c),rider+".jpg");}
    private static File indexFile(Context c){return new File(dir(c),"index.json");}

    /** Which record each rider's photo (or removal) came from; a rider whose photo file is missing is left out, so it's fetched again. */
    static Map<String,PhotoRecords.Stored> index(Context c){
        synchronized(FILES){
            Map<String,PhotoRecords.Stored> all=PhotoRecords.readIndex(read(indexFile(c)));
            Iterator<Map.Entry<String,PhotoRecords.Stored>> it=all.entrySet().iterator();
            while(it.hasNext()){Map.Entry<String,PhotoRecords.Stored> e=it.next();if(!e.getValue().removed && !file(c,e.getKey()).isFile())it.remove();}
            return all;
        }
    }
    /** Any few bytes that are no mark of a JPEG. */
    private static final byte[] MORE={0x5a,0x33,0x6c,0x15,0x4e,0x71,0x2b,0x66,0x59,0x1c,0x47,0x3a,0x65,0x13,0x78,0x2d,0x56,0x39,0x6a,0x17,0x4c,0x73,0x28,0x65};
    /**
     * Whether Android can draw all of a square JPEG. One that breaks off is refused by the decoder, but not when an end mark stands
     * behind what's there: then the missing rest is grey, as a wall in a good photo may be. So it's drawn a second time with a few bytes
     * more before the end mark. A whole picture needs none of them and stays the same; in one with a gap they turn into something.
     */
    static boolean draws(byte[] jpeg){
        if(jpeg.length<4)return false;
        byte[] longer=Arrays.copyOf(jpeg,jpeg.length+MORE.length);System.arraycopy(MORE,0,longer,jpeg.length-2,MORE.length);
        System.arraycopy(jpeg,jpeg.length-2,longer,longer.length-2,2);
        Bitmap one=small(jpeg),other=one==null?null:small(longer);boolean whole=other!=null && one.sameAs(other);
        if(one!=null)one.recycle();if(other!=null)other.recycle();
        return whole;
    }
    private static Bitmap small(byte[] jpeg){
        try{
            return ImageDecoder.decodeBitmap(ImageDecoder.createSource(java.nio.ByteBuffer.wrap(jpeg)),(decoder,info,source)->{
                int side=info.getSize().getWidth();if(side!=info.getSize().getHeight() || side>4096)throw new IllegalArgumentException("not a picture of a person");
                decoder.setAllocator(ImageDecoder.ALLOCATOR_SOFTWARE);decoder.setTargetSampleSize(Math.max(1,side/128));
            });
        }catch(IOException | RuntimeException broken){return null;}
    }
    /** The photo as it was saved, or made smaller for somebody who takes {@code most} bytes. Null without one that can be drawn. */
    static byte[] jpeg(Context c,String rider,int most) throws IOException {
        synchronized(FILES){
            File f=file(c,rider);if(!f.isFile())return null;
            if(f.length()<=most)return java.nio.file.Files.readAllBytes(f.toPath());
            Bitmap b=square(f,512);if(b==null)return null;
            ByteArrayOutputStream out=new ByteArrayOutputStream();b.compress(Bitmap.CompressFormat.JPEG,85,out);b.recycle();
            return out.size()<=most?out.toByteArray():null;
        }
    }
    /** iCloud and the home's server may each bring one at this moment: whoever comes last must not undo the newer one. */
    private static boolean late(Context c,String rider,PhotoRecords.Photo from){
        PhotoRecords.Stored now=index(c).get(rider);
        return now!=null && !PhotoRecords.newer(from.updatedAt,from.recordName,now);
    }
    /** Saves a downloaded photo for {@code rider} and redraws every avatar. */
    static void store(Context c,String rider,byte[] jpeg,PhotoRecords.Photo from) throws IOException {
        synchronized(FILES){
            if(late(c,rider,from))return;
            File d=dir(c);if(!d.isDirectory() && !d.mkdirs())throw new IOException("no photos folder");
            write(file(c,rider),jpeg);
            record(c,rider,PhotoRecords.Stored.of(from));
        }
        changed(rider,true);
    }
    /** The rider took their photo away: back to the initial everywhere. */
    static void remove(Context c,String rider,PhotoRecords.Photo from) throws IOException {
        synchronized(FILES){
            if(late(c,rider,from))return;
            File f=file(c,rider);
            if(f.exists() && !f.delete())throw new IOException("couldn’t delete "+f.getName());
            File d=dir(c);if(!d.isDirectory() && !d.mkdirs())throw new IOException("no photos folder");
            record(c,rider,PhotoRecords.Stored.of(from));
        }
        changed(rider,false);
    }
    private static void record(Context c,String rider,PhotoRecords.Stored s) throws IOException {
        Map<String,PhotoRecords.Stored> all=PhotoRecords.readIndex(read(indexFile(c)));
        all.put(rider,s);
        write(indexFile(c),PhotoRecords.writeIndex(all).getBytes(StandardCharsets.UTF_8));
    }
    private static void changed(String rider,boolean present){
        PRESENT.put(rider,present);
        VERSION.incrementAndGet();
        CACHE.evictAll();
    }
    private static void write(File to,byte[] bytes) throws IOException {
        File tmp=new File(to.getPath()+".tmp");
        try(FileOutputStream out=new FileOutputStream(tmp)){out.write(bytes);out.getFD().sync();}
        if(!tmp.renameTo(to)){tmp.delete();throw new IOException("couldn’t save "+to.getName());}
    }
    private static String read(File f){
        if(!f.isFile())return "";
        try(InputStream in=new FileInputStream(f)){
            ByteArrayOutputStream out=new ByteArrayOutputStream();byte[] buf=new byte[4096];int n;
            while((n=in.read(buf))>0)out.write(buf,0,n);
            return new String(out.toByteArray(),StandardCharsets.UTF_8);
        }catch(IOException e){return "";}
    }
}
