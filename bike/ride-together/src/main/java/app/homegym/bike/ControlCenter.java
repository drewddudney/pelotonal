package app.homegym.bike;

import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * Everything around the ride, from the round button at the top right: ten tiles, each a mark in a circle (in the rider's colour
 * while the thing is on), its name and what it is right now. A tap switches it, or opens its page. The ride goes on underneath.
 */
final class ControlCenter {
    private ControlCenter(){}

    /** One thing of the bike's: here upright on the panel, on the Apps page lying, its words beside the mark and larger ({@link #LYING} px high). */
    static final class Tile extends FrameLayout {
        static final int LYING=150;
        private final Ui u;private final ImageView mark;private final TextView detail;private final int icon,quiet;private int fill;
        Tile(Ui u,int icon,String name,String says,Runnable tap){this(u,icon,name,says,tap,24,106,142,false);}
        /** {@code x}: where its words start, beside the mark or whatever stands in its place ({@code icon} 0). */
        static Tile lying(Ui u,int icon,String name,float x,Runnable tap){return new Tile(u,icon,name,null,tap,x,40,80,true);}
        private Tile(Ui u,int icon,String name,String says,Runnable tap,float x,float first,float second,boolean lying){
            super(u.context);this.u=u;this.icon=icon;quiet=lying?RAISED:0xff3e3e41;setBackground(u.shape(lying?SURFACE:RAISED,R_TILE/1.5f));
            mark=new ImageView(u.context);mark.setScaleType(ImageView.ScaleType.CENTER);if(icon!=0)u.at(this,mark,lying?28:24,lying?43:24,64,64);
            TextView title=u.text(name,lying?sp(28):T_SUBHEAD,TEXT,SEMIBOLD);title.setSingleLine(true);title.setEllipsize(android.text.TextUtils.TruncateAt.END);u.at(this,title,x,first,-1,-2);
            detail=Ui.lines(u.text("",sp(lying?24:22),TERTIARY,MEDIUM),lying?1:2);u.at(this,detail,x,second,-1,-2);
            for(View v:new View[]{title,detail})((LayoutParams)v.getLayoutParams()).rightMargin=u.m(20);
            setContentDescription(says);u.tappable(this,R_TILE/1.5f,tap);
        }
        /** {@code trouble}: it's on but something is missing, which the words say in gold. */
        void set(String now,boolean on,boolean trouble){
            says(now,trouble?WARN:TERTIARY);
            int want=on && !trouble?u.accent():quiet;if(want==fill || icon==0)return;boolean flipped=fill!=0;fill=want;
            mark.setBackground(u.oval(want));mark.setImageDrawable(u.icon(icon,want==quiet?TEXT:ink(want)));if(flipped)Ui.pop(mark);
        }
        /** Its second line alone. */
        void says(String now,int color){MainActivity.setText(detail,now);if(detail.getCurrentTextColor()!=color)detail.setTextColor(color);}
    }
    /** Five places a row; one without a tile stays empty, so that the tiles stand in columns. */
    private static LinearLayout row(Ui u,Tile... tiles){
        LinearLayout r=u.row();for(int i=0;i<5;i++){if(i>0)r.addView(u.space(20));r.addView(i<tiles.length?tiles[i]:new Space(u.context),new LinearLayout.LayoutParams(0,u.m(212),1));}return r;
    }

    static Ui.Sheet show(MainActivity a){
        if(a.rideService==null){a.notice("Ride service is starting…");return null;}
        Ui u=a.u;Ui.Sheet s=u.panel(Gravity.TOP,1);s.panel.maxHeight=0; // no lower than the screen's own margins: with Home Setup open it needs nearly all of it
        LinearLayout page=u.column();page.setPadding(u.m(56),u.m(44),u.m(56),u.m(4));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        LinearLayout end=u.row();Setup setup=homeReady(a)?null:new Setup(a);
        if(setup!=null){
            setup.view.setVisibility(View.GONE);
            end.addView(u.button("Home Setup",0,Style.SECONDARY,()->setup.view.setVisibility(setup.view.getVisibility()==View.VISIBLE?View.GONE:View.VISIBLE)),Ui.lp(-2,u.m(84)));end.addView(u.space(16));
        }
        end.addView(u.iconButton(R.drawable.ic_volume,"Volume mixer",56,GLASS,TEXT,()->s.close(()->MixerSheet.show(a,u,MixerSheet.local(a),null))));end.addView(u.space(16));
        end.addView(u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->s.close(null)));
        page.addView(u.sheetHead("Control Center",null,end));page.addView(u.space(28));
        if(setup!=null)page.addView(setup.view,new LinearLayout.LayoutParams(-1,-2));

