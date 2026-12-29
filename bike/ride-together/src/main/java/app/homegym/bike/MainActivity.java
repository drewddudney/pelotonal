package app.homegym.bike;

import android.app.Activity;
import android.content.*;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.SystemClock;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewTreeObserver;
import android.view.WindowManager;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The shell: one black page at a time with its title at the top left; the status, the Control Center and the person at the top right;
 * and the dock with the ride at the bottom ({@link RideBar}), as on the Tonal and the iPhone. What floats stays mounted while each
 * destination owns its page. Home is {@link HomeScreen} before a ride and {@link RideScreen} during one.
 */
public final class MainActivity extends Activity implements RideService.Listener, CloudSync.Listener {
    enum Screen {HOME,CLASSES,WATCH,MUSIC,GAMES,BOARD,HISTORY,APPS}
    /** The one shell in use (main thread): the wake return brings its task back, and a newer one replaces it. */
    static MainActivity shell;
    final Handler ui=new Handler();
    SharedPreferences prefs;
    Household house;
    Ui u;
    CloudSync cloud;
    RideService rideService;
    private ResistanceControl resistanceControl;
    MusicPlayer music;
    EdgeDrawers edges;
    /** The open Control Center's refresh, so settings changed elsewhere show at once. */
    Runnable controlRefresh;
    private boolean bound,destroyed,resumedOnce;
    private RiderProfiles shownProfiles;
    private final ServiceConnection serviceConnection=new ServiceConnection(){
        public void onServiceConnected(ComponentName name,IBinder binder){
            rideService=((RideService.LocalBinder)binder).service();seenAutoStarts=rideService.autoStarts;savedFromWatch=rideService.savedFromWatch;discardedFromWatch=rideService.discardedFromWatch;failedFromWatch=rideService.failedFromWatch; // only what happens from now on gets a banner
            if(pendingRider!=null){if(!pendingRider.equals(rideService.rider))rideService.chooseRider(pendingRider);pendingRider=null;}
            if(RiderRules.pickerDue(rideService.engine.active || rideService.engine.durationMs>0,RideService.lastUsedAt,SystemClock.elapsedRealtime()))askRider();
            rideService.addListener(MainActivity.this);armRide();
            String recovered=rideService.takeRecoveryNotice();if(!recovered.isEmpty())ui.post(()->notice(recovered));
        }
        public void onServiceDisconnected(ComponentName name){rideService=null;latest=null;connection="Ride service disconnected";refreshLive();}
    };
    BikeTelemetry.Sample latest;
    String rider="",connection="Connecting to bike…",rideMode="free",rideClassTitle="",rideClassUrl="",rideLabel="";
    boolean active;
    long accumulatedMs;
    double workJoules,measuredMs,distanceMeters;
    Screen screen=Screen.HOME;
    String searchQuery="";
    boolean favoritesOnly;
    Leaderboard.Metric boardMetric=Leaderboard.Metric.DISTANCE;
    Leaderboard.Period boardPeriod=Leaderboard.Period.MONTH;
    String selectedRideId;
    int historyPart; // which part of History is open, while a ride is selected there
    private int rideState; // Screens are first drawn before the service binds, assuming no ride.
    private String historySeen, caloriesSeen, standingsHistory, standingsCalories, standingsRider;
    private long standingsAt, standingsUntil;
    private List<Leaderboard.Ride> standingsRides=java.util.Collections.emptyList();
    private List<Leaderboard.Entry> monthEntries=java.util.Collections.emptyList();
    private long firstHomeAt;
    /** Where All Rides stood when the page was last made anew, for the next one. */
    private ListPlace ridesPlace;
    // Shell views.
    private FrameLayout root,content,stage,picker,edgeLayer,corner;
    private String pendingRider;
    private int seenAutoStarts;
    private long lastTouch,lastEdges;
    private HomeScreen homeScreen;
    private RideScreen rideScreen;
    private RideBar bar;
    private View fade,controls,trouble;
    private TextView person;
    private TextView snack,toast;
    private LinearLayout status;private View statusDot;private TextView statusLabel;
    private int photos=RiderPhotos.version();
    /** Watch mode's preview, owned by the Watch page (cleared on navigation). */
    TextView watchPreview;
    // Saved standings for the race line and milestones (refreshed on navigation and sync), and the last milestone baseline.
    /** This month's saved totals and the current ride, in the race metric's score (Leaderboard.Metric). */
    final LinkedHashMap<String,Long> monthTotals=new LinkedHashMap<>();
    /** The saved rides could be read. If not, what they add up to is unknown ("—"), not nothing. */
    boolean ridesKnown=true;
    long liveTotal;private long milestoneTotal=-1;
    long weekSavedMs,goalMinutes;
    private double milestoneMeters=-1;private long milestoneMs=-1,lastToastAt=-1;private String milestoneRider,pendingToast;
    private final Runnable periodicSync=new Runnable(){public void run(){cloud.requestSync();ui.postDelayed(this,15*60000);}};
    /** The riders or their race changed, here (RaceSheet) or on the home's server. */
    void raceChanged(){
        if(destroyed)return;
        standingsHistory=null;milestoneMeters=-1; // nobody was passed because the race counts something else now
        boardMetric=defaultMetric();
        if(rideService!=null)countLive();
        if(picker==null && !rider.isEmpty())show(screen);
    }

