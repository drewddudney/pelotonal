package app.homegym.bike;

import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/** The upper bank controls the current ride, the lower bank the device. Recording continues underneath. */
final class ControlCenter {
    private ControlCenter(){}

    private static final class Tile {
        final LinearLayout view;
        final TextView title,detail;
        final FrameLayout corner;
        Tile(Ui u,int icon){
            view=u.column();
            view.setPadding(u.m(28),u.m(18),u.m(28),u.m(16));
            LinearLayout top=u.row();
            top.addView(u.glyph(icon,TEXT,42));
            top.addView(u.fill());
            corner=new FrameLayout(u.context);
            top.addView(corner,Ui.wrap());
            view.addView(top,new LinearLayout.LayoutParams(-1,u.m(54)));
            view.addView(u.space(21));
            title=Studio.lines(u,"",27,TEXT,SEMIBOLD,1,21);
            view.addView(title,new LinearLayout.LayoutParams(-1,u.m(36)));
            view.addView(u.space(9));
            detail=u.text("",sp(21),TERTIARY,REGULAR);
            view.addView(detail);
        }
        void set(String t,String d,int color){
            MainActivity.setText(title,t);
            MainActivity.setText(detail,d);
            int tint=color==WARN || color==GOOD?color:TERTIARY;
            if(detail.getCurrentTextColor()!=tint)detail.setTextColor(tint);
        }
        void corner(View v){corner.removeAllViews();if(v!=null)corner.addView(v);}
    }

    private static View group(Ui u,Tile... controls){
        LinearLayout row=u.row();
        row.setGravity(Gravity.TOP);
        for(Tile control:controls){
            if(row.getChildCount()!=0)row.addView(u.rule());
            row.addView(control.view,new LinearLayout.LayoutParams(0,-1,1));
        }
        return row;
    }

