package app.homegym.bike;

import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import static app.homegym.bike.Ui.*;

/**
 * Updates from the Mac, on the bike (UpdateLink is the listener): the sheet behind Apps → Updates (pair a Mac, forget it, install
 * a waiting update) and Home's "Pelotonal <version> Is Ready" sheet. An update installs only after a tap, never while a
 * ride is active or unfinished, through Android's own confirmation; the first time, Android asks to allow installs from
 * Pelotonal. Home asks once per update; "Later" waits for the bike's next wake. Main thread only.
 */
final class UpdateSheet {
    private UpdateSheet(){}
    private static final String TAG="UpdateSheet",ALLOW_PENDING="install-after-allow";
    private static final Handler main=new Handler(Looper.getMainLooper());
    /** A sheet offering Install right now. {@code settled}: closing it isn't "Later". */
    private static final class Offer {final Ui.Sheet sheet;boolean settled;Offer(Ui.Sheet s,boolean settled){sheet=s;this.settled=settled;}}
    private static Offer offering;
    private static String shownResult;

    /** How it stands with updates: not paired, paired and since when, or one that waits. The Apps page is built again when it changes. */
    static String detail(MainActivity a){
        UpdateLink.Ready r=UpdateLink.ready(a);
        if(r!=null)return "Update "+r.name+" ready"+(riding(a)?" · installs after your ride":" · tap to install");
        if(!UpdateLink.paired(a))return "Not paired · new versions can come straight from the Mac, no cable";
        long last=UpdateLink.lastUpdateAt(a);
        return "Paired · "+(last>0?"last update "+Ui.ago(last):"no updates yet");
    }
    private static boolean riding(MainActivity a){return a.riding() || UpdateLink.riding(a);}

    /** Apps → Updates: the version on this bike, the one that waits, and the Mac they come from. */
    static void show(MainActivity a){
        Ui u=a.u;boolean paired=UpdateLink.paired(a);UpdateLink.Ready ready=UpdateLink.ready(a);long last=UpdateLink.lastUpdateAt(a);
        String own="";try{own=a.getPackageManager().getPackageInfo(a.getPackageName(),0).versionName;}catch(android.content.pm.PackageManager.NameNotFoundException ignored){}
        Ui.Sheet s=u.sheet(ready!=null?"Pelotonal "+ready.name+" Is Ready":"Pelotonal "+own,ready!=null?(riding(a)?"It installs after your ride":"This bike has "+own+". Your rides and sign-ins stay."):last>0?"Updated "+Ui.ago(last):"New versions come from your Mac over this Wi-Fi, without a cable");
        ImageView mark=u.glyph(R.drawable.ic_logo,ready!=null?readable(u.accent(),SURFACE):TEXT,132);LinearLayout page=(LinearLayout)s.body.getParent();
        LinearLayout.LayoutParams mp=Ui.lp(u.m(132),u.m(132));mp.gravity=android.view.Gravity.CENTER_HORIZONTAL;mp.bottomMargin=u.m(22);page.addView(mark,0,mp);
        String at=UpdateLink.address(),result=UpdateLink.lastResult(a);
        s.body.addView(u.space(26));
        s.body.addView(u.listRow(paired?UpdateLink.macName(a):"Your Mac",paired?"Paired since "+Ui.date(UpdateLink.pairedAt(a),"MMM d"):"Not paired yet",u.rowButton(paired?"Pair Another":"Pair a Mac",()->s.close(()->pair(a))),null));
        s.body.addView(u.divider());
        s.body.addView(u.listRow("This bike",at.isEmpty()?UpdateLink.status:"Waiting for the Mac on "+at,at.isEmpty()?null:u.glyph(R.drawable.ic_check,GOOD,30),null));
        if(!result.isEmpty()){s.body.addView(u.divider());s.body.addView(u.listRow("Last install",result,null,null));}
        if(paired)s.leading("Forget Mac",Style.DANGER,()->forget(a));
        boolean installable=ready!=null && !riding(a);
        if(installable)s.action("Later",Style.SECONDARY,null,true).action("Install",Style.PRIMARY,()->install(a),true);else s.action("Done",Style.PRIMARY,null,true);
        if(installable)track(s,true);
        s.show(600);
    }
    private static void forget(MainActivity a){
        a.u.sheet("Forget "+UpdateLink.macName(a)+"?","It won’t be able to send updates, read the log or see the screen until you pair it again.")
            .action("Cancel",Style.SECONDARY,null,true).action("Forget",Style.DANGER,()->{UpdateLink.forget(a);a.notice("Mac forgotten");},true).show();
    }

