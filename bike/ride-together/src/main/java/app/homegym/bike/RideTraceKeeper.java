package app.homegym.bike;

import android.content.Context;
import android.os.SystemClock;
import android.util.Log;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.HashSet;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.Executor;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.function.BooleanSupplier;
import java.util.concurrent.Executors;

/**
 * Records the unfinished ride's {@link RideTrace} for RideService and keeps it with the saved ride, one small file per ride
 * in the app's files: {@code ride-traces/<ride ID>.trace} (the history entry names it as {@code trace_file}). The ride in
 * progress is kept as {@code <ride ID>.part} every 15 s, so a ride restored after the process ended keeps its chart up to
 * then; time it couldn't see stays missing. Only a rider handoff adds a matching ID to the journal and unfinished chart.
 * Recording can never slow or break the ride: files are written on a background thread, and any problem here only costs
 * the chart (it is logged and the ride carries on).
 */
final class RideTraceKeeper {
    static final String DIR="ride-traces";
    private static final long PART_EVERY_MS=15000;
    private final File dir;
    private String session="";
    private RideTrace trace;
    private boolean wasActive,dirty;
    private long pausedAtWall=-1,pausedAtRide,lastWrite;
    private String lastSegment;
    /** File writes, off the main thread, in order. */
    private static final ExecutorService DISK=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"RideTrace");t.setPriority(Thread.MIN_PRIORITY);return t;});

    static final String HANDOFF_ID="trace_handoff_id";
    private String handoffSession, handoffId;

    RideTraceKeeper(Context c, JSONObject journal){
        dir=new File(c.getFilesDir(),DIR);
        handoffSession=journal.optString("session_id");
        handoffId=journal.optString(HANDOFF_ID);
    }

    private String handoffFor(String id){
        return handoffSession.equals(id) ? handoffId : "";
    }

    void checkpoint(JSONObject journal) throws org.json.JSONException {
        String current=handoffFor(journal.optString("session_id"));
        if(!current.isEmpty())journal.put(HANDOFF_ID,current);
    }

    /** Read-only, on the same main thread as bike() and tick(). Never show another session's samples. */
    int powerAt(String id,int bucket){
        return trace!=null && session.equals(id)?trace.value(RideTrace.POWER,bucket):RideTrace.MISSING;
    }
    /** The heart rate, on the same terms. */
    int heartAt(String id,int bucket){
        return trace!=null && session.equals(id)?trace.value(RideTrace.HEART,bucket):RideTrace.MISSING;
    }

    static File file(Context c,String rideId){return new File(new File(c.getFilesDir(),DIR),RideId.fileStem(rideId)+".trace");}
    private File part(String id){return new File(dir,RideId.fileStem(id)+".part");}
    /** The saved ride's trace, or null for rides saved before charts (or a file that can't be read). */
    static RideTrace read(Context c,String rideId){
        File f=file(c,rideId);if(!f.isFile() || f.length()>1<<20)return null;
        try{return RideTrace.decode(java.nio.file.Files.readAllBytes(f.toPath()));}
        catch(IOException | RuntimeException e){Log.w("RideTrace","Couldn't read the chart for "+rideId,e);return null;}
    }
    static boolean write(File target,byte[] bytes){
        File parent=target.getParentFile();if(parent==null || !(parent.isDirectory() || parent.mkdirs()))return false;
        File tmp=new File(parent,target.getName()+".tmp");
        try(FileOutputStream out=new FileOutputStream(tmp)){out.write(bytes);out.getFD().sync();}
        catch(IOException e){Log.w("RideTrace","Couldn't save "+target.getName(),e);tmp.delete();return false;}
        return tmp.renameTo(target);
    }

    /** Once a second from RideService's clock: follows the ride (new, restored, finished), its pauses, title and heart rate. */
    void tick(RideService s){
        try{tickOnce(s);}catch(RuntimeException e){Log.w("RideTrace","Chart recording skipped a beat",e);}
    }
    private void tickOnce(RideService s){
        String id=s.sessionId==null?"":s.sessionId;
        if(!id.equals(session)){
            if(!session.isEmpty()){File old=part(session);DISK.execute(old::delete);} // saved (its .trace is written) or discarded: the part goes either way
            session=id;trace=null;wasActive=false;pausedAtWall=-1;lastSegment=null;dirty=false;lastWrite=SystemClock.elapsedRealtime();
            if(!id.isEmpty()){trace=restore(id);if(trace==null)trace=new RideTrace();else lastSegment=trace.lastSegment();}
        }
        if(trace==null)return;
        long now=SystemClock.elapsedRealtime(),rideMs=s.engine.durationMs;boolean active=s.engine.active;
        if(active){
            if(!wasActive && pausedAtWall>=0){trace.paused(pausedAtRide,now-pausedAtWall);dirty=true;}
            pausedAtWall=-1;
            String title=!s.classTitle.isEmpty()?s.classTitle:!s.gameTitle.isEmpty()?s.gameTitle:"Free ride",segment=s.rideMode+"\n"+title;
            if(!segment.equals(lastSegment)){trace.segment(rideMs,s.rideMode,title);lastSegment=segment;dirty=true;}
            RideService.Heart h=s.heart;
            if(h!=null && h.fresh()){trace.heart(rideMs,h.bpm);dirty=true;}
        }else if(wasActive){pausedAtWall=now;pausedAtRide=rideMs;}
        wasActive=active;
        if (dirty && now - lastWrite >= PART_EVERY_MS) {
            File target = part(session);
            RideTrace.Snapshot snapshot = trace.snapshot(handoffFor(session));
            DISK.execute(() -> writeCheckpoint(target, snapshot));
            lastWrite = now;
            dirty = false;
        }
    }

    // Keep compression and writes on the same FIFO as final saves and deletes.
    // Never let a failed checkpoint terminate the process or mutate the live ride.
    private static void writeCheckpoint(File target, RideTrace.Snapshot snapshot) {
        try {
            if (!write(target, snapshot.encode())) {
                Log.w("RideTrace", "Chart checkpoint not written");
            }
        } catch (RuntimeException failure) {
            Log.w("RideTrace", "Chart checkpoint skipped", failure);
        }
    }
    /** A fresh bike reading while the ride records. */
    void bike(RideService s,BikeTelemetry.Sample sample){
        if(trace==null || !s.engine.active || !session.equals(s.sessionId))return;
        try{trace.bike(s.engine.durationMs,sample.watts,sample.cadence,sample.currentResistance);dirty=true;}
        catch(RuntimeException e){Log.w("RideTrace","Chart reading skipped",e);}
    }
    /** The ride was handed to somebody else: the first rider's heart rate isn't theirs, in the chart no more than in the averages. */
    void heartStartsOver(String id){
        // Rotate even before the first tick and even when returning to the original rider.
        handoffSession=id;
        handoffId=java.util.UUID.randomUUID().toString();
        if(trace!=null && session.equals(id)){trace.forget(RideTrace.HEART);dirty=true;}
    }
    private RideTrace restore(String id){
        File f=part(id);if(!f.isFile())return null;
        try{return RideTrace.restoreCheckpoint(java.nio.file.Files.readAllBytes(f.toPath()),handoffFor(id));}
        catch(IOException | RuntimeException e){return null;}
    }
    /**
     * Saves the finished ride's trace (called by saveRide before the history entry is written) and returns its file name for
     * the entry, or null if it couldn't be written. Also forgets trace files of rides no longer in history.
     */
    String save(Context c,RideService s){
        try{return saveOnce(c,s);}catch(RuntimeException e){Log.w("RideTrace","Ride saved without its chart",e);return null;}
    }
    private String saveOnce(Context c,RideService s){
        if(!s.sessionId.equals(session))tick(s); // the clock hasn't seen this ride yet
        if(trace==null || s.sessionId.isEmpty())return null;
        RideEngine e=s.engine;
        trace.finish(e.durationMs,e.maxHeartRate,e.heartMs>0 && Effort.validMax(e.maxHeartRate)?e.zoneMs:null);
        // History may be committed immediately after this returns. Only name a chart whose disk write has completed.
        File target=file(c,session),old=part(session);byte[] bytes=trace.encode();String keep=session;
        Future<Boolean> saved=submitSave(DISK,()->{
            if(!write(target,bytes))return false;
            old.delete();
            return true;
        },()->{
            try{prune(c,keep);}
            catch(RuntimeException failure){Log.w("RideTrace","Couldn’t clean up old charts",failure);}
        });
        try{return saved.get(2,TimeUnit.SECONDS)?target.getName():null;}
        catch(InterruptedException failure){Thread.currentThread().interrupt();return null;}
        catch(java.util.concurrent.ExecutionException | java.util.concurrent.TimeoutException failure){Log.w("RideTrace","Chart write was not confirmed before saving totals",failure);return null;}
    }
    /**
     * Confirm the durable write before pruning. A slow directory scan must not hold up the Save
     * button or use the chart's two-second deadline. Keep housekeeping in the same serial job:
     * posting a second job could let a later ride's part file get ahead of the cleanup.
     */
    static Future<Boolean> submitSave(Executor disk,BooleanSupplier write,Runnable prune){
        CompletableFuture<Boolean> saved=new CompletableFuture<>();
        disk.execute(()->{
            boolean written;
            try{written=write.getAsBoolean();}
            catch(RuntimeException failure){saved.completeExceptionally(failure);return;}
            saved.complete(written);
            if(written)prune.run();
        });
        return saved;
    }

    /** Removes trace files whose rides were deleted (and stray parts), keeping {@code current}. */
    private void prune(Context c,String current){
        File[] files=dir.listFiles();if(files==null)return;
        HashSet<String> keep=new HashSet<>();keep.add(RideId.fileStem(current));
        try{JSONArray all=new JSONArray(c.getSharedPreferences("household",Context.MODE_PRIVATE).getString("history","[]"));
            for(int i=0;i<all.length();i++){JSONObject r=all.optJSONObject(i);if(r!=null)keep.add(RideId.fileStem(r.optString("id")));}
        }catch(org.json.JSONException ex){return;} // unreadable history: delete nothing
        for(File f:files){
            String n=f.getName();int dot=n.lastIndexOf('.');if(dot<=0)continue;
            if(!keep.contains(n.substring(0,dot)))f.delete();
        }
    }
}