    static Ui.Sheet show(MainActivity a){
        if(a.rideService==null){a.notice("Ride service is starting…");return null;}
        Ui u=a.u;Ui.Sheet s=u.panel(Gravity.TOP,.94f);
        LinearLayout page=u.column();page.setPadding(u.m(72),u.m(48),u.m(72),u.m(8));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        TextView vol=u.button("Volume",R.drawable.ic_volume,Style.GHOST,()->s.close(()->MixerSheet.show(a,u,MixerSheet.local(a),null)));
        vol.setContentDescription("Volume mixer");
        LinearLayout end=u.row();
        Setup setup=homeReady(a)?null:new Setup(a);
        if(setup!=null){
            setup.view.setVisibility(View.GONE);
            TextView configure=u.button("Home setup",0,Style.GHOST,()->{
                setup.view.setVisibility(setup.view.getVisibility()==View.VISIBLE?View.GONE:View.VISIBLE);
            });
            end.addView(configure);
        }
        end.addView(vol);end.addView(u.space(8));
        end.addView(u.iconButton(R.drawable.ic_expand_less,"Close",56,OUTLINE,SECONDARY,()->s.close(null)));
        LinearLayout header=u.row();
        header.addView(Studio.headline(u,"Control Center",46),Ui.weight(1));
        header.addView(end,Ui.wrap());
        page.addView(header);
        if(setup!=null)page.addView(setup.view,new LinearLayout.LayoutParams(-1,-2));
        page.addView(u.space(38));
        Tile bike=new Tile(u,R.drawable.ic_cadence),watch=new Tile(u,R.drawable.ic_watch),
                heart=new Tile(u,R.drawable.ic_heart),auto=new Tile(u,R.drawable.ic_bike),
                minimum=new Tile(u,R.drawable.ic_tv),wake=new Tile(u,R.drawable.ic_wake),
                home=new Tile(u,R.drawable.ic_home),apps=new Tile(u,R.drawable.ic_apps),
                storage=new Tile(u,R.drawable.ic_storage);
        Tile history=new Tile(u,R.drawable.ic_history);
        LinearLayout cols=u.column();
        cols.addView(group(u,bike,watch,heart,auto,minimum));
        cols.addView(u.space(24));
        cols.addView(u.divider());
        cols.addView(u.space(24));
        cols.addView(group(u,history,wake,home,apps,storage));
        page.addView(cols);
        TextView version=u.caption(versionLine(a));version.setTextColor(IDLE);version.setPadding(0,u.m(24),0,u.m(8));
        page.addView(version);
        int others=BikeHome.apps(a).size(); // once per opening; the package list doesn't change under the panel
        wake.view.setContentDescription("Wake setting");u.tappable(wake.view,12,()->{a.house.setWakeOpen(!a.house.wakeOpen());a.refreshShell();});
        home.view.setContentDescription("Home app");u.tappable(home.view,12,()->open(a,BikeHome.homeSettings(a)));
        apps.view.setContentDescription("Other apps");u.tappable(apps.view,12,()->s.close(()->a.show(MainActivity.Screen.APPS)));
        storage.view.setContentDescription("Bike storage");u.tappable(storage.view,12,()->s.close(()->StorageSheet.show(a)));storage.corner(u.glyph(R.drawable.ic_chevron,IDLE,20));
        history.view.setContentDescription("Ride history");
        u.tappable(history.view,12,()->s.close(()->a.show(MainActivity.Screen.HISTORY)));
        history.corner(u.glyph(R.drawable.ic_chevron,IDLE,20));
        home.corner(u.glyph(R.drawable.ic_chevron,IDLE,20));apps.corner(u.glyph(R.drawable.ic_chevron,IDLE,20));minimum.corner(u.glyph(R.drawable.ic_chevron,IDLE,20));

        // Taps: the watch broadcast and auto-start toggle in place; heart rate and the minimum open their own sheets.
        watch.view.setContentDescription("Watch link");u.tappable(watch.view,12,a::toggleWatch);
        auto.view.setContentDescription("Auto-start setting");u.tappable(auto.view,12,()->{a.house.setAutoStart(!a.house.autoStart());a.refreshShell();});
        heart.view.setContentDescription("Heart rate settings");u.tappable(heart.view,12,()->s.close(a::heartSettings));
        // The bike row: Auto resistance's settings (there's no resistance strip on screen; the chip shows only while Auto is on).
        bike.view.setContentDescription("Bike and Auto resistance");u.tappable(bike.view,12,()->s.close(()->{RideService r=a.rideService;if(r!=null)ResistanceControl.show(a,u,r);}));
        minimum.view.setContentDescription("Watch minimum");u.tappable(minimum.view,12,()->s.close(()->WatchScreen.minimum(a)));
        Runnable refresh=()->{
            RideService r=a.rideService;if(r==null)return;
            boolean fresh=a.latest!=null && a.latest.fresh();
            String sensorState=r.simulatedReadings?"Simulated readings":fresh?"Bike connected":a.bikeWords(false);
            bike.set("Auto resistance",sensorState,a.bikeColor(fresh));
            if(fresh && !r.simulatedReadings)bike.corner(u.rowValue(String.format(Locale.US,"%d rpm · %d",a.latest.cadence,a.latest.resistance)));
            else bike.corner(u.glyph(R.drawable.ic_chevron,IDLE,20));

            boolean on=r.watchEnabled(),wanted=a.house.watchLink();
            boolean assigned=Household.profiles().slot(a.rider)>=0;
            String watchDetail=!wanted?"Off":!assigned?"No Watch assigned":
                !WatchLink.bluetoothOn(a)?"Bluetooth is off":r.watchProblem || on?r.watchStatus:"Connecting…";
            watch.set("Watch link",watchDetail,!wanted || !assigned?IDLE:on?GOOD:WARN);
            swap(u,watch,wanted);

            boolean heard=r.heartFresh();
            String strap=a.house.strapName(a.rider);
            String source=heard?r.heart.source:!r.heartStatus.isEmpty()?r.heartStatus:!strap.isEmpty()?strap:"No reading";
            heart.set(heard?String.format(Locale.US,"Heart rate · %.0f bpm",r.heart.bpm):"Heart rate",source,heard?GOOD:IDLE);
            if(heart.corner.getChildCount()==0 && strap.isEmpty())heart.corner(u.quietLink("Find a strap",()->s.close(a::findStrap)));
            else if(!strap.isEmpty())heart.corner(u.glyph(R.drawable.ic_chevron,IDLE,20));

            boolean as=a.house.autoStart();
            auto.set("Auto-start","When you pedal",as?GOOD:IDLE);
            swap(u,auto,as);
            WatchGate gate=a.watchRule(a.rider);
            int delay=a.house.watchDelay(a.rider);
            minimum.set("Video auto-pause",gate.off()?"Off":gate.requirement()+(delay>0?" · "+delay+" s delay":""),gate.off()?IDLE:TEXT);

            history.set("Ride history","On this bike",IDLE);
            boolean allowed=BikeHome.canComeBack(a),ours=BikeHome.isDefault(a),wakes=a.house.wakeOpen();
            if(setup!=null)setup.set(allowed,ours);
            wake.set("Open on wake",wakes && !allowed?"Finish Home setup":wakes?"On":"Off",!wakes?IDLE:allowed?GOOD:WARN);
            swap(u,wake,wakes);
            String label=BikeHome.defaultLabel(a);
            home.set("Home app",ours?appName(a):label==null?"Ask every time":label,ours?GOOD:IDLE);
            apps.set("Apps",others+" installed",IDLE);
            long available=StorageSheet.free(a);
            storage.set("Bike storage",StorageSheet.bytes(available)+" free",available<750L*1024*1024?WARN:IDLE);
        };
        refresh.run();
        Handler h=new Handler(Looper.getMainLooper());Runnable[] tick={null};
        tick[0]=()->{if(!s.dialog.isShowing())return;refresh.run();h.postDelayed(tick[0],1000);};h.postDelayed(tick[0],1000);
        a.controlRefresh=refresh;s.dialog.setOnDismissListener(d->{if(a.controlRefresh==refresh)a.controlRefresh=null;});
        s.show();
        if(setup!=null)u.enter(setup.view,20);
        u.enter(cols,60);
        return s;
    }
    private static String versionLine(MainActivity a){
        String v="";try{v=a.getPackageManager().getPackageInfo(a.getPackageName(),0).versionName;}catch(android.content.pm.PackageManager.NameNotFoundException ignored){}
        return appName(a)+" "+v;
    }
    private static String appName(MainActivity a){return a.getString(R.string.app_name);}
    private static boolean homeReady(MainActivity a){return BikeHome.canComeBack(a) && BikeHome.isDefault(a);}
    /** Android's own settings pages open over the panel, which stays put so each step ticks off on the way back. */
    private static void open(MainActivity a,android.content.Intent i){if(!BikeHome.open(a,i))a.notice("That setting isn’t available on this bike");}

