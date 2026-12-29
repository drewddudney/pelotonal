package app.homegym.bike;

import android.app.ActivityManager;
import android.content.*;
import android.content.pm.*;
import android.graphics.drawable.Drawable;
import android.net.Uri;
import android.provider.Settings;
import java.util.*;

/**
 * Ride Together as the bike's home screen: whether it is, the two Android settings changed once (the Control Center's
 * setup card), the other apps on the bike (AppsScreen), and bringing Ride Together back to the front (WakeWatcher).
 */
final class BikeHome {
    private BikeHome(){}
    /** Marks a home intent that returns to Ride Together (the wake return): MainActivity keeps the screen it was on rather than going Home. */
    static final String WAKE="app.homegym.bike.wake";

    static Intent homeIntent(){return new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);}
    static boolean isHomeIntent(Intent i){return i!=null && Intent.ACTION_MAIN.equals(i.getAction()) && i.hasCategory(Intent.CATEGORY_HOME);}
    private static ActivityInfo defaultHome(Context c){
        ResolveInfo r=c.getPackageManager().resolveActivity(homeIntent(),PackageManager.MATCH_DEFAULT_ONLY);
        // No choice made yet: Android answers with its chooser ("android"), which is nobody's home screen.
        return r==null || r.activityInfo==null || "android".equals(r.activityInfo.packageName)?null:r.activityInfo;
    }
    /** The bike's chosen home app is Ride Together (being one of the choices isn't enough). */
    static boolean isDefault(Context c){ActivityInfo a=defaultHome(c);return a!=null && c.getPackageName().equals(a.packageName);}
    /** The chosen home app's name ("Lawnchair"), or null while Android would ask. */
    static String defaultLabel(Context c){ActivityInfo a=defaultHome(c);return a==null?null:a.loadLabel(c.getPackageManager()).toString();}
    /** Android 10 lets an app come back over another one only with "Display over other apps" (the background-start exemption). */
    static boolean canComeBack(Context c){return Settings.canDrawOverlays(c);}

    /** Step 1: Ride Together's own "Display over other apps" switch (the full list, or Settings, where a build lacks the page). */
    static Intent overlaySettings(Context c){
        return firstThatOpens(c,new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,Uri.parse("package:"+c.getPackageName())),new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION));
    }
    /** Step 2, and always the way back to Lawnchair or Peloton: Settings → Home app, or Settings itself. */
    static Intent homeSettings(Context c){return firstThatOpens(c,new Intent(Settings.ACTION_HOME_SETTINGS));}
    static Intent bikeSettings(){return new Intent(Settings.ACTION_SETTINGS);}
    private static Intent firstThatOpens(Context c,Intent... choices){
        for(Intent i:choices)if(i.resolveActivity(c.getPackageManager())!=null)return i;
        return bikeSettings();
    }
    /** Opens another app or a settings page in its own task. False if nothing on the bike can open it. */
    static boolean open(Context c,Intent i){
        try{c.startActivity(new Intent(i).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));return true;}catch(ActivityNotFoundException|SecurityException e){return false;}
    }

    /** Everything Other apps can open (HomeRules.apps): launcher apps and home screens, without Ride Together. */
    static List<HomeRules.App> apps(Context c){
        PackageManager pm=c.getPackageManager();
        return HomeRules.apps(entries(pm,new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)),entries(pm,homeIntent()),c.getPackageName());
    }
    private static List<HomeRules.App> entries(PackageManager pm,Intent i){
        ArrayList<HomeRules.App> out=new ArrayList<>();
        for(ResolveInfo r:pm.queryIntentActivities(i,0)){ActivityInfo a=r.activityInfo;CharSequence l=r.loadLabel(pm);out.add(new HomeRules.App(a.packageName,a.name,l==null?null:l.toString()));}
        return out;
    }
    static Drawable icon(Context c,HomeRules.App a){
        PackageManager pm=c.getPackageManager();
        try{return pm.getActivityIcon(new ComponentName(a.pkg,a.cls));}catch(PackageManager.NameNotFoundException e){return pm.getDefaultActivityIcon();}
    }
    /** As any launcher opens it. A home screen (Lawnchair) opens as a plain screen; Ride Together stays the home app. */
    static Intent launch(HomeRules.App a){
        return new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setComponent(new ComponentName(a.pkg,a.cls)).addFlags(Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
    }

    /**
     * Ride Together back in front after the bike wakes, as it was left: Watch mode or the class player if one was the last
     * screen in front (it waits in its own task), otherwise the shell (showShell). False only if Android refused outright.
     */
    static boolean bringBack(Context c){
        // Watch mode or the class player (their own task) as they were left; a video box stays where it is either way.
        android.app.Activity video=WakeWatcher.lastVideo();
        if(video!=null)try{((ActivityManager)c.getSystemService(Context.ACTIVITY_SERVICE)).moveTaskToFront(video.getTaskId(),0);return true;}catch(RuntimeException e){/* the shell, then */}
        return showShell(c);
    }
    /**
     * The shell (MainActivity) in front, on the screen it was left on. As the home app it comes the way the home button brings
     * it, Android's best-trodden way to the front; otherwise its own task returns exactly as it was left (Watch mode and all),
     * or it starts fresh if nothing's open. A background start Android drops silently isn't retried.
     */
    static boolean showShell(Context c){
        try{
            if(isDefault(c)){c.startActivity(homeIntent().putExtra(WAKE,true).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));return true;}
            MainActivity m=MainActivity.shell;
            if(m!=null && !m.isFinishing() && !m.isDestroyed()){((ActivityManager)c.getSystemService(Context.ACTIVITY_SERVICE)).moveTaskToFront(m.getTaskId(),0);return true;}
            Intent i=c.getPackageManager().getLaunchIntentForPackage(c.getPackageName());if(i==null)return false;
            c.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED));return true;
        }catch(RuntimeException e){return false;}
    }
}