    /** "Pair a Mac": an 8-digit code for five minutes, used once. It closes itself when the Mac pairs or the code runs out. */
    static void pair(MainActivity a){
        Ui u=a.u;boolean replacing=UpdateLink.paired(a);long before=UpdateLink.pairedAt(a);
        UpdateLink.openPairing();
        Ui.Sheet s=u.sheet("Pair a Mac","On a Mac on this Wi-Fi, in the ride-together folder,\nrun the line under the code."
            +(replacing?" Pairing replaces "+UpdateLink.macName(a)+".":""));
        TextView code=u.number("",sp(120)),command=u.text("",sp(26),TEXT,MEDIUM),note=u.text("",sp(23),TERTIARY,MEDIUM);command.setTextIsSelectable(false);
        for(TextView t:new TextView[]{code,command,note})t.setGravity(android.view.Gravity.CENTER_HORIZONTAL);
        LinearLayout.LayoutParams cp=Ui.tight(code,.1f,Ui.lp(-1,-2));cp.topMargin+=u.m(34);s.body.addView(code,cp);s.body.addView(u.space(22));s.body.addView(command,Ui.lp(-1,-2));
        s.body.addView(u.space(12));s.body.addView(note,Ui.lp(-1,-2));
        Runnable[] tick={null};
        tick[0]=()->{
            if(!s.dialog.isShowing())return;
            if(UpdateLink.paired(a) && UpdateLink.pairedAt(a)!=before){s.dialog.dismiss();a.notice("Paired with "+UpdateLink.macName(a));return;}
            if(!UpdateLink.pairingOpen()){s.dialog.dismiss();a.notice("The pairing code ran out. Tap Pair a Mac for a new one.");return;}
            String c=UpdateLink.pairingCode();
            if(c==null){
                code.setTextColor(IDLE);MainActivity.setText(code,"———— ————");MainActivity.setText(command,"");
                MainActivity.setText(note,"Too many wrong codes. A new code shows here in "+PhonePairing.waitWords(UpdateLink.pairingLockLeft())+".");
            }else{
                code.setTextColor(TEXT);MainActivity.setText(code,UpdateRules.spaced(c));
                MainActivity.setText(command,"bike/tools/bike-link.py pair "+c);
                MainActivity.setText(note,"Works once · "+Ui.clock(UpdateLink.pairingLeft())+" left"+(UpdateLink.listening()?"":" · "+UpdateLink.status));
            }
            main.postDelayed(tick[0],1000);
        };
        s.dialog.setOnDismissListener(d->{main.removeCallbacks(tick[0]);UpdateLink.closePairing();});
        s.action("Cancel",Style.SECONDARY,null,true);
        s.show(660);tick[0].run();
    }