        boolean backup=Household.syncs(a.rider) && a.cloud.configured();
        HomeServer gym=HomeServer.get(a);
        Tile bike=new Tile(u,R.drawable.ic_bike,"Bike+","Bike and Auto resistance",()->s.close(()->{RideService r=a.rideService;if(r!=null)ResistanceControl.show(a,u,r);})),
            watch=new Tile(u,R.drawable.rt_ic_watch,"Apple Watch","Apple Watch link",a::toggleWatch),
            heart=new Tile(u,R.drawable.ic_heart,"Heart Rate","Heart rate settings",()->s.close(a::heartSettings)),
            auto=new Tile(u,R.drawable.ic_cadence,"Start When I Pedal","Auto-start setting",()->{a.house.setAutoStart(!a.house.autoStart());a.refreshShell();}),
            minimum=new Tile(u,R.drawable.ic_tv,"Auto-Pause","Auto-Pause for shows",()->s.close(()->WatchScreen.minimum(a))),
            cloud=backup?new Tile(u,R.drawable.rt_ic_cloud,"iCloud Backup","iCloud backup details",()->s.close(()->a.cloud.showStatus(u))):
                new Tile(u,R.drawable.ic_history,"Ride History","Ride history",()->s.close(()->a.show(MainActivity.Screen.HISTORY))),
            wake=new Tile(u,R.drawable.rt_ic_wake,"Open on Wake","Wake setting",()->{a.house.setWakeOpen(!a.house.wakeOpen());a.refreshShell();}),
            home=new Tile(u,R.drawable.ic_gym,"My Gym","My Gym",()->s.close(()->MyGymSheet.show(a))),
            storage=new Tile(u,R.drawable.rt_ic_storage,"Storage","Bike storage",()->s.close(()->StorageSheet.show(a))),
            race=RaceSheet.due()?new Tile(u,R.drawable.ic_trophy,"Race","Race between riders",()->s.close(()->RaceSheet.show(a))):null; // nobody races alone
        page.addView(row(u,bike,watch,heart,auto,minimum));page.addView(u.space(20));
        page.addView(race==null?row(u,cloud,wake,home,storage):row(u,cloud,wake,home,storage,race));
        // The version, quietly at the bottom. Long-press: the hidden Web diagnostics switch (WebCompat), off by default.
        TextView version=u.caption(versionLine(a));version.setTextColor(IDLE);version.setPadding(0,u.m(22),0,u.m(6));
        version.setOnLongClickListener(v->{boolean on=WebCompat.toggleDiagnostics(a);MainActivity.setText(version,versionLine(a));
            a.notice(on?"Web diagnostics on: DevTools over adb until you turn it off":"Web diagnostics off");return true;});
        page.addView(version);

