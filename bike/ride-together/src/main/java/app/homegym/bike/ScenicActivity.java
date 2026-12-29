package app.homegym.bike;

import android.app.Activity;
import android.content.*;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.net.Uri;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import org.json.JSONObject;
import org.mozilla.geckoview.AllowOrDeny;
import org.mozilla.geckoview.GeckoResult;
import org.mozilla.geckoview.GeckoSession;
import org.mozilla.geckoview.GeckoView;
import static app.homegym.bike.Ui.*;

/**
 * Scenic ride: a first-person cycling video on YouTube (its own mobile site, as Watch mode opens it) whose speed follows the
 * rider's cadence (ScenicRules): about 0.5× at easy spinning, 1× at their own "1×" cadence, up to 2× all-out, eased so it never
 * jitters, gliding to a stop when they stop. The video is pinned to fill the page above the ride deck, starts muted so Ride
 * Together's music plays on, and asks YouTube for a modest quality (480p; 360p in the box).
 *
 * It records like Watch mode, as mode "scenic" ("Scenic · <video title>" in History): pedaling (or Start) begins the ride,
 * changing activities keeps it active, and time comes only from RideService's clock, so seeking or changing the speed never adds ride
 * time. Pop out puts it in the video box (its own task, like Watch mode's), where the speed keeps following the pedaling and the
 * box's play/pause holds it. The box never starts, pauses or relabels a ride. No resistance or Auto resistance code here.
 *
 * The page is YouTube in the app's own browser engine (GeckoView: GeckoHost), with the shared web sign-ins; the video is driven
 * through the ridebridge extension's Scenic handlers (assets/ridebridge/scenic.js, via PageBridge).
 */
