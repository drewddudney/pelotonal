package app.homegym.bike;

import android.app.PendingIntent;
import android.content.*;
import android.content.pm.PackageInstaller;
import android.os.*;
import android.util.Log;
import java.io.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Installs the update the Mac sent (UpdateLink), only after a tap on the bike and never while a ride is active or unfinished.
 * The APK is copied into a PackageInstaller session (MODE_FULL_INSTALL) and committed with a PendingIntent back to this receiver
 * (not exported), which opens Android's own confirmation on STATUS_PENDING_USER_ACTION and records how it ended. Replacing this
 * app ends its process, so a success may only be seen when the new version starts (UpdateLink.reconcile). It starts only with
 * room for Android's own check (UpdateRules.installRoom), else the update waits for another tap. The sent APK is deleted as soon
 * as the session holds its copy, and the update counts as done or failed by the result: a failed or cancelled one is sent
 * again from the Mac.
 */
public final class UpdateInstall extends BroadcastReceiver {
    private static final String TAG="UpdateInstall",ACTION="app.homegym.bike.action.UPDATE_RESULT";
    private static final ExecutorService worker=Executors.newSingleThreadExecutor();
    private static volatile boolean busy;private static volatile long busySince;private static volatile int session=-1;
    /**
     * Sessions this process abandoned itself, such as an earlier tap's left waiting for Android's confirmation. Abandoning one
     * sends its own "aborted" result, which is old news: taken for the new install's result, it once deleted the APK the new
     * install was about to read ("Couldn't start the install … ENOENT").
     */
    private static final java.util.Set<Integer> replaced=java.util.Collections.synchronizedSet(new java.util.HashSet<>());
    /**
     * A session is being written or waits for Android's confirmation: no new upload replaces its APK meanwhile. A confirmation
     * left unanswered for 10 minutes stops counting (the next Install starts over).
     */
    static boolean busy(){return busy && SystemClock.elapsedRealtime()-busySince<10*60_000L;}