    /**
     * Home asks once per update, when nobody is riding and nothing else is in the way (the rider picker, another sheet).
     * Later (or closing the sheet) waits for the bike's next wake.
     */
    static void offer(MainActivity a){
        main.removeCallbacks(askAgain);
        if(offering!=null || !a.inFront() || a.screen!=MainActivity.Screen.HOME || a.pickerUp() || riding(a))return;
        UpdateLink.Ready r=UpdateLink.ready(a);
        if(r==null || UpdateLink.snoozed(a,r.code) || UpdateInstall.busy() || UpdateLink.prefs(a).getBoolean(ALLOW_PENDING,false))return;
        if(!Ui.showingSheets().isEmpty()){main.postDelayed(askAgain,1500);return;} // once that sheet (the end-ride one, say) has gone
        Ui.Sheet s=a.u.sheet("Pelotonal "+r.name+" Is Ready","Android asks you to confirm, then Pelotonal starts again. Rides, settings and sign-ins stay.");
        Offer o=track(s,false);
        s.action("Later",Style.SECONDARY,null,true).action("Install",Style.PRIMARY,()->{o.settled=true;s.close(()->install(a));},false);
        s.dialog.setOnDismissListener(d->{if(offering==o)offering=null;if(!o.settled)UpdateLink.snooze(a,r.code);});
        Log.i(TAG,"Offering "+r.name);
        s.show(620);
    }
    private static final Runnable askAgain=()->{MainActivity a=MainActivity.shell;if(a!=null && !a.isFinishing())offer(a);};
    private static Offer track(Ui.Sheet s,boolean settled){
        Offer o=new Offer(s,settled);offering=o;
        if(settled)s.dialog.setOnDismissListener(d->{if(offering==o)offering=null;});
        return o;
    }
    /** A ride is active or unfinished: an open Install offer closes, and the update waits. */
    static void rideStarted(MainActivity a){
        Offer o=offering;if(o==null)return;
        offering=null;o.settled=true;
        try{o.sheet.dialog.dismiss();}catch(RuntimeException ignored){}
        a.notice("The update installs after your ride");
    }

    /** Install: refused mid-ride; the first time, Android's "allow installs" setting; then Android's own confirmation. */
    static void install(MainActivity a){
        if(riding(a)){a.notice("The update installs after your ride");return;}
        if(UpdateLink.ready(a)==null){a.notice("No update is waiting");return;}
        if(!a.getPackageManager().canRequestPackageInstalls()){allow(a);return;}
        String why=UpdateInstall.start(a);
        a.notice(why!=null?why:"Getting the update ready…");
    }
    private static void allow(MainActivity a){
        Ui.Sheet s=a.u.sheet("Allow Updates","Android asks once before Pelotonal may install its own updates. On the next screen, turn on “Allow from this source”, then come back. The update carries on by itself.");
        s.action("Not Now",Style.SECONDARY,null,true).action("Open Settings",Style.PRIMARY,()->{
            UpdateLink.prefs(a).edit().putBoolean(ALLOW_PENDING,true).apply();
            try{a.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,Uri.parse("package:"+a.getPackageName())));}
            catch(RuntimeException e){UpdateLink.prefs(a).edit().remove(ALLOW_PENDING).apply();a.notice("That setting isn’t available on this bike");}
        },true);
        track(s,true);s.show(620);
    }
    /** The shell is back in front (onResume): after the allow screen, the update carries on. */
    static void resumed(MainActivity a){
        SharedPreferences p=UpdateLink.prefs(a);if(!p.getBoolean(ALLOW_PENDING,false))return;
        p.edit().remove(ALLOW_PENDING).apply();
        if(a.getPackageManager().canRequestPackageInstalls())install(a);else a.notice("Installs from Pelotonal are still off");
    }
    /** Just updated from the Mac: says so once, when the shell is in front and "Who's riding?" isn't covering it. */
    static void welcome(MainActivity a){
        if(!a.inFront() || a.pickerUp())return;
        String updated=UpdateLink.takeJustUpdated(a);
        if(updated!=null)a.notice(updated.isEmpty()?"Pelotonal was updated":"Updated to Pelotonal "+updated);
    }
    /** UpdateLink changed (paired, an update arrived, an install ended): say how an install ended, and offer a new update. */
    static void changed(MainActivity a){
        String r=UpdateLink.lastResult(a);
        if(shownResult!=null && !r.isEmpty() && !r.equals(shownResult) && a.inFront())a.notice(r); // new this run, not an old one
        shownResult=r;
        offer(a);
    }
}