public final class ScenicActivity extends Activity implements RideService.Listener, VideoBox.Host, VideoScreen {
    static final String MODE="scenic";
    private static final long TICK_MS=250;
    private Ui u;private SharedPreferences prefs;private Household house;private String rider;
    private FrameLayout root;
    // The page: Ride Together's own browser engine. url, title and canGoBack follow the session's delegates.
    private GeckoView web;private GeckoSession session;private PageBridge bridge;
    private String pageUrl,pageTitle;private boolean canGoBack;
    /**
     * The ride's numbers along the bottom (RideDeck), as on the bike's own class screen, with the speed after them and this screen's
     * controls at its right end. The page sits above it, so it never covers YouTube's own controls, and it never folds.
     */
    private RideDeck deck;private RideDeck.Cell speedCell;private RideDeck.Controls controls;
    private TextView card,boxNote,qaState;
    private EdgeDrawers edges;
    private RideService ride;private boolean bound,attached,loaded,rendererGone,picking,switching;
    private final ScenicRules.Follower follower=new ScenicRules.Follower();
    private final ScenicRules.Calibrator calibrator=new ScenicRules.Calibrator();
    // What's open: a YouTube video (its ID, once known), a search, or the QA test video. seekOnce: the QA video's remembered place.
    private String videoId,videoTitle="",labelled;private boolean qa;private double seekOnce=-1;
    // The page's latest reading.
    private int pageVideos=-1;private boolean pagePlaying,pageMuted=true,pageAd,pagePinned;private double pageRate,at=-1,length;private String pageQuality="";
    private double rate,sent;private boolean fresh;private long cadence;
    private boolean full;private int ticks,seenAutoStarts,memoryLevel;
    private boolean musicPausedByUs;
    private FrameLayout picker;private Ui.Sheet chooser;
    // The video box: box (in it now), boxWant (its play/pause), leftBox (just expanded).
    private boolean box,boxWant=true,leftBox,memoryPaused,stopped;private long boxLeftAt=-1,boxTipUntil;private int layoutWaits;
    private final Handler ui=new Handler();
    private final EdgeDrawers.Host host=new EdgeDrawers.Host(){
        public RideService ride(){return attached?ride:null;}
        public void go(MainActivity.Screen screen){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("go",screen.name()));finish();}
    };
    private final ServiceConnection connection=new ServiceConnection(){
        public void onServiceConnected(ComponentName n,IBinder b){
            ride=((RideService.LocalBinder)b).service();watchEnd.from(ride.savedFromWatch,ride.discardedFromWatch,ride.failedFromWatch);
            if(!attached){attached=true;ride.addListener(ScenicActivity.this);}
            ui.removeCallbacks(tick);ui.post(tick);
            if(box)return; // a box is just video: the ride is left exactly as it is
            rules(true);
        }
        public void onServiceDisconnected(ComponentName n){ride=null;attached=false;}
    };

    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        if(GeckoHost.refuse(this)){finish();return;} // no web engine on the bike yet
        u=new Ui(this);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        prefs=getSharedPreferences("household",MODE_PRIVATE);house=new Household(prefs);rider=Household.current(prefs);
        root=new FrameLayout(this);root.setBackgroundColor(0xff000000);
        deck=new RideDeck(u,false);
        web=new GeckoView(this);web.setBackgroundColor(0xff000000);web.coverUntilFirstPaint(0xff000000);
        // The page sits above the deck, from the top of the screen: a pinned video fills that space, and YouTube's own pages
        // (search, an ad's Skip) stay reachable. YouTube's mobile site, as Watch mode opens it, with the same sign-in.
        session=GeckoHost.session(this,u,GeckoHost.WEB,false);configure(session);bridge=new PageBridge(session);web.setSession(session);
        root.addView(web,pageParams());
        buildDeck();
        edges=EdgeDrawers.install(this,u,root,host,false); // the month's race from the left edge, over the ride
        boxNote=WatchScreen.boxNote(u,root);
        Mixer.listen(mix);qaLast=new java.lang.ref.WeakReference<>(this);
        if(sound())pauseMusic(); // the rider keeps the video's sound: one sound at a time
        setContentView(root);immersive();
    }

    // ---------------------------------------------------------------- the ride (Watch mode's rules)
    /**
     * Opening or expanding a scenic video keeps the current cycling session; pedaling or Start begins one if needed.
     */
    private void rules(boolean first){
        boolean unfinished=ride.engine.active || ride.engine.durationMs>0;
        seenAutoStarts=ride.autoStarts;
        boolean ask=first && !unfinished && RiderRules.pickerDue(false,RideService.lastUsedAt,SystemClock.elapsedRealtime());
        if(ask){askRider();return;}
        if(!loaded && !pick(getIntent()))showChooser(); // what was chosen names the ride below
        if(ride.engine.active && takes())ride.startLabeled(MODE,rideTitle());
        labelled=rideTitle();
        if(loaded)arm();
    }
    /** The ride may take this route's name. Not while a class or a game is unfinished: then the video plays and the ride stays what it is. */
    private boolean takes(){return RideMenu.finishFirst(ride,MODE,rideTitle()).isEmpty();}
    private void arm(){if(takes())ride.arm(MODE,rideTitle());else ride.arm("free","");}
    private String rideTitle(){return ScenicRules.rideTitle(videoTitle);}
    /** The video's name arrived or changed (another video, chosen on YouTube's own page): the ride follows it. */
    private void relabel(){
        String t=rideTitle();if(t.equals(labelled) || box || ride==null || !attached)return;
        labelled=t;
        if(ride.engine.active && MODE.equals(ride.rideMode))ride.startLabeled(MODE,t);
        else if(MODE.equals(ride.armedMode()))ride.arm(MODE,t); // a paused or armed ride takes the name as it starts again
    }

    private void askRider(){
        if(picker!=null || ride==null)return;
        ride.disarm(MODE);
        picker=RiderPicker.show(this,u,root,this::riderChosen);
    }
    private void riderChosen(String name){
        picker=null;if(ride==null || !attached)return;
        if(!name.equals(ride.rider))ride.chooseRider(name);
        rider=ride.rider;
        if(!loaded && !pick(getIntent()))showChooser();
        if(loaded)arm();
    }
    /** Pause is the rider's own (pedaling won't undo it); Start and Resume ask the service, which may refuse another kind of ride. */
    private void togglePause(){
        if(ride==null || !attached)return;
        if(ride.engine.active)ride.userPause();
        else{arm();if(!ride.startArmed())return;}
        ui.removeCallbacks(tick);tick.run();
    }
    private final EndRide.Done ended=new EndRide.Done(){
        public void saved(){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("ride","saved"));finish();}
        public void discarded(){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("ride","discarded"));finish();}
        public void failed(){immersiveAfter(EndRide.notSaved(u));}
    };
    private void openMenu(){
        if(ride==null || !attached)return;
        immersiveAfter(RideMenu.show(this,u,ride,new RideMenu.Callbacks(){
            public void go(MainActivity.Screen screen){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("go",screen.name()));finish();}
            public void watch(String id){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("go","WATCH").putExtra("service",id));finish();}
            public void toggle(){togglePause();}
            public java.util.List<RideMenu.Act> acts(){return ScenicActivity.this.acts();}
            public void shown(Ui.Sheet s){immersiveAfter(s);}
            public void saved(){ended.saved();}
            public void discarded(){ended.discarded();}
            public void failed(){ended.failed();}
        }));
    }
    private final WatchEnd watchEnd=new WatchEnd();
    @Override public void rideChanged(){
        if(ride==null || !attached)return;
        String news=watchEnd.news(ride.savedFromWatch,ride.discardedFromWatch,ride.failedFromWatch);if(news!=null && !box)u.note(this,news); // under a box, the page in front says it
        if(!ride.rider.equals(rider)){
            boolean unfinished=ride.engine.active || ride.engine.durationMs>0;
            if(!box && !unfinished)remember(); // the old rider's place, before the new rider's takes over
            rider=ride.rider;follower.stop();
        }
        if(box){seenAutoStarts=ride.autoStarts;return;}
        if(ride.autoStarts!=seenAutoStarts){seenAutoStarts=ride.autoStarts;RiderPicker.banner(this,u,root,14,ride,RiderRules.bannerLeft(ride.autoStartAt,SystemClock.elapsedRealtime()),this::immersiveAfter);}
    }

    // ---------------------------------------------------------------- choosing and loading
    /** Opens what the intent asks for (a video, a category's search, where the rider left off, the QA video). False when it asks for nothing. */
    private boolean pick(Intent i){
        if(i==null)return false;
        ScenicScreen.Memory m=ScenicScreen.Memory.load(prefs,rider);
        String id=null,title="",search=null;double start=0;boolean isQa=false;
        if(BuildFlags.QA && i.getBooleanExtra("qa",false)){id="qa";isQa=true;}
        else if(i.getBooleanExtra("continue",false) && m!=null){id=m.id;title=m.title;isQa="qa".equals(id);}
        else if(i.getStringExtra("video")!=null){id=ScenicRules.videoId(i.getStringExtra("video"));title=i.getStringExtra("title");}
        else if(i.getStringExtra("query")!=null)search=ScenicRules.searchUrl(i.getStringExtra("query"));
        if(id==null && search==null)return false;
        if(id!=null && m!=null && id.equals(m.id)){start=isQa?(m.position>1 && m.position<m.length-1?m.position:0):m.resumeAt();if(title==null || title.isEmpty())title=m.title;}
        if(loaded)remember(); // the ride carries on; the video it leaves is remembered
        videoId=id;qa=isQa;videoTitle=title==null?"":title;
        if(videoTitle.isEmpty() && id!=null){ScenicRules.Video v=ScenicRules.curated(id);if(v!=null)videoTitle=v.title;}
        follower.stop();sent=-1;at=-1;length=0;pageVideos=-1;seekOnce=-1;
        if(isQa){seekOnce=start>0?start:-1;loadQa();}
        else if(id!=null)session.loadUri(ScenicRules.watchUrl(id,start)); // YouTube starts where the rider left off itself (t=)
        else session.loadUri(search);
        loaded=true;picking=false;
        if(ride!=null && attached && !box && picker==null){arm();relabel();}
        return true;
    }
    private void loadQa(){
        session.loadUri(WatchActivity.qaPage(this,"scenic.html","<!doctype html><html><head><meta name='viewport' content='width=device-width'><title>QA player check</title></head><body style='margin:0;background:#000'>"
            +"<video src='player_check.mp4' autoplay muted loop playsinline style='width:100%;height:100vh;display:block'></video></body></html>"));
    }
    /** The chooser over the ride: the pictures and their routes, a pasted link, where you left off, your 1× cadence. */
    private void showChooser(){
        if(chooser!=null && chooser.dialog.isShowing())return;
        Ui.Sheet s=ScenicScreen.panel(u);chooser=s;
        s.body.addView(ScenicScreen.chooser(this,u,prefs,rider,null,new ScenicScreen.Chooser(){
            public void pick(Intent i){picking=true;s.close(()->{if(!ScenicActivity.this.pick(i))picking=false;});}
            public void base(){picking=true;s.close(()->{picking=false;paceSheet();});} // not a leave: the chooser comes back after, while nothing is loaded
            public void close(){s.close(null);}
        }),new LinearLayout.LayoutParams(-1,-2));
        s.dialog.setOnDismissListener(d->{if(chooser==s)chooser=null;immersive();if(!loaded && !picking && !isFinishing())ui.post(()->{if(!loaded && !picking)leave();});});
        Studio.fullScreen(s.dialog.getWindow());s.show(); // it can open before the page has hidden Android's bars itself
    }
    /** The rider's 1× cadence, with what the bike reads now and the speed it plays. */
    private void paceSheet(){
        Ui.Sheet s=ScenicScreen.pace(this,u,prefs,rider,()->{BikeTelemetry.Sample now=ride==null?null:ride.latest;return now!=null && now.fresh()?now:null;},calibrator::suggestion);
        s.dialog.setOnDismissListener(d->{immersive();if(!loaded && !isFinishing())showChooser();}); // opened from the chooser before a video: back to it
    }

    // ---------------------------------------------------------------- following the pedaling
    private final Runnable tick=new Runnable(){public void run(){
        if(rendererGone || ride==null || session==null)return;
        long now=SystemClock.elapsedRealtime();
        BikeTelemetry.Sample s=ride.latest;fresh=s!=null && s.fresh();cadence=fresh?s.cadence:0;
        int base=ScenicScreen.base(prefs,rider);
        calibrator.add(now,fresh,cadence);
        rate=follower.step(now,fresh,cadence,base);
        boolean riding=ride.engine.active;
        // Full screen it moves only within a ride (as Watch mode's shows do); in the box, pedaling alone counts, never the ride.
        boolean play=rate>0 && picker==null && (box?boxWant:riding);
        double send=play?ScenicRules.quantize(rate):0;
        if(loaded){
            String url=pageUrl;follow(url);
            boolean pin=box || qa || ScenicRules.videoPage(url);
            String q=ticks%40==0?ScenicRules.quality(box,memoryLevel):"";
            float level=Mixer.effective(ScenicActivity.this,MixRules.Channel.VIDEO);
            float vol=MixRules.reapply(level,Mixer.touched(ScenicActivity.this,MixRules.Channel.VIDEO))?level:-1f;
            // Only to a connected page: ticks sent while a page loads would pile up for the next one. The speed is resent each tick.
            if(bridge.connected()){
                bridge.call("scenic.tick",PageBridge.args("rate",send,"muted",!sound(),"volume",(double)vol,"pin",pin,"min",qa?0:60,"quality",q),ScenicActivity.this::page);
            }
            sent=send;
        }
        if(box)boxNote(now,base);
        else if(ticks%2==0)show(base,riding);
        if(ticks%4==0)relabel();
        if(++ticks%40==0)remember(); // every ~10 s
        ui.postDelayed(this,TICK_MS);
    }};
    /** Follows YouTube's own navigation: another video chosen on its page becomes the one remembered, and names the ride. */
    private void follow(String url){
        if(!qa && ScenicRules.videoPage(url)){
            String id=ScenicRules.videoId(url);
            if(id!=null && !id.equals(videoId)){videoId=id;ScenicRules.Video v=ScenicRules.curated(id);videoTitle=v==null?"":v.title;at=-1;length=0;}
        }
        if(ticks%4==0 && (qa || ScenicRules.videoPage(url))){String t=ScenicRules.videoTitle(pageTitle);if(!t.isEmpty())videoTitle=t;}
    }
    /** The page's reading (scenic.tick): {videos, playing, rate, at, length, muted, ad, pinned, quality}. */
    private void page(Object raw){
        if(!(raw instanceof JSONObject) || isFinishing())return;
        JSONObject f=(JSONObject)raw;
        double r=f.optDouble("rate",0),a=f.optDouble("at",-1),l=f.optDouble("length",0);
        if(Double.isNaN(r) || Double.isNaN(a) || Double.isNaN(l))return;
        pageVideos=f.optInt("videos",0);pagePlaying=f.optBoolean("playing");pageRate=r;at=a;length=l;
        pageMuted=f.optBoolean("muted",true);pageAd=f.optBoolean("ad");pagePinned=f.optBoolean("pinned");pageQuality=f.optString("quality","");
        if(pageVideos>0 && seekOnce>=0){bridge.call("scenic.seekTo",PageBridge.args("at",Math.max(0,seekOnce)),null);seekOnce=-1;}
        full=box || pagePinned; // a pinned video: Back leaves rather than going back on YouTube's pages
    }
    /** The page: from the top of the screen down to the deck; the whole window in the video box. */
    private FrameLayout.LayoutParams pageParams(){FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,-1);p.bottomMargin=box?0:deck.barHeight();return p;}
    private void show(int base,boolean riding){
        boolean none=!riding && ride.engine.durationMs==0,auto=house.autoStart(),video=pageVideos>0;
        double shown=pagePlaying?pageRate:0;
        // The speed in the deck ("Ad" under it while YouTube plays one; the 1× cadence is a tap away).
        speedCell.set(video?ScenicRules.label(shown):"—",pagePlaying);
        speedCell.note(pageAd?"Ad":null,TERTIARY);
        // The big card only while a video is held (before the ride, a pause, the rider stopped): a few words, what rolls it again.
        String c=null;
        if(video && !pagePlaying && picker==null && !pageAd){
            if(none)c=auto?"Pedal to roll":"Tap Start";
            else if(!riding && ride.pausedByUser)c="Ride paused";
            else if(!riding)c=auto?"Pedal to resume":"Paused";
            else if(!fresh)c="No bike readings";
            else c="Pedal to roll";
        }
        MainActivity.setText(card,c==null?"":c);card.setVisibility(c==null?View.GONE:View.VISIBLE);
        deck.update(ride);
        controls.show(riding,none);
        if(qaState!=null)MainActivity.setText(qaState,"QA scenic "+qaState());
    }
    /** Playing now: ScreenSleep gives it longer before the screen goes dark. */
    @Override public boolean videoPlaying(){return pagePlaying;}
    @Override public boolean dispatchKeyEvent(KeyEvent e){
        if(e.getKeyCode()!=KeyEvent.KEYCODE_BACK || edges==null || !edges.isOpen())return super.dispatchKeyEvent(e);
        if(e.getAction()==KeyEvent.ACTION_UP)edges.back();
        return true;
    }

    // ---------------------------------------------------------------- sound: muted by default, so the music plays on
    private boolean sound(){return ScenicScreen.sound(prefs,rider);}
    private void toggleSound(){
        boolean on=!sound();ScenicScreen.setSound(prefs,rider,on);
        if(on)pauseMusic();
        else if(musicPausedByUs){MusicPlayer m=MusicPlayer.current();if(m!=null && m.loaded())m.play();musicPausedByUs=false;}
        if(ride!=null){ui.removeCallbacks(tick);tick.run();}
    }
    private void pauseMusic(){MusicPlayer m=MusicPlayer.current();if(m!=null && m.loaded() && m.playing){m.pause();musicPausedByUs=true;}}
    /** The mixer's Video level reaches the page at once (when the rider keeps the video's sound). */
    private final Mixer.Listener mix=()->{if(ride!=null && !rendererGone){ui.removeCallbacks(tick);tick.run();}};

    // ---------------------------------------------------------------- remembering
    /** Saves this rider's video and position (every ~10 s, leaving, and before another video). Never the search page or cookies. */
    private void remember(){
        if(!loaded || videoId==null || rendererGone)return;
        ScenicScreen.Memory old=ScenicScreen.Memory.load(prefs,rider);boolean same=old!=null && old.id.equals(videoId);
        boolean known=at>=0 && WatchResume.plausible(length,qa);
        String title=!videoTitle.isEmpty()?videoTitle:same?old.title:"";
        new ScenicScreen.Memory(videoId,title,known?at:same?old.position:-1,known?length:same?old.length:0,System.currentTimeMillis()).save(prefs,rider);
    }

    // ---------------------------------------------------------------- the page
    /** Top-level pages here: https (and the engine's own about:, data: and blob:); the QA test page is served on this tablet. */
    private boolean allowed(Uri url){
        String scheme=url.getScheme();
        return "https".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme) || (qa && WatchActivity.qaAddress(url));
    }
    private void configure(GeckoSession s){
        // No camera, microphone or protected media here; autoplay as the app's defaults.
        GeckoSession.PermissionDelegate defaults=GeckoHost.permissions(GeckoHost.WEB);
        s.setPermissionDelegate(new GeckoSession.PermissionDelegate(){
            @Override public GeckoResult<Integer> onContentPermissionRequest(GeckoSession g,ContentPermission p){
                if(p.permission==PERMISSION_MEDIA_KEY_SYSTEM_ACCESS)return GeckoResult.fromValue(ContentPermission.VALUE_DENY);
                return defaults.onContentPermissionRequest(g,p);
            }
            @Override public void onMediaPermissionRequest(GeckoSession g,String uri,MediaSource[] video,MediaSource[] audio,MediaCallback callback){callback.reject();}
            @Override public void onAndroidPermissionsRequest(GeckoSession g,String[] permissions,Callback callback){callback.reject();}
        });
        s.setNavigationDelegate(new GeckoSession.NavigationDelegate(){
            @Override public void onLocationChange(GeckoSession g,String url,java.util.List<GeckoSession.PermissionDelegate.ContentPermission> perms,Boolean gesture){pageUrl=url;}
            @Override public void onCanGoBack(GeckoSession g,boolean can){canGoBack=can;}
            @Override public GeckoResult<AllowOrDeny> onLoadRequest(GeckoSession g,LoadRequest r){
                if(NetRules.closed(r.uri))return GeckoHost.allow(false);
                if(!allowed(Uri.parse(r.uri)))return GeckoHost.allow(false); // never the YouTube app or plain http
                // One window: a link or script asking for a new one opens here instead.
                if(r.target==TARGET_WINDOW_NEW){g.loadUri(r.uri);return GeckoHost.allow(false);}
                return GeckoHost.allow(true);
            }
            @Override public GeckoResult<AllowOrDeny> onSubframeLoadRequest(GeckoSession g,LoadRequest r){
                String scheme=Uri.parse(r.uri).getScheme();
                if(NetRules.closed(r.uri))return GeckoHost.allow(false);
                return GeckoHost.allow("https".equals(scheme) || "http".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme) || "javascript".equals(scheme));
            }
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession g,String uri){return null;}
        });
        s.setContentDelegate(new GeckoSession.ContentDelegate(){
            @Override public void onTitleChange(GeckoSession g,String title){pageTitle=title;}
            @Override public void onFullScreen(GeckoSession g,boolean on){immersive();}
            @Override public void onCrash(GeckoSession g){pageGone("crashed");}
            @Override public void onKill(GeckoSession g){pageGone("reclaimed");}
        });
    }
    /** The page's content process died (Android reclaimed it, or it crashed): the ride's video closes; the ride carries on. */
    private void pageGone(String why){
        if(rendererGone)return;rendererGone=true;
        android.util.Log.w("ScenicActivity","The ride's page stopped ("+why+"); closing it");
        if(box || isInPictureInPictureMode()){VideoBox.closed(this);finish();}else leave();
    }
    private void buildDeck(){
        // Back, the ride's numbers, the video's speed, the ride menu and Pause. Choosing a ride, the box and the video's sound are
        // in the ride menu (acts).
        deck.lead(WatchScreen.back(u,this::leave));
        u.tappable(deck.heart.view,8,()->{if(ride!=null)immersiveAfter(HeartSheet.show(this,u,ride,null));});
        speedCell=deck.extra("Speed","",this::paceSheet).says("Scenic speed","");
        controls=deck.controls(this::openMenu,this::togglePause);
        root.addView(deck.view,new FrameLayout.LayoutParams(-1,deck.height(),Gravity.BOTTOM));
        card=WatchScreen.held(u,root,deck);qaState=WatchScreen.qaLine(u,root);deck.typing(root);
    }
    /** What this screen can do besides the ride, for the ride menu (which closes first, then does it). */
    private java.util.List<RideMenu.Act> acts(){
        boolean on=sound();java.util.List<RideMenu.Act> acts=new java.util.ArrayList<>(RideMenu.race(rider,()->edges.openRace()));
        acts.addAll(0,java.util.Arrays.asList(new RideMenu.Act(R.drawable.ic_scenery,"Choose Ride",this::showChooser),
            new RideMenu.Act(R.drawable.ic_pip,"Mini Player",this::popOut),
            new RideMenu.Act(on?R.drawable.ic_volume:R.drawable.ic_volume_off,on?"Video Sound On":"Video Sound Off",this::toggleSound)));return acts;
    }
    /** A sheet over the page: Android's bars stay away while it's open, and after it. */
    private void immersiveAfter(Ui.Sheet s){if(s==null)return;Studio.fullScreen(s.dialog.getWindow());s.dialog.setOnDismissListener(d->immersive());}
    private void immersive(){
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY|View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
    }

    // ---------------------------------------------------------------- leaving and coming back
    @Override public void onBackPressed(){
        if(picker!=null){FrameLayout p=picker;RiderPicker.close(p);riderChosen(rider);return;}
        if(edges.back())return;
        if(!full && canGoBack && session!=null){session.goBack();return;} // YouTube's search, back to the results
        leave();
    }
    /** Back to Ride Together's own screen (this one runs in its own task). */
    private void leave(){if(isFinishing())return;MainActivity.fromVideo(this,null);finish();}
    @Override protected void onStart(){
        super.onStart();stopped=false;bound=bindService(new Intent(this,RideService.class),connection,BIND_AUTO_CREATE);
        if(leftBox){ui.removeCallbacks(tick);ui.post(tick);} // made large from under a game
    }
    @Override protected void onResume(){
        super.onResume();if(session!=null && !rendererGone)session.setActive(true);immersive();
        if(leftBox){leftBox=false;if(ride!=null && attached && picker==null)rules(false);} // expanded: a scenic ride's rules again
        else if(ride!=null && attached && picker==null && !box && loaded)arm();
    }
    /** Leaving pauses the video while the cycling session carries on. */
    @Override protected void onPause(){
        if(box || isInPictureInPictureMode() || rendererGone){super.onPause();return;}
        remember();hold();if(session!=null)session.setActive(false);
        if(ride!=null){ride.disarm(takes()?MODE:"free");if(!ride.pausedByUser && (ride.engine.active || ride.engine.durationMs>0))ride.arm("free","");}
        super.onPause();
    }
    @Override protected void onStop(){
        stopped=true;
        android.os.PowerManager power=(android.os.PowerManager)getSystemService(POWER_SERVICE);
        if(!leftBox && (box || isInPictureInPictureMode()) && !rendererGone && power!=null && power.isInteractive()){
            super.onStop();return;
        }
        if(leftBox){leftBox=false;closeBox();} // Android's own close on the box: it goes, its place remembered
        else if(box && !rendererGone){remember();hold();} // the screen went off under the box
        ui.removeCallbacksAndMessages(null);if(ride!=null)ride.removeListener(this);attached=false;if(bound){unbindService(connection);bound=false;}ride=null;super.onStop();
    }
    @Override protected void onDestroy(){
        ui.removeCallbacksAndMessages(null);if(ride!=null)ride.removeListener(this);if(bound){unbindService(connection);bound=false;}ride=null;Mixer.unlisten(mix);VideoBox.closed(this);
        if(bridge!=null){bridge.close();bridge=null;}
        if(session!=null){if(web.getSession()==session)web.releaseSession();if(session.isOpen())session.close();session=null;}
        if(root!=null)root.removeView(web);super.onDestroy();
    }
    /** Every video on the page pauses (leaving, or the screen going off under the box). */
    private void hold(){if(bridge!=null)bridge.call("scenic.hold",null,null);}

    // ---------------------------------------------------------------- the video box (picture-in-picture)
    /** Mini Player: the ride's video shrinks into a box over everything; its speed keeps following the pedaling. The ride carries on as it is. */
    void popOut(){
        if(box || isFinishing())return;
        if(!VideoBox.supported(this)){immersiveAfter(VideoBox.missing(u));return;}
        if(!loaded){showChooser();return;}
        if(edges!=null)edges.close();
        if(picker!=null){FrameLayout p=picker;picker=null;RiderPicker.close(p);}
        long settle=boxLeftAt<0?0:boxLeftAt+1200-SystemClock.elapsedRealtime(); // just expanded: let Android finish first
        if(settle>0){ui.removeCallbacks(popAgain);ui.postDelayed(popAgain,settle);return;}
        if((web.getWidth()==0 || web.getHeight()==0) && layoutWaits++<40){ui.postDelayed(this::popOut,50);return;}
        remember();
        boxWant=true;box=true;
        boolean ok;
        try{Rect r=new Rect();ok=enterPictureInPictureMode(VideoBox.params(this,true,web.getGlobalVisibleRect(r)?r:null));}catch(RuntimeException e){ok=false;}
        if(!ok){box=false;deck.view.setVisibility(View.VISIBLE);immersiveAfter(VideoBox.refused(u,"The video"));return;}
        if(ride!=null && MODE.equals(ride.armedMode()))ride.disarm(MODE); // pedaling now starts whatever the screen underneath arms
    }
    private final Runnable popAgain=this::popOut;
    @Override public void onPictureInPictureModeChanged(boolean inBox,Configuration config){
        super.onPictureInPictureModeChanged(inBox,config);
        if(inBox){
            box=true;
            deck.view.animate().cancel();deck.view.setAlpha(1f);deck.view.setVisibility(View.GONE);card.setVisibility(View.GONE);edges.setVisible(false);WatchScreen.justVideo(root);
            if(chooser!=null)chooser.dialog.dismiss();
            full=true;web.setLayoutParams(pageParams()); // the video fills the box
            if(session!=null)session.setActive(true);
            VideoBox.opened(this);
            boxTipUntil=VideoBox.tipDue(this)?SystemClock.elapsedRealtime()+VideoBox.TIP_MS:0;
            ui.removeCallbacks(tick);ui.post(tick);
        }else{
            box=false;leftBox=true;boxLeftAt=SystemClock.elapsedRealtime();
            deck.view.setVisibility(View.VISIBLE);deck.view.setAlpha(1f);boxNote.setVisibility(View.GONE);edges.setVisible(true);
            full=pagePinned;web.setLayoutParams(pageParams());
            VideoBox.closed(this);
            if(stopped){ui.removeCallbacks(tick);remember();if(!rendererGone)hold();ui.postDelayed(this::boxGone,VideoBox.GONE_MS);}
        }
    }
    /** Closed with the box's X, which stopped this screen first: the video goes with it. */
    private void boxGone(){if(stopped && leftBox){leftBox=false;closeBox();}}
    private void boxNote(long now,int base){
        if(boxWant)memoryPaused=false;
        String note=now<boxTipUntil?VideoBox.TIP:pageVideos==0?"Expand it to pick a video":!boxWant?(memoryPaused?"Paused to free memory":"Paused"):sent<=0?"Pedal to roll":ScenicRules.label(pageRate);
        MainActivity.setText(boxNote,note);boxNote.setVisibility(note.isEmpty()?View.GONE:View.VISIBLE);
        if(boxWant!=shownWant){shownWant=boxWant;try{setPictureInPictureParams(VideoBox.params(this,boxWant,null));}catch(RuntimeException ignored){}}
    }
    private boolean shownWant=true;
    /** The box's play/pause: the rider's choice, kept until pressed again. Pedaling still sets the speed while it plays. */
    @Override public void toggleBox(){boxWant=!boxWant;if(box && ride!=null){ui.removeCallbacks(tick);tick.run();}}
    /** Back or forward on the video. Never the ride: seeking adds no ride time. */
    @Override public void seekBox(int seconds){if(bridge!=null && !rendererGone)bridge.call("scenic.seekBy",PageBridge.args("seconds",seconds),null);}
    @Override public void closeBox(){if(isFinishing())return;remember();if(!rendererGone)hold();VideoBox.closed(this);finish();}
    /** Memory running short: a lower quality first (480p → 360p → 240p); critical with a box open, the box pauses and says why. */
    @Override public void onTrimMemory(int level){
        super.onTrimMemory(level);
        if(session==null || rendererGone || level>=TRIM_MEMORY_UI_HIDDEN)return;
        if(level>=TRIM_MEMORY_RUNNING_LOW && memoryLevel<2){memoryLevel=level>=TRIM_MEMORY_RUNNING_CRITICAL?2:1;ticks=0;} // the next tick asks YouTube for less
        if(box && level>=TRIM_MEMORY_RUNNING_CRITICAL && boxWant){
            android.util.Log.i("VideoBox","Memory is critical: the scenic box pauses (the ride carries on)");
            boxWant=false;memoryPaused=true;ui.removeCallbacks(tick);if(ride!=null)tick.run();
        }
    }

    // ---------------------------------------------------------------- QA
    private static java.lang.ref.WeakReference<ScenicActivity> qaLast=new java.lang.ref.WeakReference<>(null);
    /** QA: the latest Scenic screen (null once it's gone). */
    static ScenicActivity qaLast(){ScenicActivity a=qaLast.get();return a==null || a.isFinishing() || a.isDestroyed()?null:a;}
    /** QA: "1.25×:playing:at 12s:muted:pinned:sent 1.25" from the latest page reading. */
    String qaState(){return String.format(Locale.US,"%.2f×:%s:at %.0fs:%s:%s:sent %.2f:%s",pageRate,pagePlaying?"playing":"held",at,pageMuted?"muted":"sound",pagePinned?"pinned":"page",sent,pageQuality.isEmpty()?"-":pageQuality);}
    double qaRate(){return pagePlaying?pageRate:0;}
    double qaAt(){return at;}
    boolean qaPlaying(){return pagePlaying;}
    boolean qaMuted(){return pageMuted;}
    boolean qaBoxed(){return box && isInPictureInPictureMode();}
    String qaBoxNote(){return boxNote.getText().toString();}
    String qaVideo(){return videoId+"|"+videoTitle;}
    void qaSeek(int seconds){seekBox(seconds);}
}