    /** Main thread: starts installing the ready update. Null once it's on its way; otherwise why not, in words for the screen. */
    static String start(Context context){
        Context c=context.getApplicationContext();
        if(busy())return "The update is already on its way";
        if(UpdateLink.riding(c))return "The update installs after your ride";
        UpdateLink.Ready ready=UpdateLink.ready(c);
        if(ready==null)return "No update is waiting. Send it again from the Mac.";
        if(!c.getPackageManager().canRequestPackageInstalls())return "Allow installs from Pelotonal first";
        File apk=UpdateLink.readyFile(c);
        if(!apk.isFile())return "The update is gone. Send it again from the Mac.";
        busy=true;busySince=SystemClock.elapsedRealtime();UpdateLink.installing(c,ready.code);
        abandon(c,session);session=-1; // one left waiting from an earlier tap
        Log.i(TAG,"Installing "+ready.name+" ("+ready.code+")");
        boolean gameOpen=BuildFlags.EXTRAS.openGame()!=null;
        worker.execute(()->{
            PackageInstaller installer=c.getPackageManager().getPackageInstaller();int id=-1;
            // Android would refuse the install for space only after copying it and unpacking its libraries, and a failed install
            // deletes the update (UpdateRules.installRoom). Short of room, make it from what this update can't use anyway: the
            // caches, then a game's saved race (tied to this APK, so an update never resumes it). Still short, the update
            // waits for another tap instead.
            long need=UpdateRules.installRoom(apk.length(),UpdateLink.nativeBytes(apk));
            if(UpdateLink.room(c)<need)UpdateLink.clearCaches(c);
            if(UpdateLink.room(c)<need && !gameOpen && UpdateLink.removeTree(new File(c.getFilesDir(),"ride-suspend")))Log.i(TAG,"Dropped the saved race for room (the update couldn't resume it)");
            long room=UpdateLink.room(c);
            if(room<need){
                String why=UpdateRules.shortOfRoom(need,room,"then tap Install again");
                new Handler(Looper.getMainLooper()).post(()->{busy=false;UpdateLink.installHeld(c,why);});
                return;
            }
            try{
                PackageInstaller.SessionParams params=new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL);
                params.setAppPackageName(c.getPackageName());params.setSize(apk.length());
                id=installer.createSession(params);session=id;
                try(PackageInstaller.Session s=installer.openSession(id)){
                    try(InputStream in=new FileInputStream(apk);OutputStream out=s.openWrite("base.apk",0,apk.length())){
                        byte[] b=new byte[1<<16];int n;while((n=in.read(b))>0)out.write(b,0,n);
                        s.fsync(out);
                    }
                    // The session holds its own copy now: the APK goes before Android checks for space (it would after the
                    // install anyway), so the update needs room for one copy, not two.
                    if(!apk.delete())Log.w(TAG,"Couldn't delete the sent APK");
                    Intent result=new Intent(c,UpdateInstall.class).setAction(ACTION).putExtra("code",ready.code);
                    // Android fills in the result, so the PendingIntent must be mutable (the default for this app's target, 29).
                    int flags=PendingIntent.FLAG_UPDATE_CURRENT|(Build.VERSION.SDK_INT>=31?PendingIntent.FLAG_MUTABLE:0);
                    s.commit(PendingIntent.getBroadcast(c,id,result,flags).getIntentSender());
                }
                Log.i(TAG,"Session "+id+" committed; waiting for Android");
            }catch(IOException|RuntimeException e){
                Log.w(TAG,"Couldn't start the install",e);
                if(id>=0)try{installer.abandonSession(id);}catch(RuntimeException ignored){}
                String why="Couldn’t start the install"+(e.getMessage()==null?"":": "+e.getMessage());
                new Handler(Looper.getMainLooper()).post(()->finished(c,false,why));
            }
        });
        return null;
    }
    @Override public void onReceive(Context context,Intent i){
        Context c=context.getApplicationContext();
        int status=i.getIntExtra(PackageInstaller.EXTRA_STATUS,PackageInstaller.STATUS_FAILURE);
        int from=i.getIntExtra(PackageInstaller.EXTRA_SESSION_ID,-1);
        if(from>=0 && replaced.contains(from)){Log.i(TAG,"Ignoring session "+from+"'s result (status "+status+"): it was abandoned on purpose");return;}
        if(status==PackageInstaller.STATUS_PENDING_USER_ACTION){
            Intent confirm=i.getParcelableExtra(Intent.EXTRA_INTENT);
            int session=i.getIntExtra(PackageInstaller.EXTRA_SESSION_ID,-1);
            if(UpdateLink.riding(c)){ // a ride began in the second the session took: never install mid-ride
                abandon(c,session);finished(c,false,"A ride started, so the install stopped. Send the update again from the Mac after the ride.");return;
            }
            if(confirm==null){abandon(c,session);finished(c,false,"Android didn’t offer its install screen. Send the update again from the Mac.");return;}
            try{c.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));Log.i(TAG,"Asking to confirm the update");}
            catch(RuntimeException e){Log.w(TAG,"Couldn't open the confirmation",e);abandon(c,session);finished(c,false,"Android’s install screen didn’t open. Send the update again from the Mac.");}
            return;
        }
        String message=i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE);
        Log.i(TAG,"Install finished: status "+status+(message==null?"":" ("+message+")"));
        finished(c,status==PackageInstaller.STATUS_SUCCESS,describe(status,message));
        // This arrives in the new version's process: Ride Together comes back in front, as the Home sheet promised (as the
        // bike's home app it would anyway; the shell hands over to the home copy).
        if(status==PackageInstaller.STATUS_SUCCESS)try{c.startActivity(new Intent(c,MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));}
        catch(RuntimeException e){Log.i(TAG,"Not reopened after the update: "+e.getClass().getSimpleName());}
    }
    private static void abandon(Context c,int session){
        if(session<0)return;
        replaced.add(session);
        try{c.getPackageManager().getPackageInstaller().abandonSession(session);}catch(RuntimeException ignored){}
    }
    private static void finished(Context c,boolean ok,String why){busy=false;UpdateLink.installFinished(c,ok,ok?null:why);}
    /** The outcome in words for the Apps sheet. */
    static String describe(int status,String message){
        String detail=message==null || message.isEmpty()?"":" ("+message+")";
        switch(status){
            case PackageInstaller.STATUS_SUCCESS:return "Installed";
            case PackageInstaller.STATUS_FAILURE_ABORTED:return "The install was cancelled. Send the update again from the Mac to try once more.";
            case PackageInstaller.STATUS_FAILURE_STORAGE:return "Not enough space on the bike to install. Free some space, then send the update again"+detail;
            case PackageInstaller.STATUS_FAILURE_BLOCKED:return "Android blocked the install"+detail;
            case PackageInstaller.STATUS_FAILURE_CONFLICT:return "Android refused the update: it conflicts with the installed app"+detail;
            case PackageInstaller.STATUS_FAILURE_INCOMPATIBLE:return "Android says the update doesn’t fit this bike"+detail;
            case PackageInstaller.STATUS_FAILURE_INVALID:return "Android says the APK is damaged or invalid"+detail;
            default:return "The install didn’t finish. Send the update again from the Mac"+detail;
        }
    }
}