    private int homeWeeks,homeRules;
    /** The home's own server brought people, their settings, a picture, rides or a workout on another machine. */
    private final Runnable homeChanged=()->{
        if(destroyed)return;
        HomeServer home=HomeServer.get(this);
        int weeks=home.weeks(),rules=home.rules();boolean marks=weeks!=homeWeeks,others=rules!=homeRules;homeWeeks=weeks;homeRules=rules;
        if(others)raceChanged();
        else if(marks && !riding() && (screen==Screen.HOME || screen==Screen.HISTORY))show(screen);
        else syncChanged();
        refreshShell();
    };

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        // One shell. While Ride Together is the bike's home app, the home button's copy is the one: any other launch (the ride
        // notification, an app drawer icon) hands over to it. Android keeps home and ordinary screens apart, so singleTask can't.
        if(!BikeHome.isHomeIntent(getIntent()) && BikeHome.isDefault(this)){
            Intent home=BikeHome.homeIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);if(getIntent().getBooleanExtra(FROM_VIDEO,false) || getIntent().hasExtra("libraryBase"))home.putExtras(getIntent());
            startActivity(home);finish();overridePendingTransition(0,0);return;
        }
        MainActivity before=shell;shell=this;
        if(before!=null && !before.isFinishing() && !before.isDestroyed()){if(before.getTaskId()!=getTaskId())before.finishAndRemoveTask();else before.finish();} // made the home app mid-session
        Studio.fullScreen(getWindow());
        prefs=getSharedPreferences("household",MODE_PRIVATE);house=new Household(prefs);u=new Ui(this);cloud=CloudSync.get(this);
        rider=Household.current(prefs);boardMetric=defaultMetric();
        firstHomeAt=SystemClock.elapsedRealtime();
        buildShell();show(Screen.HOME);
        // A cold start asks who's riding, unless a ride was left unfinished (it comes back paused, still that rider's).
        if(rider.isEmpty() || (RideService.lastUsedAt<0 && !unfinishedCheckpoint()))askRider();
        Intent arrival=getIntent();
        if(arrival.hasExtra("libraryBase"))ui.post(()->librarySetup(arrival));
        BuildFlags.EXTRAS.preview(this,arrival);Demo.route(this,arrival); // QA builds only
        if(arrival.getBooleanExtra(FROM_VIDEO,false))ui.post(()->{if(getIntent()==arrival)videoResult(arrival);});
    }
    private boolean unfinishedCheckpoint(){return RideService.unfinishedCheckpoint(this);}
    @Override protected void onStart(){
        super.onStart();bound=bindService(new Intent(this,RideService.class),serviceConnection,BIND_AUTO_CREATE);
        cloud.addListener(this);ui.post(periodicSync);music.startPolling();
        HomeServer.get(this).listen(homeChanged);
        HomeServer.get(this).request();
        UpdateLink.listen(updatesChanged);
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        if(focused && !keyboardUp)Studio.fullScreen(getWindow());
    }
    /** Track Mac update state so Apps can advertise a ready update. */
    private String updatesRow;
    /** Updates from the Mac changed (paired, an update arrived, an install ended): the Apps row follows, and Home may ask. */
    private final Runnable updatesChanged=()->{
        if(destroyed)return;
        String row=UpdateSheet.detail(this);if(screen==Screen.APPS && !row.equals(updatesRow))show(Screen.APPS); // only when the row's words change
        updatesRow=row;UpdateSheet.changed(this);
    };
    @Override protected void onResume(){
        super.onResume();if(resumedOnce)show(screen);resumedOnce=true;foreground=true;lastTouch=SystemClock.elapsedRealtime();armRide();
        ui.post(()->{
            if(destroyed || !foreground)return;
            UpdateSheet.welcome(this);UpdateSheet.resumed(this);UpdateSheet.offer(this); // just updated; after the allow-installs screen; a waiting update
        });
    }
    /** In front (resumed), for sheets that only ask then. */
    boolean inFront(){return foreground;}
    /** "Who's riding?" is up. */
    boolean pickerUp(){return picker!=null;}
    @Override public void onUserInteraction(){super.onUserInteraction();lastTouch=SystemClock.elapsedRealtime();}
    @Override protected void onPause(){foreground=false;milestoneMeters=-1;if(rideService!=null)rideService.disarm(armedFor);super.onPause();}
    private boolean foreground;private String armedFor;
    /** Tells the ride service what pedaling should start from this screen; only while the app is in front and someone's picked who's riding. */
    private void armRide(){
        if(rideService==null || !foreground || picker!=null || rider.isEmpty())return;
        armedFor="free";rideService.arm(armedFor,"");
    }
    @Override protected void onStop(){
        if(rideService!=null)rideService.removeListener(this);
        UpdateLink.unlisten(updatesChanged);
        if(bound){unbindService(serviceConnection);bound=false;}rideService=null;
        cloud.removeListener(this);ui.removeCallbacks(periodicSync); // the music keeps playing (and being read) behind a box or another app
        HomeServer.get(this).stopListening(homeChanged);
        super.onStop();
    }
    /**
     * Another app is in front, or a game or a class that needs the memory (Android calls those "running": the shell is still part of
     * the app in front). The pictures of pages nobody sees go; one that's on a page stays with it.
     */
    @Override public void onTrimMemory(int level){super.onTrimMemory(level);if(level>=TRIM_MEMORY_RUNNING_CRITICAL)Studio.forget();}
    @Override protected void onDestroy(){destroyed=true;if(shell==this)shell=null;if(music!=null)music.destroy();super.onDestroy();}
    /** The home button while Ride Together is open goes to Home, as any home screen does; a ride carries on. The wake return keeps the screen. */
    @Override protected void onNewIntent(Intent intent){
        super.onNewIntent(intent);setIntent(intent);
        if(BuildFlags.EXTRAS.preview(this,intent) || Demo.route(this,intent))return; // QA builds only
        if(intent.hasExtra("libraryBase")){librarySetup(intent);return;}
        if(intent.getBooleanExtra(FROM_VIDEO,false)){if(bar!=null)videoResult(intent);return;}
        if(bar==null || !BikeHome.isHomeIntent(intent) || intent.getBooleanExtra(BikeHome.WAKE,false))return;
        hideKeyboard();if(edges!=null)edges.close();
        if(screen!=Screen.HOME){show(Screen.HOME);}
    }
    private void librarySetup(Intent intent){
        // A redirect-only launcher can receive a Home intent while finishing; its UI was never built.
        if(u==null || isFinishing() || isDestroyed()){
            MainActivity ready=shell;
            if(ready!=null && ready!=this && ready.u!=null && !ready.isFinishing())ready.ui.post(()->ready.librarySetup(intent));
            return;
        }
        String endpoint=intent.getStringExtra("libraryBase"),code=intent.getStringExtra("libraryCode");intent.removeExtra("libraryBase");intent.removeExtra("libraryCode");
        BuildFlags.EXTRAS.library(this,endpoint,code);
    }
    private Boolean screenKept;
    /** The screen stays on through a ride, until the bike is left alone (ScreenSleep). In the lobby the bike's own display sleep applies: a home screen mustn't keep the bike awake all day. */
    private void keepScreenOn(boolean on){
        if(Boolean.valueOf(on).equals(screenKept))return;screenKept=on;
        if(on)getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    private int savedFromWatch,discardedFromWatch,failedFromWatch;
    @Override public void rideChanged(){
        if(rideService==null)return;
        // The watch's End saved the ride, exactly as the end sheet's Save would: show it the same way when this screen is in front.
        if(rideService.savedFromWatch!=savedFromWatch){savedFromWatch=rideService.savedFromWatch;if(foreground){rideSaved();notice("Ride saved from the watch");}}
        if(rideService.discardedFromWatch!=discardedFromWatch){discardedFromWatch=rideService.discardedFromWatch;if(foreground)notice("Ride discarded from the watch");}
        if(rideService.failedFromWatch!=failedFromWatch){failedFromWatch=rideService.failedFromWatch;if(foreground)notice(WatchEnd.FAILED);}
        active=rideService.engine.active;accumulatedMs=rideService.engine.durationMs;
        workJoules=rideService.engine.workJoules;measuredMs=rideService.engine.measuredMs;distanceMeters=rideService.engine.distanceMeters;
        latest=rideService.latest;connection=rideService.status;rideMode=rideService.rideMode;
        rideClassTitle=rideService.classTitle;rideClassUrl=rideService.classUrl;rideLabel=rideService.gameTitle;
        boolean riderChanged=!rider.equals(rideService.rider);rider=rideService.rider;
        countLive();
        int state=ShellRules.ride(active,accumulatedMs),before=rideState;
        if(state!=ShellRules.NONE)UpdateSheet.rideStarted(this); // an Install offer closes: the update waits for the ride to end
        else if(before!=ShellRules.NONE)ui.post(()->UpdateSheet.offer(this));
        if(riderChanged)resetRiderView();
        if(riderChanged || ShellRules.turned(before,state) && (screen==Screen.HOME || screen==Screen.WATCH)){rideState=state;show(screen);}
        rideState=state;refreshLive();
        long now=SystemClock.elapsedRealtime();
        if(state!=ShellRules.NONE){lastTouch=now;if(picker!=null){RiderPicker.close(picker);picker=null;armRide();}} // a ride already under way is that rider's
        else if(foreground && picker==null && now-lastTouch>=RiderRules.IDLE_MS)askRider(); // left in front, untouched and not riding
        if(rideService.autoStarts!=seenAutoStarts){seenAutoStarts=rideService.autoStarts;RiderPicker.banner(this,u,stage,14,rideService,RiderRules.bannerLeft(rideService.autoStartAt,now),null);}
    }
    private void resetRiderView(){
        selectedRideId=null;pendingToast=null;boardMetric=defaultMetric();boardPeriod=Leaderboard.Period.MONTH;
        searchQuery="";favoritesOnly=false;
    }
    /** QA: puts the dock away or brings it back, as a swipe does (remembered for this kind of screen). */
    void compactBar(boolean on){if(bar!=null)bar.setCompact(on,true);}
    /** QA: the who's-riding picker, as a cold start shows it. */
    void askRiderForQa(){askRider();}
    /** "Who's riding?" over the whole app. Pedaling won't start a ride until someone's picked. */
    private void askRider(){
        if(picker!=null || destroyed)return;
        if(rideService!=null)rideService.disarm(armedFor);
        hideKeyboard();
        picker=RiderPicker.show(this,u,root,name->{
            picker=null;lastTouch=SystemClock.elapsedRealtime();
            if(!name.equals(rider)){
                if(rideService!=null)rideService.chooseRider(name); // rideChanged redraws for the new rider
                else{pendingRider=name;prefs.edit().putString("rider",name).apply();rider=name;resetRiderView();show(screen);}
            }
            if(shownProfiles!=Household.profiles())show(screen);
            armRide();UpdateSheet.welcome(this);UpdateSheet.offer(this);
        });
    }
    /** iCloud may restore or remove rides and bring newer calories: a page that shows them is made anew ({@link ShellRules#showsCalories}). */
    @Override public void syncChanged(){
        String now=prefs.getString("history","[]"),calories=prefs.getString(Household.CALORIES,"");
        boolean counted=!calories.equals(caloriesSeen) && ShellRules.showsCalories(screen,riding());
        if((!now.equals(historySeen) || counted) && screen!=Screen.CLASSES)show(screen);
        else refreshSaved();
        if(controlRefresh!=null)controlRefresh.run();
    }
    int dp(float v){return u.dp(v);}
    boolean riding(){return active || accumulatedMs>0;}
    /** Manual and Auto may stand over a page now: somebody rides, or Auto waits for the ride. */
    boolean switchDue(){AutoResistance p=rideService==null?null:rideService.resistance;return riding() || p!=null && (p.enabled || p.locked());}
    /** Whether the page on the screen was made with room for them at its foot. */
    private boolean roomy;
    /** They have come over a page that was made without: it's made again. */
    private void makeRoom(){
        if(roomy || resistanceControl.getVisibility()!=View.VISIBLE || screen!=Screen.HISTORY && screen!=Screen.CLASSES && screen!=Screen.APPS)return;
        ui.post(()->{if(!destroyed && !roomy && switchDue())show(screen);});
    }
    private Leaderboard.Metric defaultMetric(){
        return Household.raceMetric(rider,System.currentTimeMillis());
    }
    /** The two of the weekly challenges, one of them riding. */
    boolean hasPair(){
        return Household.pair().contains(rider) && Household.riders().containsAll(Household.pair());
    }
    /** Whether this rider's month is a race here. Not while somebody of a home of its own is hidden on this bike. */
    boolean racing(){return Household.racing(rider) && (!Household.race().guests || Household.riders().containsAll(Household.racers()));}

    // ---------------------------------------------------------------- Shell
    private void buildShell(){
        root=new FrameLayout(this);root.setBackgroundColor(BG);
        stage=new FrameLayout(this);root.addView(stage,new FrameLayout.LayoutParams(-1,-1));
        content=new FrameLayout(this);u.shellLayer(content);stage.addView(content,new FrameLayout.LayoutParams(-1,-1));
        // Outside content, which show() clears: the music page lives as long as the app so it keeps playing on every screen.
        music=new MusicPlayer(this);music.listener=this::musicChanged;stage.addView(music.host,new FrameLayout.LayoutParams(-1,-1));
        fade=Studio.fade(u);stage.addView(fade,new FrameLayout.LayoutParams(-1,u.m(200),Gravity.BOTTOM));
        buildCorner();
        bar=new RideBar(this,new RideBar.Actions(){
            public void toggle(){toggleRide();}
            public void menu(){openMenu();}
            public void heart(){heartSettings();}
            public void go(Screen s){hideKeyboard();show(s);}
        });
        u.shellLayer(bar);
        stage.addView(bar,new FrameLayout.LayoutParams(-1,u.m(RideBar.HEIGHT),Gravity.BOTTOM));
        // Manual and Auto while Auto is on (settings: the Ride sheet and the Control Center). Not part of the bar, which the keyboard hides.
        resistanceControl=new ResistanceControl(this,u,()->rideService,new ResistanceControl.Shell(){
            public boolean ownSwitch(){return screen==Screen.HOME && riding() || edges!=null && edges.isOpen();} // in the riding page's dial, or beside the open panel
            public int above(){return keyboardUp?keyboard+u.m(16):screen==Screen.HOME?u.m(RideBar.LIFT+(RideBar.TALL-ResistanceControl.TALL)/2f):u.m(ResistanceControl.ABOVE);}
            public void moved(){placeMusic();placeNotes();makeRoom();}
        });
        u.shellLayer(resistanceControl);stage.addView(resistanceControl,resistanceControl.place());
        // The music side tab and its panel (and the race panel, opened from Home) cover the whole shell.
        edgeLayer=new FrameLayout(this);root.addView(edgeLayer,new FrameLayout.LayoutParams(-1,-1));
        snack=u.text("",T_BODY,TEXT,SEMIBOLD);snack.setBackground(u.note(200));snack.setPadding(u.m(34),u.m(22),u.m(34),u.m(22));snack.setVisibility(View.GONE);
        root.addView(snack,new FrameLayout.LayoutParams(-2,-2));placeSnack();
        // Milestone toasts: the snack's look, with a mark in the milestone's colour (placeNote).
        toast=u.text("",T_SUBHEAD,TEXT,SEMIBOLD);toast.setBackground(u.note(200));toast.setPadding(u.m(34),u.m(22),u.m(38),u.m(22));
        toast.setCompoundDrawablePadding(u.m(14));toast.setGravity(Gravity.CENTER_VERTICAL);toast.setVisibility(View.GONE);
        FrameLayout.LayoutParams tp=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);tp.topMargin=u.m(28);root.addView(toast,tp);
        setContentView(root);
        edges=EdgeDrawers.install(this,u,edgeLayer,new EdgeDrawers.Host(){
            public RideService ride(){return rideService;}
            public void go(Screen s){hideKeyboard();show(s);}
            public int foot(){return ResistanceControl.ABOVE;}
            public void panels(){resistanceControl.update();placeNotes();}
        },true);
        // While the on-screen keyboard is up (signing in to a service), give the page the dock's space.
        root.getViewTreeObserver().addOnGlobalLayoutListener(()->{
            int under=u.keyboard(root);boolean up=under>=0;under=Math.max(0,under);
            if(up!=keyboardUp){keyboardUp=up;keyboard=under;updateBar();if(!up && hasWindowFocus())Studio.fullScreen(getWindow());}
            else if(under!=keyboard){keyboard=under;resistanceControl.update();}
        });
    }
    private boolean keyboardUp;private int keyboard; // how much of the shell lies under it, in px: nothing where Android has made the window smaller
    /** What floats steps aside while typing; the music tab also stays off the Music screen (its player is right there). */
    private void updateBar(){
        boolean hide=keyboardUp;
        if(bar!=null){bar.setVisibility(hide?View.GONE:View.VISIBLE);bar.screen(screen);}
        fade.setVisibility(hide || screen==Screen.HOME || screen==Screen.MUSIC?View.GONE:View.VISIBLE); // only where a page runs behind the dock
        if(edges!=null)edges.setVisible(!hide && screen!=Screen.MUSIC);
        if(resistanceControl!=null)resistanceControl.update();
        placeMusic();
    }
    /** The music page ends above the dock, and above the resistance switch while that's there: YouTube Music has its own controls along the bottom. */
    private void placeMusic(){
        FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)music.host.getLayoutParams();
        boolean chip=resistanceControl!=null && resistanceControl.getVisibility()==View.VISIBLE;
        int top=u.m(MUSIC_TOP),bottom=keyboardUp || bar==null?0:chip?u.m(ResistanceControl.ABOVE+ResistanceControl.TALL+12):u.m(bar.covers());
        if(p.topMargin!=top || p.bottomMargin!=bottom){p.topMargin=top;p.bottomMargin=bottom;music.host.setLayoutParams(p);}
    }
    /** Mockup px: the top of what stands at the top right on every page, how large a target is there, and the Music page's own bar beside it. */
    private static final int CORNER_TOP=44, SPOT=84, MUSIC_TOP=41;
    int padL(){return u.m(Studio.EDGE);}
    int padR(){return u.m(Studio.EDGE);}

    /** The top right of every page: how the bike is, in words; the Control Center; and the person. */
    private void buildCorner(){
        corner=new FrameLayout(this);u.shellLayer(corner);
        status=u.row();status.setClickable(true);status.setOnClickListener(v->openControlCenter());
        statusDot=new View(this);statusDot.setBackground(u.oval(IDLE));status.addView(statusDot,new LinearLayout.LayoutParams(u.m(9),u.m(9)));status.addView(u.space(12));
        statusLabel=u.text("",sp(22),TERTIARY,MEDIUM);statusLabel.setSingleLine(true);statusLabel.setMaxWidth(u.m(420));statusLabel.setEllipsize(android.text.TextUtils.TruncateAt.END);status.addView(statusLabel);
        status.setPadding(u.m(12),0,u.m(12),0);FrameLayout.LayoutParams beside=new FrameLayout.LayoutParams(-2,u.m(SPOT),Gravity.TOP|Gravity.END);beside.rightMargin=u.m(2*SPOT+8);corner.addView(status,beside);
        FrameLayout center=new FrameLayout(this);ImageView mark=u.glyph(R.drawable.rt_ic_controls,TEXT,64);mark.setBackground(u.glass(200));int in=u.m(12);mark.setPadding(in,in,in,in);
        center.addView(mark,new FrameLayout.LayoutParams(u.m(64),u.m(64),Gravity.CENTER));center.setContentDescription("Control Center");controls=center;
        trouble=new View(this);GradientDrawable spot=u.oval(WARN);spot.setStroke(u.m(4),BG);trouble.setBackground(spot);trouble.setVisibility(View.GONE);u.end(center,trouble,6,6,24,24);
        u.end(corner,u.tappable(center,200,this::openControlCenter),SPOT-4,0,SPOT,SPOT);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(u.m(760),u.m(SPOT),Gravity.TOP|Gravity.END);p.topMargin=u.m(CORNER_TOP);p.rightMargin=u.m(Studio.EDGE-10);stage.addView(corner,p);
    }
    /** The rider's picture. Lobby: who's riding. Riding: the Ride sheet (Switch rider is there). */
    private void buildRider(){
        if(person!=null)corner.removeView((View)person.getParent());
        FrameLayout f=new FrameLayout(this);person=u.avatar(rider.isEmpty()?"":rider,43);person.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        f.addView(person,new FrameLayout.LayoutParams(u.m(64),u.m(64),Gravity.CENTER));f.setContentDescription("Riding as "+riderName(rider));
        u.end(corner,u.tappable(f,200,()->{if(riding())openMenu();else askRider();}),0,0,SPOT,SPOT);
    }
    /**
     * The status in words beside the Control Center: a problem with the watch link or iCloud first, otherwise the bike's own state.
     * Other pages than Home only show a problem, and the Music page, whose own bar stands there, a mark on the button.
     */
    private void status(boolean fresh){
        int color=bikeColor(fresh);String words=bikeWords(fresh);boolean problem=riding() && !fresh;
        boolean cloudFailed=Household.syncs(rider) && cloud.configured() && (cloud.state==CloudSync.State.FAILED || cloud.state==CloudSync.State.PARTIAL);
        boolean watchTrouble=rideService!=null && Household.profiles().slot(rider)>=0 && house.watchLink() && rideService.watchProblem;
        String watchNotice=rideService==null?"":rideService.workoutWatchNotice();
        String storageNotice=rideService==null?"":rideService.workoutStorageNotice();
        if(!storageNotice.isEmpty()){color=WARN;words=storageNotice;problem=true;}
        else if(!watchNotice.isEmpty()){color=WARN;words=watchNotice;problem=true;}
        else if(cloudFailed){color=GOLD;words=cloud.state==CloudSync.State.PARTIAL?"Check iCloud backup":"iCloud sync failed";problem=true;} // a problem reads gold; red is only for what's live or deletes something
        else if(watchTrouble){color=WARN;String w=rideService.watchStatus;words=w!=null && !w.isEmpty() && w.length()<=28?w:"Watch unavailable";problem=true;} // "Bluetooth is off"
        setText(statusLabel,words);
        String says="Control Center · "+words;if(!says.contentEquals(controls.getContentDescription()))controls.setContentDescription(says);
        if(!Integer.valueOf(color).equals(statusDot.getTag())){statusDot.setTag(color);((GradientDrawable)statusDot.getBackground()).setColor(color);}
        boolean room=screen!=Screen.MUSIC;int show=room && (problem || screen==Screen.HOME)?View.VISIBLE:View.GONE,mark=!room && problem?View.VISIBLE:View.GONE;
        if(status.getVisibility()!=show)status.setVisibility(show);if(trouble.getVisibility()!=mark)trouble.setVisibility(mark);
    }
    // ---------------------------------------------------------------- Navigation
    void show(Screen wanted){
        Screen next=wanted==Screen.BOARD && !Household.board(rider)?Screen.HOME:wanted; // no race, no Board
        long began=SystemClock.elapsedRealtime();
        boolean moved=next!=screen;
        if(moved && edges!=null)edges.close(); // a drawer belongs to the screen it was opened over
        screen=next;View who=stage.findViewWithTag("rider-banner");placeNote(who==null?toast:who);
        watchPreview=null;
        if(shownProfiles!=Household.profiles()){
            shownProfiles=Household.profiles();standingsHistory=null;
        }
        refreshSaved();historySeen=standingsHistory;caloriesSeen=standingsCalories; // what this page is made of
        long standingsDone=SystemClock.elapsedRealtime();
        buildRider();
        long chromeDone=SystemClock.elapsedRealtime();
        homeScreen=null;rideScreen=null;
        updateBar();
        ListView rides=content.findViewWithTag(HistoryScreen.ALL_RIDES);
        if(moved)ridesPlace=null;else if(rides!=null && rides.getChildCount()>0)ridesPlace=new ListPlace(ids(rides),rides.getFirstVisiblePosition(),rides.getChildAt(0).getTop()-rides.getPaddingTop());
        content.removeAllViews();roomy=switchDue();
        View page;
        switch(next){
            case CLASSES:page=BuildFlags.EXTRAS.classesPage(this);break;
            case WATCH:page=WatchScreen.build(this);break;
            case MUSIC:{
                music.open(MusicPlayer.chosen(prefs.getString("music-service","")));MusicScreen.toolbar(this);page=new View(this);break; // the player itself is music.host, above content
            }
            case GAMES:page=BuildFlags.EXTRAS.gamesPage(this);break;
            case BOARD:page=BoardScreen.build(this);break;
            case HISTORY:page=HistoryScreen.build(this);break;
            case APPS:page=AppsScreen.build(this);updatesRow=UpdateSheet.detail(this);break;
            default:page=home();
        }
        long pageDone=SystemClock.elapsedRealtime();
        FrameLayout.LayoutParams all=new FrameLayout.LayoutParams(-1,-1);
        if(next!=Screen.HOME && !(page instanceof Studio.Page)){all.topMargin=u.m(Studio.TOP-20);all.bottomMargin=u.m(Studio.FOOT);}
        content.addView(page,all);placeSnack();
        if(ridesPlace!=null && (rides=content.findViewWithTag(HistoryScreen.ALL_RIDES))!=null)rides.setSelectionFromTop(ridesPlace.in(ids(rides)),ridesPlace.offset);
        if(moved && Ui.motion() && !Ui.soft(content)){page.setAlpha(0f);page.animate().alpha(1f).setDuration(220).start();}
        music.reveal(next==Screen.MUSIC);
        lastEdges=0;refreshLive();armRide();
        if(next==Screen.HOME)android.util.Log.i("RideLoad","homePhases standingsMs="+(standingsDone-began)
            +" chromeMs="+(chromeDone-standingsDone)+" pageMs="+(pageDone-chromeDone)
            +" attachMs="+(SystemClock.elapsedRealtime()-pageDone));
        if(moved || firstHomeAt!=0){
            long first=firstHomeAt;
            firstHomeAt=0;
            long bindMs=SystemClock.elapsedRealtime()-began;
            ViewTreeObserver observer=root.getViewTreeObserver();
            observer.addOnPreDrawListener(new ViewTreeObserver.OnPreDrawListener(){
                @Override public boolean onPreDraw(){
                    (observer.isAlive()?observer:root.getViewTreeObserver()).removeOnPreDrawListener(this);
                    if(page.getParent()==content){
                        long now=SystemClock.elapsedRealtime();
                        android.util.Log.i("RideLoad","screen="+next+" bindMs="+bindMs+" layoutMs="+(now-began)
                            +(first==0?"":" homeMs="+(now-first)));
                    }
                    return true;
                }
            });
        }
        if(next==Screen.HOME || next==Screen.BOARD)ui.post(this::celebrateIfDue);
        if(next==Screen.HOME)ui.post(()->{if(!destroyed)UpdateSheet.offer(this);});
    }
    private static List<String> ids(ListView rides){
        List<String> all=new ArrayList<>();for(int i=0;i<rides.getCount();i++)all.add(((org.json.JSONObject)rides.getItemAtPosition(i)).optString("id"));return all;
    }
    @Override public void onBackPressed(){
        if(edges!=null && edges.back())return;
        if(picker!=null){if(rider.isEmpty())return;RiderPicker.close(picker);picker=null;lastTouch=SystemClock.elapsedRealtime();armRide();return;} // keeps the current rider
        if(screen==Screen.MUSIC && music.canGoBack()){music.back();return;}
        if(screen!=Screen.HOME){show(Screen.HOME);return;}
        super.onBackPressed();
    }
    void hideKeyboard(){View f=getCurrentFocus();if(f!=null)((InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(f.getWindowToken(),0);}
    void notice(String message){
        snack.setText(message);snack.setVisibility(View.VISIBLE);snack.setAlpha(0f);snack.setTranslationY(dp(placeSnack()?-20:20));
        snack.animate().alpha(1f).translationY(0).setInterpolator(Ui.EASE).setDuration(220).start();
        ui.removeCallbacks(hideSnack);ui.postDelayed(hideSnack,3200);
    }
    private final Runnable hideSnack=()->snack.animate().alpha(0f).translationY(dp(screen==Screen.HISTORY?-12:12)).setDuration(200).withEndAction(()->snack.setVisibility(View.GONE)).start();
    /**
     * Where a note about what was just done stands: in the middle above the dock. On History the ride's figures reach down to there, so
     * it's at the top, on the title's line: in the middle too, or right of what stands beside the title. Whether it's the top.
     */
    private boolean placeSnack(){
        FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)snack.getLayoutParams();View page=content.getChildAt(0);
        boolean top=screen==Screen.HISTORY && page instanceof Studio.Page;
        if(top){
            View head=((Studio.Page)page).head;if(head.getWidth()==0)head.measure(0,0);snack.measure(0,0);
            p.gravity=Gravity.TOP|Gravity.START;p.topMargin=u.m(CORNER_TOP+SPOT/2f)-snack.getMeasuredHeight()/2;p.bottomMargin=0;
            p.leftMargin=Math.max(u.m(960)-snack.getMeasuredWidth()/2,u.m(Studio.EDGE+24)+Math.max(head.getWidth(),head.getMeasuredWidth()));
        }else{p.gravity=Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL;p.leftMargin=p.topMargin=0;p.bottomMargin=u.m(RideBar.LIFT+RideBar.TALL+24);}
        snack.setLayoutParams(p);return top;
    }
    /** A real milestone, for three seconds. */
    private void toast(String message,int icon,int color){
        boolean top=placeNote(toast);
        toast.setText(message);toast.setCompoundDrawablesRelativeWithIntrinsicBounds(u.icon(icon,color),null,null,null);toast.setVisibility(View.VISIBLE);
        if(Ui.motion()){toast.setAlpha(0f);toast.setTranslationY(dp(top?-18:18));toast.animate().alpha(1f).translationY(0).setInterpolator(Ui.EASE).setDuration(260).start();}else toast.setAlpha(1f);
        ui.removeCallbacks(hideToast);ui.postDelayed(hideToast,3000);
    }
    /**
     * Where a note that passes over the page stands (a milestone, whose ride it is): at the top on the riding page, where nothing else
     * is. Elsewhere the head has its buttons there, so it's right above the ride's figures, or above the resistance switch when that has
     * had to go to the left. While whose ride it is stands there, a milestone comes after it. Whether it's the top.
     */
    boolean placeNote(View note){
        boolean top=screen==Screen.HOME;FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)note.getLayoutParams();
        int first=note==toast && stage.findViewWithTag("rider-banner")!=null?100:0;
        boolean over=resistanceControl.atLeft() || edges!=null && edges.switchAtLeft();
        p.gravity=top?Gravity.TOP|Gravity.CENTER_HORIZONTAL:Gravity.BOTTOM|Gravity.START;p.leftMargin=top?0:u.m(Studio.EDGE);
        p.topMargin=top?u.m(28+first):0;p.bottomMargin=top?0:u.m((over?ResistanceControl.ABOVE+ResistanceControl.TALL:RideBar.LIFT+RideBar.TALL)+12+first);note.setLayoutParams(p);
        if(note!=toast)placeNote(toast);return top;
    }
    /** The switch has come, gone or moved: a note that's up right now makes room. */
    private void placeNotes(){View banner=stage.findViewWithTag("rider-banner");if(banner!=null)placeNote(banner);else if(toast!=null)placeNote(toast);}
    private final Runnable hideToast=()->{if(!Ui.motion()){toast.setVisibility(View.GONE);return;}toast.animate().alpha(0f).translationY(dp(screen==Screen.HOME?-12:12)).setDuration(220).withEndAction(()->toast.setVisibility(View.GONE)).start();};
    /** Remembers the household's music service and opens it. */
    void chooseMusic(MusicPlayer.Service s){prefs.edit().putString("music-service",s.id).apply();music.open(s);show(Screen.MUSIC);}
    /** Now playing lives in the music drawer and the Ride sheet; they follow along. */
    private void musicChanged(){if(edges!=null)edges.update();}

    // ---------------------------------------------------------------- Live state
    private void refreshLive(){
        if(bar==null)return;
        // A profile photo arrived or changed: redraw so every avatar shows it.
        if(shownProfiles!=Household.profiles() || photos!=RiderPhotos.version()){photos=RiderPhotos.version();show(screen);return;}
        // Past midnight (the ride service calls once a second): what stands on a page of a day, a week and a month is made for the new ones, once.
        if(standingsUntil>0 && System.currentTimeMillis()>=standingsUntil){
            milestoneMeters=-1; // nobody was passed because the race began anew
            if(screen==Screen.HOME || screen==Screen.BOARD || screen==Screen.HISTORY){show(screen);return;}
            refreshSaved();
        }
        boolean nowRiding=riding();keepScreenOn(nowRiding && !ScreenSleep.asleep());
        bar.update();
        boolean fresh=latest!=null && latest.fresh();
        if(homeScreen!=null)homeScreen.update(fresh);
        if(rideScreen!=null)rideScreen.update(fresh);
        if(watchPreview!=null)WatchScreen.preview(this,watchPreview,fresh);
        status(fresh); // the top right's status, in words
        if(resistanceControl!=null)resistanceControl.update();
        milestones();
        long now=SystemClock.elapsedRealtime();if(edges!=null && now-lastEdges>=900){lastEdges=now;edges.update();}
    }
    // A class title rarely changes, but the riding page asks on every telemetry packet.
    private String titleSource="",cleanedTitle="";
    /** What kind of ride this is, in a couple of words: the class, the show, the game, the scenic road, or a free ride. */
    String rideKind(){
        if(!rideClassTitle.isEmpty()){
            if(!rideClassTitle.equals(titleSource)){
                cleanedTitle=Ui.cleanTitle(rideClassTitle);
                titleSource=rideClassTitle;
            }
            return cleanedTitle;
        }
        boolean scenic="scenic".equals(rideMode);if(rideLabel.isEmpty() || "free".equals(rideMode) || rideLabel.equals("Scenic ride"))return scenic?"Scenic Ride":"Free Ride";
        return rideLabel;
    }
    private String shortened="",shortKind="";
    /**
     * The same where there's only room for a word or two: a show is just its service, a road just its name, and a long title is as many
     * whole words of it as fit, or else what kind it is.
     */
    String rideKindShort(){
        String kind=rideKind();
        if(!kind.equals(shortened)){
            shortened=kind;String own=kind.startsWith("Watching ")?kind.substring(9):kind.startsWith("Scenic · ")?kind.substring(9):kind;
            shortKind=BarRules.name(own,BarRules.NAME);if(shortKind.isEmpty())shortKind=!rideClassTitle.isEmpty()?"Class":"scenic".equals(rideMode)?"Scenic Ride":"Free Ride";
        }
        return shortKind;
    }
    /** This month's standings, including this ride so far. Nothing while somebody's calories weren't shared yet: they're unknown, not none. */
    static CharSequence raceLine(String rider,Map<String,Long> saved,long live){
        Leaderboard.Metric metric=Household.raceMetric(rider,System.currentTimeMillis());
        if(metric==Leaderboard.Metric.CALORIES && saved.containsValue(0L))return "";
        RaceMath.Standing st=RaceMath.standing(rider,saved,live,metric);
        android.text.SpannableStringBuilder b=new android.text.SpannableStringBuilder();int mine=readable(riderColor(rider),SURFACE);
        switch(st.kind){
            case BEHIND:mark(b,mine,metric==Leaderboard.Metric.TIME?BoardScreen.lead(metric,st.theirs,st.mine()):RaceText.words(metric,st.toPass()));b.append(" to pass ").append(riderName(st.rival));break;
            case PASSING:case LEAD:mark(b,mine,BoardScreen.lead(metric,st.mine(),st.theirs));b.append(" ahead of ").append(riderName(st.rival));break;
            case TIED:b.append("Tied with ").append(riderName(st.rival));break;
            case SOLO:mark(b,mine,RaceText.words(metric,st.mine()));b.append(" this month");break;
            default: // nobody has a point yet: the figure above says so
        }
        return b;
    }
    /** The figure in it, in the colour of whose race it is. */
    private static void mark(android.text.SpannableStringBuilder b,int color,String s){
        int from=b.length();b.append(s);
        b.setSpan(new android.text.style.ForegroundColorSpan(color),from,b.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.setSpan(new android.text.style.TypefaceSpan(Ui.face(SEMIBOLD)),from,b.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
    }
    /** The bike's state in plain words (the lobby bar says it; the status pill shows its colour). */
    String bikeWords(boolean fresh){
        if(rideService!=null && rideService.simulatedReadings && !RideService.quietQa)return "QA simulated bike";
        if(fresh)return "Bike connected";
        if(connection.equals("Bike connected") || connection.startsWith("Connecting"))return "Waiting for bike";
        if(connection.equals("This device is not a connected Bike+"))return "No Bike+ sensors";
        return "Bike offline";
    }
    int bikeColor(boolean fresh){
        if(rideService!=null && rideService.simulatedReadings && !RideService.quietQa)return WARN;
        if(fresh)return GOOD;
        if(connection.equals("Bike connected") || connection.startsWith("Connecting"))return WARN;
        return connection.equals("This device is not a connected Bike+")?IDLE:GOLD;
    }
    /** Settings changed in a panel: redraw the shell and the open Control Center now rather than on the next tick. */
    void refreshShell(){refreshLive();if(controlRefresh!=null)controlRefresh.run();}
    private void countLive(){
        Leaderboard.Entry saved=new Leaderboard.Entry(rider);for(Leaderboard.Entry e:monthEntries)if(e.rider.equals(rider))saved=e;
        liveTotal=RaceMath.liveScore(defaultMetric(),rideService.engine,saved);
    }
    /** Saved standings behind the race line and the milestone toasts; this ride's numbers are added live, never merged. */
    private void refreshSaved(){
        long now=System.currentTimeMillis();
        goalMinutes=house.goalMinutes(rider);
        String history=prefs.getString("history","[]"),calories=prefs.getString(Household.CALORIES,"");
        if(history.equals(standingsHistory) && calories.equals(standingsCalories) && rider.equals(standingsRider) && now>=standingsAt && now<standingsUntil)return;
        standingsRides=Household.scores(history);ridesKnown=house.historyReadable();
        Leaderboard.Metric metric=defaultMetric();
        monthEntries=Leaderboard.calculate(standingsRides,Household.boardFor(rider),metric,Leaderboard.Period.MONTH,now,
                Household.race(),ChallengeCenter.monthBonus(this,now),house.calorieRace());
        monthTotals.clear();
        for(Leaderboard.Entry e:monthEntries)monthTotals.put(e.rider,metric.score(e));
        weekSavedMs=0;
        for(Leaderboard.Entry e:Leaderboard.calculate(standingsRides,Household.riders(),Leaderboard.Metric.TIME,Leaderboard.Period.WEEK,now)){
            if(e.rider.equals(rider)){weekSavedMs=e.durationMs;break;}
        }
        // Invalidate at the home's next midnight or earlier if a synced ride
        // with a future completion time becomes eligible before then.
        standingsUntil=HomeTime.start(HomeTime.day(now).plusDays(1));
        for(Leaderboard.Ride ride:standingsRides)if(ride.completedAtMs>now)standingsUntil=Math.min(standingsUntil,ride.completedAtMs);
        standingsHistory=history;standingsCalories=calories;standingsRider=rider;standingsAt=now;
    }
    /** Toasts only for real numbers crossing a line while this screen watched: a whole mile, the weekly goal, passing the other rider. */
    private void milestones(){
        if(!riding() || !foreground){milestoneMeters=-1;return;}
        double meters=measuredMs>0?distanceMeters:0;
        if(milestoneMeters<0 || !rider.equals(milestoneRider)){milestoneMeters=meters;milestoneTotal=liveTotal;milestoneMs=accumulatedMs;milestoneRider=rider;return;}
        String passed=Milestones.passed(rider,monthTotals,milestoneTotal,liveTotal,defaultMetric());int mile=Milestones.mileReached(milestoneMeters,meters);
        if(passed!=null)pendingToast="You just passed "+riderName(passed);
        else if(Milestones.goalReached(goalMinutes,weekSavedMs,milestoneMs,accumulatedMs))pendingToast="Weekly goal reached";
        else if(mile>0)pendingToast=mile==1?"1 mile":mile+" miles";
        milestoneMeters=meters;milestoneTotal=liveTotal;milestoneMs=accumulatedMs;
        long now=SystemClock.elapsedRealtime();
        if(pendingToast!=null && Milestones.toastDue(lastToastAt,now)){
            String m=pendingToast;pendingToast=null;lastToastAt=now;
            if(m.startsWith("You just passed"))toast(m,R.drawable.ic_trophy,GOLD);else if(m.startsWith("Weekly"))toast(m,R.drawable.ic_flag,GOOD);else toast(m,R.drawable.ic_bike,readable(u.accent(),RAISED));
        }
    }
    void heartSettings(){HeartSheet.show(this,u,rideService,this::findStrap);}
    private static final int STRAP_PERMISSION=802,WATCH_PERMISSION=803;
    /** Ask on a tap and only for this Bluetooth use. The Android 10 bike needs location for scanning alone. */
    private boolean bluetoothAllowed(int request,boolean ask){
        String[] permissions;
        if(android.os.Build.VERSION.SDK_INT>=31)permissions=new String[]{android.Manifest.permission.BLUETOOTH_CONNECT,
                request==STRAP_PERMISSION?android.Manifest.permission.BLUETOOTH_SCAN:android.Manifest.permission.BLUETOOTH_ADVERTISE};
        else if(request==STRAP_PERMISSION)permissions=new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION};
        else return true;
        for(String permission:permissions)if(checkSelfPermission(permission)!=android.content.pm.PackageManager.PERMISSION_GRANTED){
            if(ask)requestPermissions(permissions,request);
            return false;
        }
        return true;
    }
    /** Lists nearby Bluetooth heart rate straps so the current rider can pick theirs once. */
    void findStrap(){
        if(rideService!=null && bluetoothAllowed(STRAP_PERMISSION,true))HeartSheet.find(this);
    }
    WatchGate watchRule(String who){return new WatchGate(house.watchMinRpm(who),house.watchMinWatts(who),house.watchGrace(who));}
    /**
     * What the ride has to finish before it may become this show, scenic route, game or class; "" when it's free. The running service is
     * asked, not {@link #rideService}: coming back from a video, the shell draws its page and opens what was picked before it is bound again.
     */
    private String finishFirst(String mode,String name){return RideMenu.finishFirst(RideService.running,mode,name);}
    /** Whether the ride may become it. When something goes first the note says so, and the ride stays what it is. */
    boolean mayTake(String mode,String name){String first=finishFirst(mode,name);if(!first.isEmpty())notice(first);return first.isEmpty();}
    /** Grey while {@link #mayTake} would say no. */
    void grey(View v,String mode,String name){float shown=finishFirst(mode,name).isEmpty()?1:.38f;if(v.getAlpha()!=shown)v.setAlpha(shown);}
    /** Opens a streaming service inside the current cycling session. */
    void openWatch(String service){
        if(!mayTake("watch",""))return;
        startVideo(new Intent(this,WatchActivity.class).putExtra("service",service));
    }
    /** A typed video link in Watch mode (YouTube links open as YouTube). Same rules as a service. */
    void openLink(String url){
        if(!mayTake("watch",""))return;
        String clean=WatchActivity.cleanLink(url);
        if(clean==null){notice("That doesn’t look like a web address");return;}
        startVideo(new Intent(this,WatchActivity.class).putExtra("url",clean));
    }
    /**
     * A service straight into a video box ("YouTube in a box"): it floats over every screen and plays where this
     * rider left off. It never touches the ride, so it opens whatever's being ridden.
     */
    void openBox(String service){
        hideKeyboard();
        if(!VideoBox.supported(this)){VideoBox.missing(u);return;}
        startVideo(new Intent(this,WatchActivity.class).putExtra("service",service).putExtra("box",true));
    }
    /**
     * Watch mode and the class player have their own sound, so the music pauses first (their "Keep music playing" brings it back
     * for this visit). It isn't resumed afterwards. A video box already open closes: one video at a time.
     */
    @Override public void startActivityForResult(Intent intent,int request,Bundle options){
        ComponentName c=intent.getComponent();String target=c==null?"":c.getClassName();
        // A result can't cross into the video screens' own task: they hand back through fromVideo instead. (Plain startActivity
        // comes through here too, with request -1, and goes straight on.)
        if(request>=0 && (target.equals(WatchActivity.class.getName()) || BuildFlags.EXTRAS.player(target))){startVideo(intent);return;}
        // The games open in this task.
        if(BuildFlags.EXTRAS.game(target) && !once.may(target,SystemClock.elapsedRealtime()))return;
        super.startActivityForResult(intent,request,options);
    }
    /** Two taps at once on Resume Class, on a show, on a game: one screen opens, not one on top of the other. */
    private final ShellRules.Once once=new ShellRules.Once();
    /**
     * Watch mode and the class player open in their own ordinary task (affinity ".video", one task per screen, kept out of Recents).
     * As the bike's home app this shell's task is a home task, and Android allows picture-in-picture only for ordinary ones: in
     * here they could never pop out. They report back through {@link #fromVideo}, since results don't cross tasks.
     */
    void startVideo(Intent intent){
        ComponentName c=intent.getComponent();String target=c==null?"":c.getClassName();
        // Watch and Scenic use web pages: without the web engine (GeckoEngine) they say so and don't open.
        if((target.equals(WatchActivity.class.getName()) || target.equals(ScenicActivity.class.getName())) && !GeckoHost.ready(this)){notice(GeckoHost.MISSING);return;}
        if(!once.may(target,SystemClock.elapsedRealtime()))return;
        if(target.equals(WatchActivity.class.getName()) || BuildFlags.EXTRAS.player(target)){
            if(music!=null)music.pause();
            VideoBox.close();
        }
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_MULTIPLE_TASK));
    }
    /** Marks an intent to this shell carrying what a video screen (Watch mode, the class player) asks for as it leaves. */
    static final String FROM_VIDEO="app.homegym.bike.fromVideo";
    /**
     * A video screen leaving full screen hands back to this shell: brings it in front (never Peloton's launcher) and, with
     * {@code data}, does what the screen asked: go to a screen, open a service (in a box or not), show the ride just saved or
     * discarded, or say why it left ("notice").
     */
    static void fromVideo(Activity from,Intent data){
        // Android may replace an ordinary shell with its Home-alias instance. Deliver
        // the destination with that launch, never to a cached instance that may die.
        Intent i=BikeHome.isDefault(from)?BikeHome.homeIntent().setPackage(from.getPackageName()):new Intent(from,MainActivity.class);
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(FROM_VIDEO,true);
        if(data!=null)i.putExtras(data);
        try{from.startActivity(i);}catch(RuntimeException ignored){}
    }
    static void setText(TextView view,String value){
        if(view==null || value.contentEquals(view.getText()))return;
        view.setText(value);
    }

    // ---------------------------------------------------------------- Ride actions
    void toggleRide(){
        if(rideService==null)return;
        if(rideService.engine.active)rideService.userPause();else rideService.userResume("free");
    }
    private final EndRide.Done ended=new EndRide.Done(){
        public void saved(){rideSaved();}
        public void discarded(){show(screen);notice("Ride discarded");}
        public void failed(){EndRide.notSaved(u);}
    };
    /** The Ride sheet, pulled up from the Ride bar: the ride, every screen and Watch service, and the music. */
    void openMenu(){
        if(rideService==null){notice("Ride service is starting…");return;}
        hideKeyboard();
        RideMenu.show(this,u,rideService,new RideMenu.Callbacks(){
            public void go(Screen s){show(s);}
            public void watch(String service){openWatch(service);}
            public void toggle(){toggleRide();}
            public boolean hasTabs(){return true;}
            public Runnable findStrap(){return MainActivity.this::findStrap;}
            public void saved(){ended.saved();}
            public void discarded(){ended.discarded();}
            public void failed(){ended.failed();}
            public void music(){if(edges!=null && edges.musicTabShown())edges.openMusic();else show(Screen.MUSIC);}
            public boolean hasMusicPanel(){return true;}
        });
    }
    /** The Control Center, pulled down from the status pill. */
    void openControlCenter(){hideKeyboard();ControlCenter.show(this);}
    /**
     * The Control Center's Apple Watch tile. The link is on by default and starts by itself; a tap turns it off, or back on.
     * When it's on but can't run, a tap fixes what's missing: Bluetooth itself.
     */
    void toggleWatch(){
        if(rideService==null)return;
        if(house.watchLink() && rideService.watchEnabled()){rideService.setWatchLink(false);refreshShell();return;}
        if(bluetoothAllowed(WATCH_PERMISSION,true))connectWatch();
    }
    private void connectWatch(){
        if(!WatchLink.bluetoothOn(this)){
            house.setWatchLink(true);
            try{startActivity(new Intent(android.bluetooth.BluetoothAdapter.ACTION_REQUEST_ENABLE));}
            catch(SecurityException denied){notice("Allow Bluetooth to connect your watch");}
            catch(RuntimeException e){notice("Turn on Bluetooth in the bike’s settings");}
            refreshShell();return; // WatchLink starts the link as soon as Bluetooth is on
        }
        rideService.setWatchLink(true);refreshShell();
    }
    private void rideSaved(){selectedRideId=null;show(Screen.HISTORY);notice("Ride saved");}
    static final int RIDE_REQUEST=41;
    /** Watch mode and the player can end the workout themselves, or send the rider elsewhere; show that here. */
    private void videoResult(Intent data){
        if(data==null || destroyed)return;
        if("saved".equals(data.getStringExtra("ride")))rideSaved();
        else if("discarded".equals(data.getStringExtra("ride"))){show(Screen.HOME);notice("Ride discarded");}
        // The ride menu in Watch mode or the player: go to a screen, or to another Watch service.
        String go=data.getStringExtra("go");
        if("WATCH".equals(go) && data.getStringExtra("service")!=null)openWatch(data.getStringExtra("service"));
        else if(go!=null)for(Screen s:Screen.values())if(s.name().equals(go)){show(s);}
        if(data.getStringExtra("notice")!=null)notice(data.getStringExtra("notice"));
    }
    void editGoal(){HouseSheets.goal(this);}
    void editFund(String who){HouseSheets.fund(this,who);}
    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] results){
        super.onRequestPermissionsResult(request,permissions,results);
        if(!destroyed && rideService!=null && (request==STRAP_PERMISSION || request==WATCH_PERMISSION)){
            if(results.length==0 || !bluetoothAllowed(request,false)){
                notice(request==STRAP_PERMISSION?HeartMonitor.scanPermission():"Allow nearby devices to connect your watch");
            }else if(request==STRAP_PERMISSION)HeartSheet.find(this);
            else connectWatch();
        }
    }
    /** When a prize month closes, celebrate its winner once on this device, but not over a ride that goes past midnight. */
    private void celebrateIfDue(){
        if(destroyed || picker!=null || riding() || !house.prizeOn(rider,System.currentTimeMillis()))return;
        List<Prize.Month> months=Prize.completed(house.scores(),Household.racers(),System.currentTimeMillis(),
                Household.race(),ChallengeCenter.bonus(this),house.calorieRace());
        if(months.isEmpty() || months.get(0).rule.dollars==0)return;
        Prize.Month last=months.get(0);
        if(!last.complete || last.winners.isEmpty() || prefs.getBoolean("celebrated:"+last.key(),false))return;
        prefs.edit().putBoolean("celebrated:"+last.key(),true).apply();
        if(Ui.motion())root.addView(new Ui.Confetti(this),new FrameLayout.LayoutParams(-1,-1));
        HouseSheets.winner(this,last);
    }

    // ---------------------------------------------------------------- Home
    private View home(){
        if(rider.isEmpty())return new View(this);
        if(riding()){rideScreen=new RideScreen(this);return rideScreen.page;}
        homeScreen=new HomeScreen(this,standingsRides,monthEntries,weekSavedMs,goalMinutes,racing(),hasPair());return homeScreen.page;
    }
}