        Runnable refresh=()->{
            RideService r=a.rideService;if(r==null)return;
            boolean fresh=a.latest!=null && a.latest.fresh(),qa=r.simulatedReadings && !RideService.quietQa;
            bike.set(qa?"QA readings":fresh?a.latest.cadence+" rpm · resistance "+a.latest.resistance:a.bikeWords(false),fresh,!fresh && a.bikeColor(false)==WARN);

            boolean on=r.watchEnabled(),wanted=a.house.watchLink(),assigned=Household.profiles().slot(a.rider)>=0,linked=r.watchProblem || on;
            watch.set(!wanted?"Off":!assigned?"No Watch assigned":!WatchLink.bluetoothOn(a)?"Bluetooth is off":linked?r.watchStatus:"Connecting…",wanted && on,wanted && assigned && !on);

            boolean heard=r.heartFresh();String strap=a.house.strapName(a.rider);
            heart.set(heard?String.format(Locale.US,"%.0f bpm · %s",r.heart.bpm,r.heart.source):!r.heartStatus.isEmpty()?r.heartStatus:!strap.isEmpty()?strap:"No reading",heard,false);

            boolean starts=a.house.autoStart();auto.set(starts?"On":"Off",starts,false);
            WatchGate gate=a.watchRule(a.rider);int grace=a.house.watchGrace(a.rider);
            minimum.set(gate.off()?"Off":"Below "+gate.requirement()+(grace>0?" for "+grace+" s":""),!gate.off(),false);

            boolean synced=a.cloud.state==CloudSync.State.SYNCED;cloud.set(backup?a.cloud.describe():gym.connected()?"Also in My Gym":"On this bike",synced && backup,backup && !synced);
            boolean allowed=BikeHome.canComeBack(a),ours=BikeHome.isDefault(a),wakes=a.house.wakeOpen();
            if(setup!=null)setup.set(allowed,ours || qaPretendsHome(a),!ours && qaPretendsHome(a));
            wake.set(wakes && !allowed?"Finish Home Setup":wakes?"On":"Off",wakes,wakes && !allowed);
            home.set(gym.words(),gym.state()==HomeLink.State.HERE,gym.state().trouble());
            if(race!=null)race.set(RaceSheet.state(),RaceSheet.on(),false);
            long available=StorageSheet.free(a);storage.set(StorageSheet.bytes(available)+" free",false,StorageSheet.low(available));
        };
        refresh.run();
        Handler h=new Handler(Looper.getMainLooper());Runnable[] tick={null};
        tick[0]=()->{if(!s.dialog.isShowing())return;refresh.run();h.postDelayed(tick[0],1000);};h.postDelayed(tick[0],1000);
        a.controlRefresh=refresh;s.dialog.setOnDismissListener(d->{if(a.controlRefresh==refresh)a.controlRefresh=null;});
        s.show();return s;
    }
    private static String versionLine(MainActivity a){
        String v="";try{v=a.getPackageManager().getPackageInfo(a.getPackageName(),0).versionName;}catch(android.content.pm.PackageManager.NameNotFoundException ignored){}
        return "Pelotonal "+v+(WebCompat.diagnostics(a)?"  ·  Web diagnostics on":"");
    }
    /** QA package only, labelled on the card: the emulator's home app is never changed, so step 2 can be shown ticked. */
    private static boolean qaPretendsHome(MainActivity a){return BuildFlags.QA && a.prefs.getBoolean("qa-pretend-home",false);}
    private static boolean homeReady(MainActivity a){return BikeHome.canComeBack(a) && (BikeHome.isDefault(a) || qaPretendsHome(a));}
    /** Android's own settings pages open over the panel, which stays put so each step ticks off on the way back. */
    private static void open(MainActivity a,android.content.Intent i){if(!BikeHome.open(a,i))a.notice("That setting isn’t available on this bike");}

    /** The one-time setup: two Android settings, each ticked as soon as it's done. Plain rows under a heading. */
    private static final class Setup {
        final LinearLayout view;final TextView title;final Step overlay,home;
        Setup(MainActivity a){
            Ui u=a.u;view=u.column();
            title=u.text("",sp(24),TEXT,SEMIBOLD);view.addView(title);view.addView(u.space(8));
            overlay=new Step(u,1,"Allow “Display over other apps”","Required to open on wake.",
                "Open Setting","Allow display over other apps",()->open(a,BikeHome.overlaySettings(a)));
            home=new Step(u,2,"Make Pelotonal the home app","Select Pelotonal in Android settings.",
                "Choose Home App","Make Pelotonal the home app",()->open(a,BikeHome.homeSettings(a)));
            u.rows(view,overlay.view,home.view);view.addView(u.space(28));
        }
        void set(boolean overlayDone,boolean homeDone,boolean pretend){
            boolean all=overlayDone && homeDone;
            MainActivity.setText(title,all?"Home Setup complete":"Home Setup");
            overlay.set(overlayDone,null);home.set(homeDone,pretend?"QA: PRETENDING":null);
        }
    }
    /** A numbered step: its number, words, and an action that turns into "Done" with a green dot once Android says it's done. */
    private static final class Step {
        final LinearLayout view;final TextView number;final FrameLayout action;final View button,done;final TextView note;final String what;
        private Boolean shown;
        Step(Ui u,int n,String title,String detail,String label,String what,Runnable go){
            this.what=what;view=u.row();view.setPadding(0,u.m(12),0,u.m(12));
            number=u.number(Integer.toString(n),N_SMALL);number.setTextColor(TERTIARY);view.addView(number,new LinearLayout.LayoutParams(u.m(44),-2));
            LinearLayout words=u.column();words.addView(u.text(title,sp(24),TEXT,MEDIUM));words.addView(u.space(6));
            TextView d=u.caption(detail);words.addView(d);view.addView(words,new LinearLayout.LayoutParams(0,-2,1));view.addView(u.space(24));
            note=u.badge("",WARN,0);note.setVisibility(View.GONE);view.addView(note,Ui.wrap());view.addView(u.space(16));
            action=new FrameLayout(u.context);view.addView(action,Ui.wrap());
            TextView b=u.button(label,0,Style.PRIMARY,go);b.setMinHeight(u.m(84));b.setMinimumHeight(u.m(84));b.setContentDescription(label);button=b; // the panel opens during a ride too
            done=u.badge("Done",GOOD,0);
        }
        void set(boolean ok,String qa){
            if(qa==null)note.setVisibility(View.GONE);else{MainActivity.setText(note,qa);note.setVisibility(View.VISIBLE);}
            if(Boolean.valueOf(ok).equals(shown))return;boolean flipped=shown!=null;shown=ok;
            action.removeAllViews();action.addView(ok?done:button);
            number.setTextColor(ok?GOOD:TERTIARY);
            view.setContentDescription(what+", "+(ok?"done":"to do"));
            if(ok && flipped)Ui.pop(done);
        }
    }
}
