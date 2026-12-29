package app.homegym.bike;

import android.app.job.*;
import android.content.*;
import android.util.Log;

/**
 * A light watchdog: every 15 minutes (JobScheduler's shortest period, persisted across reboots) Android runs this in Ride
 * Together's process, starting the process if it's gone (RideApp then registers the wake watcher). If RideService isn't
 * running, it starts it again in the foreground. Android 10 allows that from a job. Nothing here opens a screen.
 */
public final class Watchdog extends JobService {
    static final int JOB_ID=4101;
    static final long PERIOD_MS=15*60000L;
    private static final String TAG="RideKeeper";

    /** Scheduled once (main process start); an existing schedule is kept so the period isn't reset at every start. */
    static void schedule(Context c){
        try{
            JobScheduler js=(JobScheduler)c.getSystemService(Context.JOB_SCHEDULER_SERVICE);
            if(js==null || js.getPendingJob(JOB_ID)!=null)return;
            int r=js.schedule(new JobInfo.Builder(JOB_ID,new ComponentName(c,Watchdog.class)).setPeriodic(PERIOD_MS).setPersisted(true).build());
            Log.i(TAG,r==JobScheduler.RESULT_SUCCESS?"Watchdog scheduled every 15 min":"Watchdog couldn't be scheduled");
        }catch(RuntimeException e){Log.w(TAG,"Watchdog couldn't be scheduled",e);}
    }
    @Override public boolean onStartJob(JobParameters p){
        boolean running=RideService.running!=null;
        Log.i(TAG,"Watchdog: "+(running?"Ride Together is running":"the ride service wasn't running; starting it"));
        if(!running)RideService.keep(getApplicationContext(),"watchdog");
        return false;
    }
    @Override public boolean onStopJob(JobParameters p){return false;}
}
