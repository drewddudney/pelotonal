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
 * jitters, gliding to a stop when they stop. The video is pinned to fill the page above the ride deck, starts muted so the
 * music plays on, and asks YouTube for a modest quality (480p; 360p in the box).
 *
 * It records like Watch mode, as mode "scenic" ("Scenic · <video title>" in History): pedaling (or Start) begins the ride,
 * changing activities keeps it active, and time comes only from RideService's clock, so seeking or changing the speed never adds ride
 * time. Pop out puts it in the video box (its own task, like Watch mode's), where the speed keeps following the pedaling and the
 * box's play/pause holds it. The box never starts, pauses or relabels a ride. No resistance or Auto resistance code here.
 *
 * The page is YouTube in the app's own browser engine (GeckoHost), with the shared web sign-ins; the video is driven
 * through the page bridge's Scenic handlers (assets/pagebridge/scenic.js, via PageBridge).
 */
public final class ScenicActivity extends Activity implements RideService.Listener, VideoBox.Host {
    static final String MODE="scenic";
    private static final long TICK_MS=250;
    private Ui u;private SharedPreferences prefs;private Household house;private String rider;
    private FrameLayout root;
    // The page. url, title and canGoBack follow the session's delegates.
    private GeckoView web;private GeckoSession session;private PageBridge bridge;
    private String pageUrl,pageTitle;private boolean canGoBack;
    /**
     * The ride's numbers along the bottom (RideDeck), with the speed after them and this screen's
     * controls at its right end. The page sits above it, so it never covers YouTube's own controls, and it never folds.
     */
    private RideDeck deck;private RideDeck.Cell speedCell;
    private TextView card,boxNote,end;
    private ImageView pauseButton;private EdgeDrawers edges;
    // More, while it's open (its Video sound row follows the setting).
    private Ui.Sheet more;private LinearLayout moreRows;
    private RideService ride;private boolean bound,attached,loaded,rendererGone,picking,switching;
    private final ScenicRules.Follower follower=new ScenicRules.Follower();
    private final ScenicRules.Calibrator calibrator=new ScenicRules.Calibrator();
    // What's open: a YouTube video (its ID, once known) or a search.
    private String videoId,videoTitle="",labelled;
    // The page's latest reading.
    private int pageVideos=-1;private boolean pagePlaying,pageAd,pagePinned;private double pageRate,at=-1,length;
    private double rate,sent;private boolean fresh;private long cadence;
    private boolean full;private int ticks,seenAutoStarts,memoryLevel;
    private boolean musicPausedByUs;
    private FrameLayout picker;private Ui.Sheet chooser;
    // The video box: box (in it now), boxWant (its play/pause), leftBox (just expanded).
    private boolean box,boxWant=true,leftBox,memoryPaused;private long boxLeftAt=-1,boxTipUntil;private int layoutWaits;
    private final Handler ui=new Handler();
    private final EdgeDrawers.Host host=new EdgeDrawers.Host(){
        public RideService ride(){return attached?ride:null;}
        public void go(MainActivity.Screen screen){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("go",screen.name()));finish();}
    };
    private final ServiceConnection connection=new ServiceConnection(){
        public void onServiceConnected(ComponentName n,IBinder b){
            ride=((RideService.LocalBinder)b).service();
            if(!attached){attached=true;ride.addListener(ScenicActivity.this);}
            ui.removeCallbacks(tick);ui.post(tick);
            if(box)return; // a box is just video: the ride is left exactly as it is
            rules(true);
        }
        public void onServiceDisconnected(ComponentName n){ride=null;attached=false;}
    };

    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        u=new Ui(this);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        prefs=getSharedPreferences("household",MODE_PRIVATE);house=new Household(prefs);rider=Household.current(prefs);
        root=new FrameLayout(this);root.setBackgroundColor(0xff000000);
        deck=new RideDeck(u);
        web=new GeckoView(this);web.setBackgroundColor(0xff000000);web.coverUntilFirstPaint(0xff000000);
        // The page sits above the deck, from the top edge: a pinned video fills that space, and YouTube's own pages
        // (search, an ad's Skip) stay reachable. YouTube's mobile site, as Watch mode opens it, with the same sign-in.
        session=GeckoHost.session(this,u,GeckoHost.WEB,false);configure(session);bridge=new PageBridge(session);web.setSession(session);
        root.addView(web,pageParams());
        buildDeck();
        edges=EdgeDrawers.install(this,u,root,host,false); // the month's race from the left edge, over the ride
        boxNote=u.text("",13,TEXT,SEMIBOLD);boxNote.setBackground(u.overVideo(12));boxNote.setPadding(u.dp(10),u.dp(4),u.dp(10),u.dp(4));boxNote.setVisibility(View.GONE);
        FrameLayout.LayoutParams bn=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);bn.topMargin=u.dp(8);root.addView(boxNote,bn);
        Mixer.listen(mix);
        if(sound())pauseMusic(); // the rider keeps the video's sound: one sound at a time
        setContentView(root);immersive();showSound();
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
        if(ride.engine.active)ride.startLabeled(MODE,rideTitle());
        labelled=rideTitle();
        if(loaded)ride.arm(MODE,rideTitle());
    }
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
        if(loaded)ride.arm(MODE,rideTitle());
    }
    /** Pause is the rider's own (pedaling won't undo it); Start and Resume ask the service, which may refuse another kind of ride. */
    private void togglePause(){
        if(ride==null || !attached)return;
        if(ride.engine.active)ride.userPause();
        else{ride.arm(MODE,rideTitle());if(!ride.startArmed())return;}
        ui.removeCallbacks(tick);tick.run();
    }
    private final EndRide.Done ended=new EndRide.Done(){
        public void saved(){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("ride","saved"));finish();}
        public void discarded(){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("ride","discarded"));finish();}
        public void failed(){immersiveAfter(u.sheet("Ride not saved","Something went wrong saving. The ride is still paused, so nothing is lost.").action("OK",Style.PRIMARY,null,true).show());}
    };
    private void endWorkout(){immersiveAfter(EndRide.ask(this,u,ride,ended));}
    private void openMenu(){
        if(ride==null || !attached)return;
        immersiveAfter(RideMenu.show(this,u,ride,new RideMenu.Callbacks(){
            public void go(MainActivity.Screen screen){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("go",screen.name()));finish();}
            public void watch(String id){MainActivity.fromVideo(ScenicActivity.this,new Intent().putExtra("go","WATCH").putExtra("service",id));finish();}
            public void toggle(){togglePause();}
            public void shown(Ui.Sheet s){immersiveAfter(s);}
            public void saved(){ended.saved();}
            public void discarded(){ended.discarded();}
            public void failed(){ended.failed();}
        }));
    }
    @Override public void rideChanged(){
        if(ride==null || !attached)return;
        if(!ride.rider.equals(rider)){
            boolean unfinished=ride.engine.active || ride.engine.durationMs>0;
            if(!box && !unfinished)remember(); // the old rider's place, before the new rider's takes over
            rider=ride.rider;follower.stop();showSound();
        }
        if(box){seenAutoStarts=ride.autoStarts;return;}
        if(ride.autoStarts!=seenAutoStarts){seenAutoStarts=ride.autoStarts;RiderPicker.banner(this,u,root,14,ride,RiderRules.bannerLeft(ride.autoStartAt,SystemClock.elapsedRealtime()),this::immersiveAfter);}
    }

    // ---------------------------------------------------------------- choosing and loading
    /** Opens what the intent asks for (a video, a category's search, where the rider left off). False when it asks for nothing. */
    private boolean pick(Intent i){
        if(i==null)return false;
        ScenicScreen.Memory m=ScenicScreen.Memory.load(prefs,rider);
        String id=null,title="",search=null;double start=0;
        if(i.getBooleanExtra("continue",false) && m!=null){id=m.id;title=m.title;}
        else if(i.getStringExtra("video")!=null){id=ScenicRules.videoId(i.getStringExtra("video"));title=i.getStringExtra("title");}
        else if(i.getStringExtra("query")!=null)search=ScenicRules.searchUrl(i.getStringExtra("query"));
        if(id==null && search==null)return false;
        if(id!=null && m!=null && id.equals(m.id)){start=m.resumeAt();if(title==null || title.isEmpty())title=m.title;}
        if(loaded)remember(); // the ride carries on; the video it leaves is remembered
        videoId=id;videoTitle=title==null?"":title;
        if(videoTitle.isEmpty() && id!=null){ScenicRules.Video v=ScenicRules.curated(id);if(v!=null)videoTitle=v.title;}
        follower.stop();sent=-1;at=-1;length=0;pageVideos=-1;
        if(id!=null)session.loadUri(ScenicRules.watchUrl(id,start)); // YouTube starts where the rider left off itself (t=)
        else session.loadUri(search);
        loaded=true;picking=false;
        if(ride!=null && attached && !box && picker==null){ride.arm(MODE,rideTitle());relabel();}
        return true;
    }
    /** The chooser over the ride: categories, verified rides, a pasted link, where you left off, your 1× cadence. */
    private void showChooser(){
        if(chooser!=null && chooser.dialog.isShowing())return;
        Ui.Sheet s=u.panel(Gravity.BOTTOM,.92f);chooser=s;
        s.body.addView(ScenicScreen.chooser(this,u,prefs,rider,new ScenicScreen.Chooser(){
            public void pick(Intent i){picking=true;s.close(()->{if(!ScenicActivity.this.pick(i))picking=false;});}
            public void base(){picking=true;s.close(()->{picking=false;baseSheet();});} // not a leave: the chooser comes back after, while nothing is loaded
        }),new LinearLayout.LayoutParams(-1,-2));
        s.dialog.setOnDismissListener(d->{if(chooser==s)chooser=null;immersive();if(!loaded && !picking && !isFinishing())ui.post(()->{if(!loaded && !picking)leave();});});
        s.show();
    }
    /** The rider's 1× cadence, with "Match my pedaling" and a live line: what the bike reads now and the speed it plays. */
    private void baseSheet(){
        Ui.Sheet s=u.sheet("Playback cadence","The pace that plays a video at its own speed. Pedal faster to speed it up (up to 2×), slower to slow it down; stop and it glides to a pause.");
        s.body.addView(u.gap(18));
        View controls=ScenicScreen.baseControls(this,u,prefs,rider,calibrator::suggestion,null);s.body.addView(controls);
        s.body.addView(u.gap(16));
        TextView now=u.text("",T_SUBHEAD,TEXT,MEDIUM);now.setPadding(0,u.m(16),0,u.m(16));now.setContentDescription("Scenic preview");
        s.body.addView(now,new LinearLayout.LayoutParams(-1,-2));
        Runnable[] live={null};
        live[0]=()->{
            if(!s.dialog.isShowing())return;
            int b=ScenicScreen.base(prefs,rider);
            MainActivity.setText(now,fresh?String.format(Locale.US,"Right now: %d rpm  →  %s",cadence,ScenicRules.label(ScenicRules.target(true,cadence,b))):"No bike readings: the video waits for you to pedal");
            ScenicScreen.refreshBase(this,u,controls,prefs,rider,calibrator::suggestion,null);
            ui.postDelayed(live[0],500);
        };
        s.action("Done",Style.PRIMARY,null,true).show(620);
        s.dialog.setOnDismissListener(d->{immersive();if(!loaded && !isFinishing())showChooser();}); // opened from the chooser before a video: back to it
        live[0].run(); // once it's showing, then twice a second until it closes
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
            boolean pin=box || ScenicRules.videoPage(url);
            String q=ticks%40==0?ScenicRules.quality(box,memoryLevel):"";
            float level=Mixer.effective(ScenicActivity.this,MixRules.Channel.VIDEO);
            float vol=MixRules.reapply(level,Mixer.touched(ScenicActivity.this,MixRules.Channel.VIDEO))?level:-1f;
            // Only to a connected page: ticks sent while a page loads would pile up for the next one. The speed is resent each tick.
            if(bridge.connected()){
                bridge.call("scenic.tick",PageBridge.args("rate",send,"muted",!sound(),"volume",(double)vol,"pin",pin,"min",60,"quality",q),ScenicActivity.this::page);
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
        if(ScenicRules.videoPage(url)){
            String id=ScenicRules.videoId(url);
            if(id!=null && !id.equals(videoId)){videoId=id;ScenicRules.Video v=ScenicRules.curated(id);videoTitle=v==null?"":v.title;at=-1;length=0;}
        }
        if(ticks%4==0 && ScenicRules.videoPage(url)){String t=ScenicRules.videoTitle(pageTitle);if(!t.isEmpty())videoTitle=t;}
    }
    /** The page's reading (scenic.tick): {videos, playing, rate, at, length, muted, ad, pinned, quality}. */
    private void page(Object raw){
        if(!(raw instanceof JSONObject) || isFinishing())return;
        JSONObject f=(JSONObject)raw;
        double r=f.optDouble("rate",0),a=f.optDouble("at",-1),l=f.optDouble("length",0);
        if(Double.isNaN(r) || Double.isNaN(a) || Double.isNaN(l))return;
        pageVideos=f.optInt("videos",0);pagePlaying=f.optBoolean("playing");pageRate=r;at=a;length=l;
        pageAd=f.optBoolean("ad");pagePinned=f.optBoolean("pinned");
        full=box || pagePinned; // a pinned video: Back leaves rather than going back on YouTube's pages
    }
    /** The page: from the top edge down to the deck; the whole window in the video box. */
    private FrameLayout.LayoutParams pageParams(){FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,-1);p.bottomMargin=box?0:deck.height();return p;}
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
            else if(!riding && ride.pausedByUser)c="Workout paused";
            else if(!riding)c=auto?"Pedal to resume":"Paused";
            else if(!fresh)c="No bike readings";
            else c="Pedal to roll";
        }
        MainActivity.setText(card,c==null?"":c);card.setVisibility(c==null?View.GONE:View.VISIBLE);
        deck.update(ride);
        labels();
        pauseButton.setImageDrawable(u.icon(riding?R.drawable.ic_pause:R.drawable.ic_play,TEXT));pauseButton.setContentDescription(riding?"Pause workout":none?"Start workout":"Resume workout");
        Ui.enable(end,!none);
    }
    /** Playing now: ScreenSleep gives it longer before the screen goes dark. */
    boolean videoPlaying(){return pagePlaying;}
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
        showSound();if(ride!=null){ui.removeCallbacks(tick);tick.run();}
    }
    private void pauseMusic(){MusicPlayer m=MusicPlayer.current();if(m!=null && m.loaded() && m.playing){m.pause();musicPausedByUs=true;}}
    /** More's Video sound row follows the setting while it's open. */
    private void showSound(){if(more!=null && moreRows!=null && more.dialog.isShowing())paintMore();}
    /** The mixer's Video level reaches the page at once (when the rider keeps the video's sound). */
    private final Mixer.Listener mix=()->{if(ride!=null && !rendererGone){ui.removeCallbacks(tick);tick.run();}};

    // ---------------------------------------------------------------- remembering
    /** Saves this rider's video and position (every ~10 s, leaving, and before another video). Never the search page or cookies. */
    private void remember(){
        if(!loaded || videoId==null || rendererGone)return;
        ScenicScreen.Memory old=ScenicScreen.Memory.load(prefs,rider);boolean same=old!=null && old.id.equals(videoId);
        boolean known=at>=0 && WatchResume.plausible(length);
        String title=!videoTitle.isEmpty()?videoTitle:same?old.title:"";
        new ScenicScreen.Memory(videoId,title,known?at:same?old.position:-1,known?length:same?old.length:0,System.currentTimeMillis()).save(prefs,rider);
    }

    // ---------------------------------------------------------------- the page
    /** Top-level pages here: https, and the engine's own about:, data: and blob:. */
    private boolean allowed(Uri url){
        String scheme=url.getScheme();
        return "https".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme);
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
                if(!allowed(Uri.parse(r.uri)))return GeckoHost.allow(false); // never the YouTube app or plain http
                // One window: a link or script asking for a new one opens here instead.
                if(r.target==TARGET_WINDOW_NEW){g.loadUri(r.uri);return GeckoHost.allow(false);}
                return GeckoHost.allow(true);
            }
            @Override public GeckoResult<AllowOrDeny> onSubframeLoadRequest(GeckoSession g,LoadRequest r){
                String scheme=Uri.parse(r.uri).getScheme();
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
        // The deck (RideDeck): Back, the ride's numbers, the speed, then the ride's controls. Choosing a ride, Pop out and the
        // video's sound are in More, so the deck stays uncluttered.
        deck.lead(u.iconButton(R.drawable.ic_back,"Back to app",48,0,TEXT,this::leave));
        u.tappable(deck.heart.view,8,()->{if(ride!=null)immersiveAfter(HeartSheet.show(this,u,ride,null));});
        // The speed and the rider's 1× cadence; a tap adjusts the 1× cadence.
        speedCell=deck.extra("Speed","",this::baseSheet);Ui.lines(speedCell.sub,1);
        labels();
        // The controls, at the deck's right end and level with Back.
        LinearLayout side=u.column();side.setGravity(Gravity.END);
        LinearLayout controls=u.row();
        pauseButton=u.iconButton(R.drawable.ic_play,"Start workout",48,OUTLINE,TEXT,this::togglePause);controls.addView(pauseButton);
        end=u.button("End",0,Style.GHOST,this::endWorkout);end.setMinHeight(u.dp(44));end.setMinimumHeight(u.dp(44));end.setTextSize(sp(22));
        end.setContentDescription("End workout");controls.addView(end,new LinearLayout.LayoutParams(-2,u.dp(44)));
        controls.addView(u.iconButton(R.drawable.ic_menu,"More",44,0,SECONDARY,this::moreSheet));
        controls.addView(u.iconButton(R.drawable.ic_expand_less,"Ride menu",52,OUTLINE,SECONDARY,this::openMenu));
        side.addView(controls,Ui.wrap());
        LinearLayout.LayoutParams sl=Ui.wrap();sl.bottomMargin=u.m(11);deck.trailing.addView(side,sl);
        root.addView(deck.view,new FrameLayout.LayoutParams(-1,deck.height(),Gravity.BOTTOM));
        // Centred over the page, above the deck.
        card=u.text("",sp(30),TEXT,SEMIBOLD);card.setGravity(Gravity.CENTER);card.setBackground(u.overVideo(R_PANEL));card.setLineSpacing(0,1.25f);
        card.setPadding(u.m(56),u.m(36),u.m(56),u.m(36));card.setVisibility(View.GONE); // not clickable: touches pass through
        FrameLayout.LayoutParams cp=new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER);cp.bottomMargin=deck.height()/2;root.addView(card,cp);
    }
    /** The deck's tappable figures keep their spoken names (each update relabels a cell with its number). */
    private void labels(){deck.heart.view.setContentDescription("Heart rate");speedCell.view.setContentDescription("Scenic speed");}
    /** More: the screen's other actions, as a pull-up panel of plain rows. Choosing and Pop out close it first; sound flips in place. */
    private void moreSheet(){
        if(isFinishing() || box)return;
        Ui.Sheet s=u.panel(Gravity.BOTTOM,.92f);more=s;
        LinearLayout page=u.column();page.setPadding(u.m(72),u.m(4),u.m(72),u.m(40));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        page.addView(u.sheetHead("Scenic",null,u.iconButton(R.drawable.ic_expand_more,"Close",52,OUTLINE,SECONDARY,()->s.close(null))));
        page.addView(u.space(24));
        moreRows=u.column();page.addView(moreRows,new LinearLayout.LayoutParams(-1,-2));
        paintMore();
        s.dialog.setOnDismissListener(d->{if(more==s){more=null;moreRows=null;}immersive();});
        s.show();
    }
    private void paintMore(){
        Ui.Sheet s=more;if(s==null || moreRows==null)return;
        moreRows.removeAllViews();
        boolean on=sound();
        LinearLayout sound=u.listRow("Video sound",on?"On · your music pauses while the video plays":"Off · your music plays on",u.toggle(on),this::toggleSound);
        sound.setContentDescription(on?"Video sound: on":"Video sound: off");
        u.rows(moreRows,
            u.listRow("Choose a scenic ride","Categories, verified rides, a link, or where you left off",null,()->s.close(this::showChooser)),
            u.listRow("Pop out","Keep riding in a video box over other screens",null,()->s.close(this::popOut)),
            sound);
    }
    private void immersiveAfter(Ui.Sheet s){if(s!=null)s.dialog.setOnDismissListener(d->immersive());}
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
    /** Back to the app's own screen (this one runs in its own task). */
    private void leave(){if(isFinishing())return;MainActivity.fromVideo(this,null);finish();}
    @Override protected void onStart(){super.onStart();bound=bindService(new Intent(this,RideService.class),connection,BIND_AUTO_CREATE);}
    @Override protected void onResume(){
        super.onResume();if(session!=null && !rendererGone)session.setActive(true);immersive();
        if(leftBox){leftBox=false;if(ride!=null && attached && picker==null)rules(false);} // expanded: a scenic ride's rules again
        else if(ride!=null && attached && picker==null && !box && loaded)ride.arm(MODE,rideTitle());
    }
    /** Leaving pauses the video while the cycling session carries on. */
    @Override protected void onPause(){
        if(box || isInPictureInPictureMode() || rendererGone){super.onPause();return;}
        remember();hold();if(session!=null)session.setActive(false);
        if(ride!=null){ride.disarm(MODE);if(!ride.pausedByUser && (ride.engine.active || ride.engine.durationMs>0))ride.arm("free","");}
        super.onPause();
    }
    @Override protected void onStop(){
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
    /** Pop out: the ride's video shrinks into a box over everything; its speed keeps following the pedaling. The ride carries on as it is. */
    void popOut(){
        if(box || isFinishing())return;
        if(!VideoBox.supported(this)){u.sheet("No video box on this tablet","Android on this tablet doesn’t offer picture-in-picture.").action("OK",Style.PRIMARY,null,true).show();return;}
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
        if(!ok){box=false;deck.view.setVisibility(View.VISIBLE);u.sheet("Couldn’t pop out","Android didn’t open the video box this time. The ride keeps playing here.").action("OK",Style.PRIMARY,null,true).show();return;}
        if(ride!=null && MODE.equals(ride.armedMode()))ride.disarm(MODE); // pedaling now starts whatever the screen underneath arms
    }
    private final Runnable popAgain=this::popOut;
    @Override public void onPictureInPictureModeChanged(boolean inBox,Configuration config){
        super.onPictureInPictureModeChanged(inBox,config);
        if(inBox){
            box=true;
            deck.view.animate().cancel();deck.view.setAlpha(1f);deck.view.setVisibility(View.GONE);card.setVisibility(View.GONE);edges.setVisible(false);
            if(chooser!=null)chooser.dialog.dismiss();
            if(more!=null)more.dialog.dismiss();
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
        }
    }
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
}
