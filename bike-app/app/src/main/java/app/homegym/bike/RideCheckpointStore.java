package app.homegym.bike;

import android.content.Context;
import android.util.AtomicFile;
import android.util.Log;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.*;

/** Small atomic workout journal. Routine writes coalesce off the UI thread; state transitions have an ordered disk barrier. */
final class RideCheckpointStore {
    static final String FILE="ride-session.json";
    private static final int MAX_BYTES=65536;
    // AtomicFile itself is not thread safe. Main's cold-start read and service instances share this lock with the writer.
    private static final Object FILES=new Object();
    private final AtomicFile file;
    private final Object pendingLock=new Object();
    private final ExecutorService disk=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"RideCheckpoint");t.setPriority(Thread.NORM_PRIORITY-1);return t;});
    private byte[] pending;private boolean scheduled,closed;
    volatile boolean healthy=true;

    RideCheckpointStore(Context context){this(new File(context.getFilesDir(),FILE));}
    RideCheckpointStore(File path){file=new AtomicFile(path);}
    static String read(Context context){return read(new AtomicFile(new File(context.getFilesDir(),FILE)));}
    String read(){return read(file);}
    private static String read(AtomicFile file){
        synchronized(FILES){
            try(InputStream in=file.openRead();ByteArrayOutputStream out=new ByteArrayOutputStream()){
                byte[] buffer=new byte[4096];int n;
                while((n=in.read(buffer))!=-1){if(out.size()+n>MAX_BYTES)throw new IOException("Workout journal is too large");out.write(buffer,0,n);}
                return out.toString(StandardCharsets.UTF_8.name());
            }catch(FileNotFoundException missing){return null;}
            catch(IOException | RuntimeException failure){Log.w("RideKeeper","Couldn't read workout journal",failure);return null;}
        }
    }
    void write(String state){
        byte[] bytes=state.getBytes(StandardCharsets.UTF_8);if(bytes.length>MAX_BYTES){healthy=false;return;}
        synchronized(pendingLock){
            if(closed)return;pending=bytes;if(scheduled)return;scheduled=true;disk.execute(this::drain);
        }
    }
    private void drain(){
        for(;;){
            byte[] bytes;
            synchronized(pendingLock){bytes=pending;pending=null;if(bytes==null){scheduled=false;return;}}
            writeNow(bytes);
        }
    }
    boolean commit(String state){
        byte[] bytes=state.getBytes(StandardCharsets.UTF_8);if(bytes.length>MAX_BYTES){healthy=false;return false;}
        Future<Boolean> written;
        synchronized(pendingLock){
            if(closed)return false;
            pending=null; // Retire older coalesced snapshots before queuing the terminal/transition state.
            written=disk.submit(()->writeNow(bytes));
        }
        try{return written.get(2,TimeUnit.SECONDS);}
        catch(InterruptedException failure){Thread.currentThread().interrupt();healthy=false;return false;}
        catch(ExecutionException | TimeoutException failure){healthy=false;Log.w("RideKeeper","Workout journal write was not confirmed",failure);return false;}
    }
    private boolean writeNow(byte[] bytes){
        synchronized(FILES){
            FileOutputStream out=null;
            try{
                out=file.startWrite();out.write(bytes);file.finishWrite(out);healthy=true;return true;
            }catch(IOException | RuntimeException failure){
                if(out!=null)file.failWrite(out);healthy=false;Log.w("RideKeeper","Couldn't persist workout recovery",failure);return false;
            }
        }
    }
    void close(){synchronized(pendingLock){closed=true;disk.shutdown();}}
}
