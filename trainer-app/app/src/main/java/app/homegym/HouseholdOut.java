package app.homegym;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.SystemClock;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/** Rule zero: nothing goes to the motor while another training app is switched on. Two apps would undo each other's weight. */
final class HouseholdOut {
    static final String MAKER="com.tonal.apps.machineclient2.beta";
    /** Other builds of this app are called like this. Each is another app for Android, with a hold on the motor of its own. */
    static final String FAMILY="app.homegym.";
    /** The maker's own app, and whatever the permit adds. */
    static final String[] OTHERS=others();
    static final String ON="Another training app is switched on",UNKNOWN="Other training apps could not be checked";
    /** The names change only when somebody installs something, and the whole list takes Android a while. */
    static final int LIST_MS=10000;

    /** What Android says about the apps here. What it cannot say is a RuntimeException. */
    interface Apps {
        /** False also when it is not there. */
        boolean on(String app);
        /** All that are installed, switched off or not. */
        List<String> installed();
    }
    /** The family without us, null = Android did not say. */
    private static final class Family {
        final List<String> apps;
        final long ms;
        Family(List<String> apps,long ms){this.apps=apps;this.ms=ms;}
    }
    private static final Executor BESIDE=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"apps");t.setDaemon(true);return t;});
    private static final AtomicBoolean asking=new AtomicBoolean();
    private static volatile Family known;
    private HouseholdOut(){}

    private static String[] others() {
        String[] mine=Permit.here().others,all=java.util.Arrays.copyOf(mine,mine.length+1);
        all[all.length-1]=MAKER;
        return all;
    }
    /** "" when every other app is absent or disabled, else the reason in plain words. Asks Android: never on a hurried thread. */
    static String blocker(Context c) {
        PackageManager pm=c.getPackageManager();
        return blocker(new Apps() {
            @Override public boolean on(String app) {
                try{return pm.getApplicationInfo(app,0).enabled;}
                catch(PackageManager.NameNotFoundException absent){return false;}
            }
            @SuppressLint("QueryPermissionsNeeded") @Override public List<String> installed() {      // Android 6 names them all
                List<String> all=new ArrayList<>();
                for(ApplicationInfo a:pm.getInstalledApplications(0))all.add(a.packageName);
                return all;
            }
        },c.getPackageName(),OTHERS,SystemClock.elapsedRealtime(),BESIDE);
    }
    static String blocker(Apps apps,String me,String[] others,long now,Executor beside) {
        Family f=known;
        // The first time, and as long as Android does not say, nobody goes on without the answer. After that the list is renewed beside the work.
        if(f==null || f.apps==null)known=f=new Family(family(apps,me),now);
        else if(now-f.ms>=LIST_MS && asking.compareAndSet(false,true))beside.execute(()->{
            try{known=new Family(family(apps,me),now);}
            finally{asking.set(false);}
        });
        try {
            for(String other:others)if(apps.on(other))return ON;
            if(f.apps==null)return UNKNOWN;
            for(String other:f.apps)if(apps.on(other))return ON;
            return "";
        } catch(RuntimeException unknown){return UNKNOWN;}
    }
    /** We are installed ourselves, so a list without us is not the list. */
    private static List<String> family(Apps apps,String me) {
        try {
            List<String> all=apps.installed(),found=new ArrayList<>();
            if(all==null || !all.contains(me))return null;
            for(String app:all)if(app.startsWith(FAMILY) && !app.equals(me))found.add(app);
            return found;
        } catch(RuntimeException unknown){return null;}
    }
    /** For tests: as in a process that has just begun. */
    static void forget(){known=null;}
}
