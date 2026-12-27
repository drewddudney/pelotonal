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

/** The navigation and ride controls stay mounted while each destination owns its content. */
public final class MainActivity extends Activity implements RideService.Listener {
    enum Screen {HOME,WATCH,MUSIC,BOARD,HISTORY,APPS}
    /** The one shell in use (main thread): the wake return brings its task back, and a newer one replaces it. */
    static MainActivity shell;
    final Handler ui=new Handler();
    SharedPreferences prefs;
    Household house;
    Ui u;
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
            rideService=((RideService.LocalBinder)binder).service();seenAutoStarts=rideService.autoStarts;savedFromWatch=rideService.savedFromWatch;discardedFromWatch=rideService.discardedFromWatch; // only what happens from now on gets a banner
            if(pendingRider!=null){if(!pendingRider.equals(rideService.rider))rideService.chooseRider(pendingRider);pendingRider=null;}
            if(RiderRules.pickerDue(rideService.engine.active || rideService.engine.durationMs>0,RideService.lastUsedAt,SystemClock.elapsedRealtime()))askRider();
            rideService.addListener(MainActivity.this);armRide();
            String recovered=rideService.takeRecoveryNotice();if(!recovered.isEmpty())ui.post(()->notice(recovered));
        }
        public void onServiceDisconnected(ComponentName name){rideService=null;latest=null;connection="Ride service disconnected";refreshLive();}
    };
    BikeTelemetry.Sample latest;
    String rider="",connection="Connecting to bike…",rideMode="free",rideLabel="";
    boolean active;
    long accumulatedMs;
    double workJoules,measuredMs,distanceMeters;
    Screen screen=Screen.HOME;
    Leaderboard.Metric boardMetric=Leaderboard.Metric.POINTS;
    Leaderboard.Period boardPeriod=Leaderboard.Period.MONTH;
    String selectedRideId;
    private int rideState; // Screens are first drawn before the service binds, assuming no ride.
    private String historySeen, standingsHistory, standingsRider;
    private long standingsAt, standingsUntil;
    private List<Leaderboard.Ride> standingsRides=java.util.Collections.emptyList();
    private List<Leaderboard.Entry> monthEntries=java.util.Collections.emptyList();
    private long firstHomeAt;
    // Shell views.
    private FrameLayout root,content,stage,picker,edgeLayer,body;
    private String pendingRider;
    private int seenAutoStarts;
    private long lastTouch,lastEdges;
    private HorizontalScrollView tabs;
    private LinearLayout statusRow,riderButton;
    private HomeScreen homeScreen;
    private RideBar bar;
    private TextView snack,toast;
    private View statusDot;private TextView statusLabel;
    private Boolean shellRiding;
    // Live views owned by the current screen (cleared on navigation).
    private TextView liveClock,liveState,liveDistance,liveWork,liveAverage,liveRace,liveGoal,liveGoalNote,liveHeart,liveHeartSource,liveMine;
    private View liveDot;private android.animation.ObjectAnimator livePulse;
    private PowerStrip recentPower;
    private View effortTotals;
    private Ui.Ring liveRing;
    TextView watchPreview;
    // Saved standings for the race line and milestones (refreshed on navigation and after a sync), and the last milestone baseline.
    /** This month's saved totals and the current ride in hundredths of a point or mile. */
    private final LinkedHashMap<String,Long> monthTotals=new LinkedHashMap<>();
    private long liveTotal,milestoneTotal=-1;
    private long weekSavedMs,goalMinutes;
    private double milestoneMeters=-1;private long milestoneMs=-1,lastToastAt=-1;private String milestoneRider,pendingToast;
    private final Runnable gymChanged=()->{
        if(destroyed)return;
        standingsHistory=null;
        boardMetric=defaultMetric();
        if(picker==null && !rider.isEmpty())show(screen);
    };

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        // One shell. While this app is the bike's home app, the home button's copy is the one: any other launch (the ride
        // notification, an app drawer icon) hands over to it. Android keeps home and ordinary screens apart, so singleTask can't.
        if(!BikeHome.isHomeIntent(getIntent()) && BikeHome.isDefault(this)){
            Intent home=BikeHome.homeIntent().addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);if(getIntent().getBooleanExtra(FROM_VIDEO,false))home.putExtras(getIntent());
            startActivity(home);finish();overridePendingTransition(0,0);return;
        }
        MainActivity before=shell;shell=this;
        if(before!=null && !before.isFinishing() && !before.isDestroyed()){if(before.getTaskId()!=getTaskId())before.finishAndRemoveTask();else before.finish();} // made the home app mid-session
        Studio.fullScreen(getWindow());
        prefs=getSharedPreferences("household",MODE_PRIVATE);house=new Household(prefs);u=new Ui(this);
        rider=Household.current(prefs);boardMetric=defaultMetric();historySeen=prefs.getString("history","[]");
        firstHomeAt=SystemClock.elapsedRealtime();
        buildShell();show(Screen.HOME);
        // A cold start asks who's riding, unless a ride was left unfinished (it comes back paused, still that rider's).
        if(rider.isEmpty() || (RideService.lastUsedAt<0 && !unfinishedCheckpoint()))askRider();
        Intent arrival=getIntent();
        Preview.route(this,arrival); // debug builds only
        if(arrival.getBooleanExtra(FROM_VIDEO,false))ui.post(()->{if(getIntent()==arrival)videoResult(arrival);});
    }
    private boolean unfinishedCheckpoint(){return RideService.unfinishedCheckpoint(this);}
    @Override protected void onStart(){
        super.onStart();bound=bindService(new Intent(this,RideService.class),serviceConnection,BIND_AUTO_CREATE);
        if(livePulse!=null)livePulse.resume();if(bar!=null)bar.hold(false);
        music.startPolling();
        GymSync.get(this).listen(gymChanged);
        GymSync.get(this).request();
    }
    @Override public void onWindowFocusChanged(boolean focused){
        super.onWindowFocusChanged(focused);
        if(focused && !keyboardUp)Studio.fullScreen(getWindow());
    }
    @Override protected void onResume(){
        super.onResume();if(resumedOnce)show(screen);resumedOnce=true;foreground=true;lastTouch=SystemClock.elapsedRealtime();armRide();
    }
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
        if(bound){unbindService(serviceConnection);bound=false;}rideService=null;
        GymSync.get(this).stopListening(gymChanged);
        // The music keeps playing (and being read) behind a box or another app. Endless pulses would keep ticking 60 times a
        // second there too (Android 10 runs animators for stopped activities).
        if(livePulse!=null)livePulse.pause();if(bar!=null)bar.hold(true);
        super.onStop();
    }
    @Override protected void onDestroy(){destroyed=true;if(shell==this)shell=null;if(bar!=null)bar.stop();if(music!=null)music.destroy();super.onDestroy();}
    /** The home button while the app is open goes to Home, as any home screen does; a ride carries on. The wake return keeps the screen. */
    @Override protected void onNewIntent(Intent intent){
        super.onNewIntent(intent);setIntent(intent);
        if(Preview.route(this,intent))return; // debug builds only
        if(intent.getBooleanExtra(FROM_VIDEO,false)){if(bar!=null)videoResult(intent);return;}
        if(bar==null || !BikeHome.isHomeIntent(intent) || intent.getBooleanExtra(BikeHome.WAKE,false))return;
        hideKeyboard();if(edges!=null)edges.close();
        if(screen!=Screen.HOME){show(Screen.HOME);}
    }
    private Boolean screenKept;
    /** The screen stays on through a ride, until the bike is left alone (ScreenSleep). In the lobby the bike's own display sleep applies: a home screen mustn't keep the bike awake all day. */
    private void keepScreenOn(boolean on){
        if(Boolean.valueOf(on).equals(screenKept))return;screenKept=on;
        if(on)getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);else getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }
    private int savedFromWatch,discardedFromWatch;
    @Override public void rideChanged(){
        if(rideService==null)return;
        // The watch's End saved the ride, exactly as the end sheet's Save would: show it the same way when this screen is in front.
        if(rideService.savedFromWatch!=savedFromWatch){savedFromWatch=rideService.savedFromWatch;if(foreground){rideSaved();notice("Ride saved from the watch");}}
        if(rideService.discardedFromWatch!=discardedFromWatch){discardedFromWatch=rideService.discardedFromWatch;if(foreground)notice("Ride discarded from the watch");}
        active=rideService.engine.active;accumulatedMs=rideService.engine.durationMs;
        workJoules=rideService.engine.workJoules;measuredMs=rideService.engine.measuredMs;distanceMeters=rideService.engine.distanceMeters;
        latest=rideService.latest;connection=rideService.status;rideMode=rideService.rideMode;
        rideLabel=rideService.rideLabel;
        boolean riderChanged=!rider.equals(rideService.rider);rider=rideService.rider;
        liveTotal=RaceMath.liveScore(defaultMetric(),rideService.engine);
        int state=active?1:accumulatedMs>0?2:0;
        if(riderChanged)resetRiderView();
        if(riderChanged || (state!=rideState && (screen==Screen.HOME || screen==Screen.WATCH))){rideState=state;show(screen);}
        rideState=state;refreshLive();
        long now=SystemClock.elapsedRealtime();
        if(state!=0){lastTouch=now;if(picker!=null){RiderPicker.close(picker);picker=null;armRide();}} // a ride already under way is that rider's
        else if(foreground && picker==null && now-lastTouch>=RiderRules.IDLE_MS)askRider(); // left in front, untouched and not riding
        if(rideService.autoStarts!=seenAutoStarts){seenAutoStarts=rideService.autoStarts;RiderPicker.banner(this,u,stage,14,rideService,RiderRules.bannerLeft(rideService.autoStartAt,now),null);}
    }
    private void resetRiderView(){
        selectedRideId=null;pendingToast=null;boardMetric=defaultMetric();boardPeriod=Leaderboard.Period.MONTH;
    }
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
            armRide();
        });
    }
    int dp(float v){return u.dp(v);}
    boolean riding(){return active || accumulatedMs>0;}
    private Leaderboard.Metric defaultMetric(){
        return Household.profiles().raceMetric(rider);
    }
    private boolean hasPair(){
        return Household.pair().contains(rider) && Household.riders().containsAll(Household.pair());
    }

    // ---------------------------------------------------------------- Shell
    private void buildShell(){
        root=new FrameLayout(this);root.setBackgroundColor(BG);
        LinearLayout frame=u.column();root.addView(frame,new FrameLayout.LayoutParams(-1,-1));
        stage=new FrameLayout(this);frame.addView(stage,new LinearLayout.LayoutParams(-1,0,1));
        LinearLayout page=u.column();stage.addView(page,new FrameLayout.LayoutParams(-1,-1));
        LinearLayout navigation=u.row();
        navigation.setPadding(u.m(54),0,u.m(48),0);
        tabs=new HorizontalScrollView(this);
        tabs.setHorizontalScrollBarEnabled(false);
        tabs.setOverScrollMode(View.OVER_SCROLL_NEVER);
        navigation.addView(tabs,new LinearLayout.LayoutParams(0,-2,1));
        navigation.addView(topRight(),Ui.wrap());
        u.shellLayer(navigation);
        page.addView(navigation,new LinearLayout.LayoutParams(-1,u.m(Studio.NAV)));
        body=new FrameLayout(this);page.addView(body,new LinearLayout.LayoutParams(-1,0,1));
        content=new FrameLayout(this);u.shellLayer(content);body.addView(content,new FrameLayout.LayoutParams(-1,-1));
        // Outside content, which show() clears: the music page lives as long as the app so it keeps playing on every screen.
        music=new MusicPlayer(this);music.listener=this::musicChanged;body.addView(music.host,new FrameLayout.LayoutParams(-1,-1));
        bar=new RideBar(this,new RideBar.Actions(){
            public void toggle(){toggleRide();}
            public void menu(){openMenu();}
            public void heart(){heartSettings();}
        });
        u.shellLayer(bar);
        // Auto resistance: its chip sits in the Ride bar only while Auto is on (settings: the Ride sheet and the Control Center).
        resistanceControl=new ResistanceControl(this,u,()->rideService);bar.resistanceChip(resistanceControl);
        frame.addView(bar,new LinearLayout.LayoutParams(-1,-2));
        // The music side tab and its panel (and the race panel, opened from More or Home) cover the whole shell.
        edgeLayer=new FrameLayout(this);root.addView(edgeLayer,new FrameLayout.LayoutParams(-1,-1));
        snack=u.text("",T_BODY,TEXT,SEMIBOLD);snack.setBackground(u.outline(SURFACE,RULE,R_PANEL));snack.setPadding(u.m(32),u.m(20),u.m(32),u.m(20));snack.setVisibility(View.GONE);
        FrameLayout.LayoutParams sp=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL);sp.bottomMargin=u.m(150);root.addView(snack,sp);
        // Milestone toasts: the snack's look, at the top centre, with a line glyph in the milestone's colour.
        toast=u.text("",T_SUBHEAD,TEXT,SEMIBOLD);toast.setBackground(u.outline(SURFACE,RULE,R_PANEL));toast.setPadding(u.m(32),u.m(20),u.m(32),u.m(20));
        toast.setCompoundDrawablePadding(u.m(14));toast.setGravity(Gravity.CENTER_VERTICAL);toast.setElevation(u.dp(8));toast.setVisibility(View.GONE);
        FrameLayout.LayoutParams tp=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);tp.topMargin=u.m(24);root.addView(toast,tp);
        setContentView(root);
        edges=EdgeDrawers.install(this,u,edgeLayer,new EdgeDrawers.Host(){
            public RideService ride(){return rideService;}
            public void go(Screen s){hideKeyboard();show(s);}
        },true);
        // While the on-screen keyboard is up (signing in to a service), give the page the bar's space.
        root.getViewTreeObserver().addOnGlobalLayoutListener(()->{
            android.graphics.Rect r=new android.graphics.Rect();root.getWindowVisibleDisplayFrame(r);
            boolean up=root.getRootView().getHeight()-r.bottom>dp(200);
            if(up!=keyboardUp){keyboardUp=up;updateBar();if(!up && hasWindowFocus())Studio.fullScreen(getWindow());}
        });
    }
    private boolean keyboardUp;
    /** The bar steps aside while typing; the music tab also stays off the Music screen (its player is right there). */
    private void updateBar(){
        boolean hide=keyboardUp;
        if(bar!=null){bar.setVisibility(hide || (screen==Screen.HOME && !riding())?View.GONE:View.VISIBLE);bar.screen(screen.name());}
        if(edges!=null)edges.setVisible(!hide && screen!=Screen.MUSIC);
    }
    int padL(){return u.m(Studio.EDGE);}
    int padR(){return u.m(Studio.EDGE);}

    private LinearLayout topRight(){
        LinearLayout r=u.row();
        statusRow=u.row();statusRow.setPadding(u.m(16),u.m(22),u.m(16),u.m(22));
        statusDot=new View(this);GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(IDLE);statusDot.setBackground(d);
        statusRow.addView(statusDot,new LinearLayout.LayoutParams(u.m(8),u.m(8)));statusRow.addView(u.space(10));
        statusLabel=u.text("",sp(20),SECONDARY,REGULAR);statusLabel.setSingleLine(true);
        statusLabel.setMaxWidth(u.m(265));statusLabel.setEllipsize(android.text.TextUtils.TruncateAt.END);
        statusRow.addView(statusLabel);
        statusRow.addView(Studio.gap(u,18));
        statusRow.addView(u.glyph(R.drawable.ic_controls,TEXT,32));
        statusRow.setContentDescription("Control Center");u.tappable(statusRow,12,this::openControlCenter);
        r.addView(statusRow);r.addView(u.space(14));r.addView(u.rule(),new LinearLayout.LayoutParams(1,u.m(34)));r.addView(u.space(20));
        riderButton=u.row();riderButton.setPadding(u.m(8),u.m(12),u.m(16),u.m(12));r.addView(riderButton);
        return r;
    }
    /** The status in words: a problem with the watch link or the ride's storage first, otherwise the bike's own state. */
    private void status(boolean fresh){
        int color=bikeColor(fresh);String words=bikeWords(fresh);
        boolean watchTrouble=rideService!=null && Household.profiles().slot(rider)>=0 && house.watchLink() && rideService.watchProblem;
        String watchNotice=rideService==null?"":rideService.workoutWatchNotice();
        String storageNotice=rideService==null?"":rideService.workoutStorageNotice();
        if(!storageNotice.isEmpty()){color=WARN;words=storageNotice;}
        else if(!watchNotice.isEmpty()){color=WARN;words=watchNotice;}
        else if(watchTrouble){color=WARN;String w=rideService.watchStatus;words=w!=null && !w.isEmpty() && w.length()<=28?w:"Watch unavailable";} // "Bluetooth is off"
        setText(statusLabel,words);
        statusRow.setContentDescription("Control Center · "+words);
        if(!Integer.valueOf(color).equals(statusDot.getTag())){statusDot.setTag(color);((GradientDrawable)statusDot.getBackground()).setColor(color);}
    }
    /** The rider: avatar, name and, in the lobby, the switch glyph. Lobby: who's riding. Riding: the Ride sheet (Switch rider is there). */
    private void buildRider(){
        riderButton.removeAllViews();boolean riding=riding();
        TextView avatar=u.avatar(rider,32);riderButton.addView(avatar);riderButton.addView(u.space(14));
        TextView name=u.riderLabel(rider,sp(22));
        name.setMaxWidth(u.m(230));
        riderButton.addView(name);
        if(!riding){riderButton.addView(u.space(14));riderButton.addView(u.glyph(R.drawable.ic_expand_more,SECONDARY,19));}
        riderButton.setContentDescription("Riding as "+riderName(rider));
        u.tappable(riderButton,24,()->{if(riding())openMenu();else askRider();});
    }
    // ---------------------------------------------------------------- Navigation
    void show(Screen next){
        long began=SystemClock.elapsedRealtime();
        boolean moved=next!=screen;
        if(moved && edges!=null)edges.close(); // a drawer belongs to the screen it was opened over
        screen=next;
        if(livePulse!=null){livePulse.cancel();livePulse=null;}
        liveClock=liveState=liveDistance=liveWork=liveAverage=liveRace=liveGoal=liveGoalNote=liveHeart=liveHeartSource=liveMine=watchPreview=null;
        liveDot=null;effortTotals=null;recentPower=null;liveRing=null;liveZoneRow=null;
        if(shownProfiles!=Household.profiles()){
            shownProfiles=Household.profiles();standingsHistory=null;
        }
        refreshSaved();
        long standingsDone=SystemClock.elapsedRealtime();
        if(moved || tabs.getChildCount()==0){
            tabs.removeAllViews();
            tabs.addView(Studio.tabs(this,screen),new FrameLayout.LayoutParams(-2,-2));
        }
        buildRider();
        long chromeDone=SystemClock.elapsedRealtime();
        homeScreen=null;
        updateBar();
        content.removeAllViews();
        View page;
        switch(next){
            case WATCH:page=WatchScreen.build(this);break;
            case MUSIC:{
                music.open(MusicPlayer.YT_MUSIC);MusicScreen.toolbar(this);page=new View(this);break; // the player itself is music.host, above content
            }
            case BOARD:page=BoardScreen.build(this);break;
            case HISTORY:page=HistoryScreen.build(this);break;
            case APPS:page=AppsScreen.build(this);break;
            default:page=home();
        }
        long pageDone=SystemClock.elapsedRealtime();
        content.addView(page,new FrameLayout.LayoutParams(-1,-1));
        if(moved && Ui.motion()){page.setAlpha(0f);page.animate().alpha(1f).setDuration(220).start();}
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
        snack.setText(message);snack.setVisibility(View.VISIBLE);snack.setAlpha(0f);snack.setTranslationY(dp(20));
        snack.animate().alpha(1f).translationY(0).setInterpolator(Ui.EASE).setDuration(220).start();
        ui.removeCallbacks(hideSnack);ui.postDelayed(hideSnack,3200);
    }
    private final Runnable hideSnack=()->snack.animate().alpha(0f).translationY(dp(12)).setDuration(200).withEndAction(()->snack.setVisibility(View.GONE)).start();
    /** A real milestone, at the top centre for three seconds. */
    private void toast(String message,int icon,int color){
        toast.setText(message);toast.setCompoundDrawablesRelativeWithIntrinsicBounds(u.icon(icon,color),null,null,null);toast.setVisibility(View.VISIBLE);
        if(Ui.motion()){toast.setAlpha(0f);toast.setTranslationY(-dp(18));toast.animate().alpha(1f).translationY(0).setInterpolator(Ui.EASE).setDuration(260).start();}else toast.setAlpha(1f);
        ui.removeCallbacks(hideToast);ui.postDelayed(hideToast,3000);
    }
    private final Runnable hideToast=()->{if(!Ui.motion()){toast.setVisibility(View.GONE);return;}toast.animate().alpha(0f).translationY(-dp(12)).setDuration(220).withEndAction(()->toast.setVisibility(View.GONE)).start();};
    /** Now playing lives in the music drawer and the Ride sheet; they follow along. */
    private void musicChanged(){if(edges!=null)edges.update();}

    // ---------------------------------------------------------------- Live state
    private void refreshLive(){
        if(bar==null)return;
        if(shownProfiles!=Household.profiles()){show(screen);return;}
        boolean nowRiding=riding();keepScreenOn(nowRiding && !ScreenSleep.asleep());
        if(shellRiding==null || nowRiding!=shellRiding){shellRiding=nowRiding;buildRider();}
        bar.update();
        boolean fresh=latest!=null && latest.fresh();
        if(homeScreen!=null)homeScreen.update(fresh);
        // The riding hero.
        if(liveClock!=null){
            setText(liveClock,Ui.clock(accumulatedMs));
            setText(liveState,((active?"Recording":"Paused")+" · "+rideKind()).toUpperCase(Locale.ROOT));
            ((GradientDrawable)liveDot.getBackground()).setColor(active?RED:GOLD);
            if(active && livePulse==null)livePulse=Ui.pulse(liveDot);else if(!active && livePulse!=null){livePulse.cancel();livePulse=null;liveDot.setAlpha(1f);}
            boolean measured=measuredMs>0;
            effortTotals.setVisibility(measured?View.VISIBLE:View.INVISIBLE);
            setUnit(liveDistance,measured?Ui.miles(distanceMeters):"—","mi");
            setUnit(liveWork,measured?String.format(Locale.US,"%.0f",workJoules/1000.0):"—","kJ");
            setUnit(liveAverage,measured?String.format(Locale.US,"%.0f",workJoules/(measuredMs/1000.0)):"—","avg W");
            CharSequence race=raceLine(rider,monthTotals,liveTotal);
            if(!race.toString().contentEquals(liveRace.getText()))liveRace.setText(race);
        }
        if(recentPower!=null)recentPower.update(rideService,accumulatedMs);
        if(liveMine!=null){
            long total=monthTotals.getOrDefault(rider,0L)+liveTotal;
            boolean points=defaultMetric()==Leaderboard.Metric.POINTS;
            setUnit(liveMine,points?ZoneScore.text(total):RaceMath.miles(total),points?"pts":"mi");
        }
        showHeart();
        if(watchPreview!=null)WatchScreen.preview(this,watchPreview,fresh);
        if(liveRing!=null)goalRing();
        status(fresh); // the top right's status, in words
        if(resistanceControl!=null)resistanceControl.update();
        milestones();
        long now=SystemClock.elapsedRealtime();if(edges!=null && now-lastEdges>=900){lastEdges=now;edges.update();}
    }
    /** A number with its unit in quieter type (the riding hero's stats). */
    private void setUnit(TextView t,String value,String unit){
        if(t==null || value.equals(t.getTag()))return;t.setTag(value);
        t.setText("—".equals(value)?value:Ui.withUnit(value,unit,sp(22),MEDIUM));t.setTextColor("—".equals(value)?IDLE:TEXT);
    }
    /** What kind of ride this is, in a couple of words: the show, a scenic ride or a free ride. */
    String rideKind(){
        if("watch".equals(rideMode))return rideLabel.isEmpty()?"Watch mode":rideLabel;
        if("scenic".equals(rideMode))return rideLabel.isEmpty()?"Scenic ride":rideLabel;
        return "Free ride";
    }
    /** This month's standings, including this ride so far. */
    static CharSequence raceLine(String rider,Map<String,Long> saved,long live){
        boolean points=Household.profiles().raceMetric(rider)==Leaderboard.Metric.POINTS;
        RaceMath.Standing st=RaceMath.standing(rider,saved,live,points);
        android.text.SpannableStringBuilder b=new android.text.SpannableStringBuilder();
        switch(st.kind){
            case BEHIND:gold(b,st.amount(st.toPass()));b.append(" to pass ").append(riderName(st.rival));break;
            case PASSING:case LEAD:gold(b,st.amount(st.lead()));b.append(" ahead of ").append(riderName(st.rival));break;
            case TIED:b.append("Tied with ").append(riderName(st.rival));break;
            case SOLO:gold(b,st.amount(st.mine()));b.append(" this month");break;
            default:b.append("Monthly standings");
        }
        return b;
    }
    private static void gold(android.text.SpannableStringBuilder b,String s){
        int from=b.length();b.append(s);
        b.setSpan(new android.text.style.ForegroundColorSpan(GOLD),from,b.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
        b.setSpan(new android.text.style.TypefaceSpan(Ui.face(SEMIBOLD)),from,b.length(),android.text.Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
    }
    /** The bike's state in plain words (the lobby bar says it; the status pill shows its colour). */
    String bikeWords(boolean fresh){
        if(rideService!=null && rideService.simulatedReadings)return "Simulated bike";
        if(fresh)return "Bike connected";
        if(connection.equals("Bike connected") || connection.startsWith("Connecting"))return "Waiting for bike";
        if(connection.equals("This device is not a connected Bike+"))return "No Bike+ sensors";
        return "Bike offline";
    }
    int bikeColor(boolean fresh){
        if(rideService!=null && rideService.simulatedReadings)return WARN;
        if(fresh)return GOOD;
        if(connection.equals("Bike connected") || connection.startsWith("Connecting"))return WARN;
        return connection.equals("This device is not a connected Bike+")?IDLE:GOLD;
    }
    /** Settings changed in a panel: redraw the shell and the open Control Center now rather than on the next tick. */
    void refreshShell(){refreshLive();if(controlRefresh!=null)controlRefresh.run();}
    /** Saved standings behind the race line and the milestone toasts; this ride's numbers are added live, never merged. */
    private void refreshSaved(){
        long now=System.currentTimeMillis();
        goalMinutes=house.goalMinutes(rider);
        String history=prefs.getString("history","[]");
        if(history.equals(standingsHistory) && rider.equals(standingsRider) && now>=standingsAt && now<standingsUntil)return;
        standingsRides=Household.scores(history);
        Leaderboard.Metric metric=defaultMetric();
        monthEntries=Leaderboard.calculate(standingsRides,Household.boardFor(rider),metric,Leaderboard.Period.MONTH,now,
                ChallengeCenter.monthBonus(this,now));
        monthTotals.clear();
        for(Leaderboard.Entry e:monthEntries)monthTotals.put(e.rider,metric.score(e));
        weekSavedMs=0;
        for(Leaderboard.Entry e:Leaderboard.calculate(standingsRides,Household.riders(),Leaderboard.Metric.TIME,Leaderboard.Period.WEEK,now)){
            if(e.rider.equals(rider)){weekSavedMs=e.durationMs;break;}
        }
        // Invalidate at the next calendar day, or earlier if a ride with a future completion time becomes eligible before then.
        standingsUntil=HomeTime.start(HomeTime.day(now).plusDays(1));
        for(Leaderboard.Ride ride:standingsRides)if(ride.completedAtMs>now)standingsUntil=Math.min(standingsUntil,ride.completedAtMs);
        standingsHistory=history;standingsRider=rider;standingsAt=now;
    }
    /** Toasts only for real numbers crossing a line while this screen watched: a whole mile, the weekly goal, passing the other rider. */
    private void milestones(){
        if(!riding() || !foreground){milestoneMeters=-1;return;}
        double meters=measuredMs>0?distanceMeters:0;
        if(milestoneMeters<0 || !rider.equals(milestoneRider)){milestoneMeters=meters;milestoneTotal=liveTotal;milestoneMs=accumulatedMs;milestoneRider=rider;return;}
        String passed=Milestones.passed(rider,monthTotals,milestoneTotal,liveTotal,defaultMetric()==Leaderboard.Metric.POINTS);int mile=Milestones.mileReached(milestoneMeters,meters);
        if(passed!=null)pendingToast="You just passed "+riderName(passed);
        else if(Milestones.goalReached(goalMinutes,weekSavedMs,milestoneMs,accumulatedMs))pendingToast="Weekly goal reached";
        else if(mile>0)pendingToast=mile==1?"1 mile":mile+" miles";
        milestoneMeters=meters;milestoneTotal=liveTotal;milestoneMs=accumulatedMs;
        long now=SystemClock.elapsedRealtime();
        if(pendingToast!=null && Milestones.toastDue(lastToastAt,now)){
            String m=pendingToast;pendingToast=null;lastToastAt=now;
            if(m.startsWith("You just passed"))toast(m,R.drawable.ic_trophy,GOLD);else if(m.startsWith("Weekly"))toast(m,R.drawable.ic_flag,GOOD);else toast(m,R.drawable.ic_bike,ACCENT);
        }
    }
    void heartSettings(){HeartSheet.show(this,u,rideService,this::findStrap);}
    /** Lists nearby Bluetooth heart rate straps so the current rider can pick theirs once. */
    void findStrap(){
        if(rideService==null)return;
        if(checkSelfPermission(android.Manifest.permission.ACCESS_FINE_LOCATION)!=android.content.pm.PackageManager.PERMISSION_GRANTED){
            requestPermissions(new String[]{android.Manifest.permission.ACCESS_FINE_LOCATION},802);return;
        }
        android.location.LocationManager lm=(android.location.LocationManager)getSystemService(LOCATION_SERVICE);
        if(lm!=null && !lm.isLocationEnabled()){
            u.sheet("Turn on Location to find straps","Android only lets apps discover Bluetooth heart rate straps while Location is on. This app doesn’t use your location.")
                .action("Cancel",Style.SECONDARY,null,true)
                .action("Open Location settings",Style.PRIMARY,()->{try{startActivity(new Intent(android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS));}catch(RuntimeException e){notice("Location settings aren’t available on this tablet");}},true).show();
            return;
        }
        String who=rider;
        Ui.Sheet s=u.sheet("Looking for heart rate straps","Wear the strap (wet the pads) so it wakes up. Tap yours when it appears.");
        LinearLayout list=u.column();s.body.addView(u.space(24));s.body.addView(list);
        TextView state=u.caption("Searching…");list.addView(state);
        Runnable[] stop={null};
        stop[0]=HeartMonitor.find(this,new HeartMonitor.Found(){
            public void found(String address,String name){
                state.setText("Tap your strap:");
                LinearLayout r=u.listRow(name,null,null,()->{house.setStrap(who,address,name);if(rideService!=null)rideService.heartSettingsChanged();s.dialog.dismiss();notice("Paired "+name+" with "+riderName(who));});
                list.addView(u.divider());list.addView(r);
            }
            public void finished(String problem){if(problem!=null)state.setText(problem);else if(list.getChildCount()>1)state.setText("Tap your strap:");}
        });
        s.dialog.setOnDismissListener(d->{if(stop[0]!=null)stop[0].run();});
        s.action("Cancel",Style.SECONDARY,null,true).show(600);
    }
    WatchGate watchRule(String who){return new WatchGate(house.watchMinRpm(who),house.watchMinWatts(who),house.watchDelay(who));}
    /** Opens a streaming service inside the current cycling session. */
    void openWatch(String service){
        startVideo(new Intent(this,WatchActivity.class).putExtra("service",service));
    }
    /** A typed video link in Watch mode (YouTube links open as YouTube). Same rules as a service. */
    void openLink(String url){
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
        if(!VideoBox.supported(this)){notice("This tablet doesn’t offer picture-in-picture");return;}
        startVideo(new Intent(this,WatchActivity.class).putExtra("service",service).putExtra("box",true));
    }
    /**
     * Watch mode has its own sound, so the music pauses first (its "Keep music playing" brings it back
     * for this visit). It isn't resumed afterwards. A video box already open closes: one video at a time.
     */
    @Override public void startActivityForResult(Intent intent,int request,Bundle options){
        ComponentName c=intent.getComponent();String target=c==null?"":c.getClassName();
        // A result can't cross into the video screens' own task: they hand back through fromVideo instead. (Plain startActivity
        // comes through here too, with request -1, and goes straight on.)
        if(request>=0 && target.equals(WatchActivity.class.getName())){startVideo(intent);return;}
        super.startActivityForResult(intent,request,options);
    }
    /**
     * Watch mode and Scenic open in their own ordinary task (affinity ".video", one task per screen, kept out of Recents).
     * As the bike's home app this shell's task is a home task, and Android allows picture-in-picture only for ordinary ones: in
     * here they could never pop out. They report back through {@link #fromVideo}, since results don't cross tasks.
     */
    void startVideo(Intent intent){
        ComponentName c=intent.getComponent();String target=c==null?"":c.getClassName();
        if(target.equals(WatchActivity.class.getName())){
            if(music!=null)music.pause();
            VideoBox.close();
        }
        startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK|Intent.FLAG_ACTIVITY_MULTIPLE_TASK));
    }
    /** Marks an intent to this shell carrying what a video screen (Watch mode, Scenic) asks for as it leaves. */
    static final String FROM_VIDEO="app.homegym.bike.fromVideo";
    /**
     * A video screen leaving full screen hands back to this shell: brings it in front and, with
     * {@code data}, does what the screen asked: go to a screen, open a service (in a box or not), or show the ride just saved or
     * discarded.
     */
    static void fromVideo(Activity from,Intent data){
        // Android may replace an ordinary shell with its Home-alias instance. Deliver
        // the destination with that launch, never to a cached instance that may die.
        Intent i=BikeHome.isDefault(from)?BikeHome.homeIntent().setPackage(from.getPackageName()):new Intent(from,MainActivity.class);
        i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK).putExtra(FROM_VIDEO,true);
        if(data!=null)i.putExtras(data);
        try{from.startActivity(i);}catch(RuntimeException ignored){}
    }
    static void setText(TextView view,String value){if(view!=null && !value.contentEquals(view.getText()))view.setText(value);}

    // ---------------------------------------------------------------- Ride actions
    void toggleRide(){
        if(rideService==null)return;
        if(rideService.engine.active)rideService.userPause();else rideService.userResume("free");
    }
    private final EndRide.Done ended=new EndRide.Done(){
        public void saved(){rideSaved();}
        public void discarded(){show(screen);notice("Ride discarded");}
        public void failed(){notice("Ride could not be saved; it remains paused");}
    };
    /** The Ride sheet, pulled up from the Ride bar: the ride, every screen and Watch service, and the music. */
    void openMenu(){
        if(rideService==null){notice("Ride service is starting…");return;}
        hideKeyboard();
        RideMenu.show(this,u,rideService,new RideMenu.Callbacks(){
            public void go(Screen s){show(s);}
            public void watch(String service){openWatch(service);}
            public void toggle(){toggleRide();}
            public Screen here(){return screen;}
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
     * The Control Center's Watch link tile. The link is on by default and starts by itself; a tap turns it off, or back on.
     * When it's on but can't run, a tap fixes what's missing: Bluetooth itself.
     */
    void toggleWatch(){
        if(rideService==null)return;
        if(house.watchLink() && rideService.watchEnabled()){rideService.setWatchLink(false);refreshShell();return;}
        if(!WatchLink.bluetoothOn(this)){
            house.setWatchLink(true);
            try{startActivity(new Intent(android.bluetooth.BluetoothAdapter.ACTION_REQUEST_ENABLE));}catch(RuntimeException e){notice("Turn on Bluetooth in the bike’s settings");}
            refreshShell();return; // WatchLink starts the link as soon as Bluetooth is on
        }
        rideService.setWatchLink(true);refreshShell();
    }
    private void rideSaved(){selectedRideId=null;historySeen=prefs.getString("history","[]");show(Screen.HISTORY);notice("Ride saved");}
    /** Watch mode and Scenic can end the workout themselves, or send the rider elsewhere; show that here. */
    private void videoResult(Intent data){
        if(data==null || destroyed)return;
        if("saved".equals(data.getStringExtra("ride")))rideSaved();
        else if("discarded".equals(data.getStringExtra("ride"))){show(Screen.HOME);notice("Ride discarded");}
        // Their ride menu: go to a screen, or to another Watch service.
        String go=data.getStringExtra("go");
        if("WATCH".equals(go) && data.getStringExtra("service")!=null)openWatch(data.getStringExtra("service"));
        else if(go!=null)for(Screen s:Screen.values())if(s.name().equals(go)){show(s);}
    }
    void editGoal(){
        long current=house.goalMinutes(rider);
        Ui.Sheet sheet=u.sheet("Weekly goal","Monday to Sunday");
        EditText value=u.input("Minutes per week");value.setInputType(InputType.TYPE_CLASS_NUMBER);if(current>0)value.setText(Long.toString(current));
        sheet.body.addView(u.space(28));sheet.body.addView(value,new LinearLayout.LayoutParams(-1,dp(60)));sheet.body.addView(u.space(20));
        LinearLayout quick=u.row();
        for(int minutes:new int[]{60,90,120,150,180}){if(quick.getChildCount()>0)quick.addView(u.space(36));quick.addView(u.chip(minutes+" min",current==minutes,()->value.setText(Integer.toString(minutes))));}
        sheet.body.addView(quick);
        if(current>0)sheet.leading("Remove goal",Style.DANGER,()->{house.removeGoal(rider);show(screen);});
        sheet.action("Cancel",Style.SECONDARY,null,true);
        sheet.action("Save",Style.PRIMARY,()->{
            try{long minutes=Long.parseLong(value.getText().toString().trim());if(minutes<1||minutes>10080)throw new NumberFormatException();
                house.setGoal(rider,minutes);sheet.dialog.dismiss();show(screen);}
            catch(NumberFormatException e){value.setError("Enter 1–10,080 minutes");}
        },false);
        sheet.show(620);
    }
    /** Fund name and optional savings target for one rider's monthly winnings. */
    void editFund(String who){
        Ui.Sheet sheet=u.sheet(riderName(who)+"’s fund",null);
        EditText name=u.input("What it’s for");name.setText(house.fundName(who));
        EditText target=u.input("Savings target in dollars (optional)");target.setInputType(InputType.TYPE_CLASS_NUMBER);
        if(house.fundTarget(who)>0)target.setText(Long.toString(house.fundTarget(who)));
        sheet.body.addView(u.space(28));sheet.body.addView(name,new LinearLayout.LayoutParams(-1,dp(60)));sheet.body.addView(u.space(20));
        sheet.body.addView(target,new LinearLayout.LayoutParams(-1,dp(60)));
        sheet.action("Cancel",Style.SECONDARY,null,true);
        sheet.action("Save",Style.PRIMARY,()->{
            String n=name.getText().toString().trim();long t=0;
            if(n.isEmpty() || n.length()>40){name.setError("Use 1–40 characters");return;}
            try{String raw=target.getText().toString().trim();t=raw.isEmpty()?0:Long.parseLong(raw);if(t<0||t>1000000)throw new NumberFormatException();}
            catch(NumberFormatException e){target.setError("Enter a whole-dollar amount, or leave empty");return;}
            house.setFund(who,n,t);sheet.dialog.dismiss();show(screen);
        },false);
        sheet.show(620);
    }
    @Override public void onRequestPermissionsResult(int request,String[] permissions,int[] results){
        super.onRequestPermissionsResult(request,permissions,results);
        if(request==802){
            if(results.length==1 && results[0]==android.content.pm.PackageManager.PERMISSION_GRANTED)findStrap();
            else notice("Location permission is needed to find heart rate straps");
        }
    }
    /** When a prize month closes, celebrate its winner once on this device. */
    private void celebrateIfDue(){
        if(destroyed || picker!=null || !house.prizeOn(rider,System.currentTimeMillis()))return;
        List<Prize.Month> months=Prize.completed(house.scores(),Household.competitors(),house.prizeStart(),System.currentTimeMillis(),
                ChallengeCenter.bonus(this),house.monthlyDollars());
        if(months.isEmpty())return;
        Prize.Month last=months.get(0);String key="celebrated:"+last.month;
        if(last.winners.isEmpty() || prefs.getBoolean(key,false))return;
        prefs.edit().putBoolean(key,true).apply();
        String monthName=Ui.date(last.startMs+86400000L,"MMMM");
        String who=last.winners.size()>1?"It’s a tie":riderName(last.winners.get(0))+" wins "+monthName;
        StringBuilder detail=new StringBuilder();
        for(String w:last.winners)detail.append(detail.length()>0?"  ·  ":"").append("+").append(Ui.money(last.dollars.get(w))).append(" to ").append(riderName(w)).append("’s ").append(house.fundName(w)).append(" fund");
        Ui.Confetti burst=new Ui.Confetti(this);root.addView(burst,new FrameLayout.LayoutParams(-1,-1));
        Ui.Sheet s=u.sheet(who,detail+"\n"+BoardScreen.monthLine(last,Ui::riderName));
        TextView trophy=u.number(Ui.money(house.monthlyDollars()),N_HERO);trophy.setTextColor(GOLD);
        s.body.addView(u.space(24));s.body.addView(trophy,new LinearLayout.LayoutParams(-1,-2));Ui.pop(trophy);
        s.action("See the board",Style.SECONDARY,()->show(Screen.BOARD),true).action("Done",Style.PRIMARY,null,true).show(600);
    }

    // ---------------------------------------------------------------- Home
    private View home(){
        if(rider.isEmpty())return new View(this);
        if(!riding()){
            homeScreen=new HomeScreen(this,standingsRides,monthEntries,weekSavedMs,goalMinutes,hasPair());
            return homeScreen.page;
        }
        LinearLayout page=u.column();
        page.addView(rideHero(),new LinearLayout.LayoutParams(-1,0,1));
        page.addView(rideInsights(),new LinearLayout.LayoutParams(-1,u.m(284)));
        return page;
    }
    /** Time and effort at a glance. The bottom ride bar still owns all ride controls. */
    private View rideHero(){
        FrameLayout hero=Studio.scene(u,"coast");
        Studio.shade(hero,GradientDrawable.Orientation.TOP_BOTTOM,0xc8090b0f,0x98090b0f,0xea0b0c0e,BG);
        LinearLayout row=u.row();
        row.setPadding(padL(),u.m(10),padR(),0);
        LinearLayout words=u.column();
        LinearLayout state=u.row();
        liveDot=new View(this);GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(active?RED:GOLD);liveDot.setBackground(d);
        state.addView(liveDot,new LinearLayout.LayoutParams(u.m(12),u.m(12)));state.addView(u.space(12));
        liveState=u.eyebrow("");liveState.setTextColor(SECONDARY);
        liveState.setSingleLine(true);liveState.setEllipsize(android.text.TextUtils.TruncateAt.END);state.addView(liveState,Ui.weight(1));
        words.addView(state);
        liveClock=Ui.fit(u.number(Ui.clock(accumulatedMs),sp(212)),70);liveClock.setLetterSpacing(-.013f);
        words.addView(liveClock,new LinearLayout.LayoutParams(-1,u.m(236)));
        LinearLayout stats=u.row();stats.setGravity(Gravity.BOTTOM);
        liveDistance=u.number("—",N_STAT);liveWork=u.number("—",N_STAT);liveAverage=u.number("—",N_STAT);
        stats.addView(liveDistance);stats.addView(u.space(56));stats.addView(liveWork);stats.addView(u.space(56));stats.addView(liveAverage);
        effortTotals=stats;
        words.addView(stats,u.margins(new LinearLayout.LayoutParams(-2,-2),0,8,0,0));
        row.addView(words,new LinearLayout.LayoutParams(0,-2,1));
        row.addView(Studio.gap(u,60));
        row.addView(heartColumn(),new LinearLayout.LayoutParams(u.m(390),-2));
        row.addView(Studio.gap(u,90));
        // This week, with this ride's minutes in the ring.
        FrameLayout ring=new FrameLayout(this);
        liveRing=new Ui.Ring(this,u.m(18));ring.addView(liveRing,new FrameLayout.LayoutParams(-1,-1));
        LinearLayout mid=u.column();mid.setGravity(Gravity.CENTER_HORIZONTAL);
        liveGoal=u.number("0",N_RING);mid.addView(liveGoal,Ui.tight(liveGoal,.1f,Ui.wrap()));mid.addView(u.space(10));
        liveGoalNote=u.text("",sp(22),TERTIARY,MEDIUM);liveGoalNote.setGravity(Gravity.CENTER);mid.addView(liveGoalNote,Ui.wrap());
        ring.addView(mid,new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER));
        ring.setContentDescription(goalMinutes==0?"Set goal":"Edit this week’s goal");
        u.tappable(ring,100,this::editGoal);
        row.addView(ring,new LinearLayout.LayoutParams(u.m(300),u.m(300)));
        hero.addView(row,new FrameLayout.LayoutParams(-1,-1));
        goalRing();
        return hero;
    }
    /** Saved minutes this week plus this ride's, in the ring and under it. */
    private void goalRing(){
        long goal=goalMinutes;float[] arcs=RaceMath.goalArcs(goal,weekSavedMs,accumulatedMs);
        liveRing.set(arcs[0],arcs[1],riderColor(rider));
        setText(liveGoal,Long.toString(RaceMath.savedMinutes(weekSavedMs)+RaceMath.liveMinutes(accumulatedMs)));
        setText(liveGoalNote,goal>0?"of "+goal+" min this week":"min this week");
    }
    private View rideInsights(){
        LinearLayout cols=u.row();
        cols.setGravity(Gravity.TOP);
        cols.setPadding(padL(),u.m(28),padR(),u.m(50));
        View challenge=hasPair()?HomeScreen.challenge(this):null;
        LinearLayout power=u.column();
        TextView range=u.caption("");
        power.addView(HomeScreen.heading(u,"Power",range));
        power.addView(u.space(22));
        recentPower=new PowerStrip(this,range);
        power.addView(recentPower,new LinearLayout.LayoutParams(-1,u.m(108)));
        power.setPadding(0,0,u.m(54),0);
        cols.addView(power,new LinearLayout.LayoutParams(0,-1,challenge!=null?1.55f:1.95f));
        cols.addView(u.rule());
        LinearLayout race=u.column();
        race.setPadding(u.m(54),0,challenge==null?0:u.m(54),0);
        race.addView(HomeScreen.heading(u,Ui.date(System.currentTimeMillis(),"MMMM")+
                (hasPair()?" race":""),u.glyph(R.drawable.ic_chevron,TERTIARY,22)));
        race.addView(u.space(8));
        liveMine=Ui.fit(u.number("",sp(68)),23);
        race.addView(liveMine);
        race.addView(u.space(10));
        liveRace=u.text("",sp(23),SECONDARY,REGULAR);
        liveRace.setSingleLine(true);liveRace.setEllipsize(android.text.TextUtils.TruncateAt.END);
        race.addView(liveRace);
        u.tappable(race,12,()->{if(edges!=null && hasPair())edges.openRace();else show(Screen.BOARD);});
        cols.addView(race,new LinearLayout.LayoutParams(0,-1,1));
        if(challenge!=null){
            cols.addView(u.rule());
            challenge.setPadding(u.m(54),0,0,0);
            cols.addView(challenge,new LinearLayout.LayoutParams(0,-1,1.07f));
        }
        return cols;
    }

    /** Riding: heart rate (112 px), its zone as five short bars, and where it comes from (nothing while there's none). */
    private View heartColumn(){
        LinearLayout col=u.column();
        col.addView(HomeScreen.heading(u,"Heart rate",u.glyph(R.drawable.ic_chevron,TERTIARY,22)));col.addView(u.space(8));
        liveHeart=u.number("—",N_HERO);col.addView(liveHeart,Ui.tight(liveHeart,.1f,new LinearLayout.LayoutParams(-1,-2)));
        col.addView(u.space(20));
        LinearLayout zones=u.row();
        for(int i=0;i<5;i++){View z=new View(this);z.setBackground(u.shape(OUTLINE,2));if(i>0)zones.addView(u.space(4));zones.addView(z,new LinearLayout.LayoutParams(0,u.m(6),1));}
        liveZoneRow=zones;col.addView(zones,new LinearLayout.LayoutParams(-1,u.m(6)));
        col.addView(u.space(20));
        liveHeartSource=Studio.lines(u,"",22,SECONDARY,MEDIUM,1,17);col.addView(liveHeartSource);
        col.setContentDescription("Heart rate settings");u.tappable(col,12,this::heartSettings);
        return col;
    }
    private LinearLayout liveZoneRow;
    /** The five zone bars: zones up to the current one lit in their own colour, the rest dark. */
    static final int[] ZONE_LIT={0xff2a3a52,0xff2e7d5b,GOLD,ORANGE,ORANGE};
    private void showHeart(){
        if(liveHeart==null)return;
        boolean heard=rideService!=null && rideService.heartFresh();int z=HeartSheet.liveZone(rideService);
        String bpm=heard?RideText.sensor(rideService.heart.bpm):"—";
        String source=heard?rideService.heart.source:"";
        if(heard && (source==null || source.isEmpty()))source="your heart rate monitor";
        if(heard && HeartSheet.needsMax(rideService))source="Set your max heart rate for zones and points";
        if(liveHeartSource!=null && !source.equals(liveHeartSource.getTag())){
            liveHeartSource.setTag(source);
            setText(liveHeartSource,heard?source:"Connect a monitor");
        }
        String key=bpm+":"+z;if(key.equals(liveHeart.getTag()))return;liveHeart.setTag(key);
        liveHeart.setText(Ui.withUnit(bpm,heard?(z>0?"  bpm · zone "+z:"  bpm"):"  bpm",sp(28),REGULAR));
        liveHeart.setTextColor(heard?TEXT:IDLE);
        for(int i=0;i<5 && liveZoneRow!=null;i++)((GradientDrawable)liveZoneRow.getChildAt(i*2).getBackground()).setColor(heard && i<z?ZONE_LIT[i]:OUTLINE);
    }
}