    /** The one-time setup: two Android settings, each ticked as soon as it's done. Plain rows under a heading. */
    private static final class Setup {
        final LinearLayout view;final TextView title;final Step overlay,home;
        Setup(MainActivity a){
            Ui u=a.u;view=u.column();
            title=u.text("",sp(24),TEXT,SEMIBOLD);view.addView(title);view.addView(u.space(8));
            overlay=new Step(u,1,"Allow “Display over other apps”","Required to open on wake.",
                "Open setting","Allow display over other apps",()->open(a,BikeHome.overlaySettings(a)));
            home=new Step(u,2,"Make "+appName(a)+" the home app","Select it in Android settings. Choose the bike’s own home app there to go back.",
                "Choose home app","Make "+appName(a)+" the home app",()->open(a,BikeHome.homeSettings(a)));
            u.rows(view,overlay.view,home.view);view.addView(u.divider());
        }
        void set(boolean overlayDone,boolean homeDone){
            boolean all=overlayDone && homeDone;
            MainActivity.setText(title,all?"Home setup complete":"Home setup");
            overlay.set(overlayDone);home.set(homeDone);
        }
    }
    /** A numbered step: its number, words, and an action that turns into "Done" with a green dot once Android says it's done. */
    private static final class Step {
        final LinearLayout view;final TextView number;final FrameLayout action;final View button,done;final String what;
        private Boolean shown;
        Step(Ui u,int n,String title,String detail,String label,String what,Runnable go){
            this.what=what;view=u.row();view.setPadding(0,u.m(18),0,u.m(18));
            number=u.number(Integer.toString(n),N_SMALL);number.setTextColor(TERTIARY);view.addView(number,new LinearLayout.LayoutParams(u.m(44),-2));
            LinearLayout words=u.column();words.addView(u.text(title,sp(24),TEXT,MEDIUM));words.addView(u.space(6));
            TextView d=u.caption(detail);words.addView(d);view.addView(words,new LinearLayout.LayoutParams(0,-2,1));view.addView(u.space(24));
            action=new FrameLayout(u.context);view.addView(action,Ui.wrap());
            TextView b=u.button(label,0,Style.PRIMARY,go);b.setContentDescription(label);button=b;
            done=u.badge("Done",GOOD,0);
        }
        void set(boolean ok){
            if(Boolean.valueOf(ok).equals(shown))return;boolean flipped=shown!=null;shown=ok;
            action.removeAllViews();action.addView(ok?done:button);
            number.setTextColor(ok?GOOD:TERTIARY);
            view.setContentDescription(what+", "+(ok?"done":"to do"));
            if(ok && flipped)Ui.pop(done);
        }
    }
    /** Swaps a tile's toggle when its state changed (a new view, so the knob jumps cleanly). */
    private static void swap(Ui u,Tile t,boolean on){
        View old=t.corner.getChildCount()>0?t.corner.getChildAt(0):null;
        if(old!=null && Boolean.valueOf(on).equals(old.getTag()))return;
        View sw=u.toggle(on);sw.setTag(on);t.corner(sw);if(old!=null)Ui.pop(sw);
    }

}
