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
import org.mozilla.geckoview.MediaSession;
import org.mozilla.geckoview.WebRequestError;
import static app.homegym.bike.Ui.*;

/**
 * Watch mode: a streaming service in the app's own browser (GeckoHost), kept playing only while the rider
 * holds their minimum. Riders sign in on each service's own pages; the app never sees or stores passwords. Opening Watch
 * doesn't start a ride: pedaling (or Start) does, and it records a normal ride. Each rider reopens a service where they left off.
 *
 * The page is controlled through the page bridge's Watch handlers (assets/pagebridge/watch.js, via PageBridge), and the
 * gate also pauses and resumes through GeckoView's MediaSession when the page has an active one.
 *
 * Pop out shrinks the show into a video box (Android's picture-in-picture, VideoBox) that keeps playing over the rest of
 * the app and other apps. The box is just video: it never starts, pauses or relabels a ride, and pedaling while
 * it's open starts whatever ride the screen underneath would. "Pause the box when I stop pedaling" (per rider, on by default)
 * holds it below the rider's minimum. Expanding the box brings back full Watch mode and its rules. "YouTube in a box" opens
 * straight into a box. "Keep music playing" lets the app's music carry on over a show the rider has muted.
 */
public final class WatchActivity extends Activity implements RideService.Listener, VideoBox.Host {
    static final class Service {
        final String id,name,url;final boolean desktop;final String[] hosts;
        Service(String id,String name,String url,boolean desktop,String... hosts){this.id=id;this.name=name;this.url=url;this.desktop=desktop;this.hosts=hosts;}
        boolean owns(String host){return WatchResume.owns(host,hosts);}
    }
    static final Service[] SERVICES={
        new Service("disney","Disney+","https://www.disneyplus.com/",true,"disneyplus.com","disney.com","bamgrid.com","dssott.com","disney-plus.net","disneystreaming.com"),
        new Service("hulu","Hulu","https://www.hulu.com/",true,"hulu.com","huluim.com","hulustream.com"),
        new Service("youtube","YouTube","https://m.youtube.com/",false,"youtube.com","googlevideo.com","ytimg.com"),
        new Service("youtubetv","YouTube TV","https://tv.youtube.com/",true,"youtube.com","googlevideo.com","ytimg.com"),
    };
    static Service byId(String id){for(Service s:SERVICES)if(s.id.equals(id))return s;return SERVICES[0];}
    /** A video link the rider typed (a workout video, say): https only, its own site's video only. YouTube links open as YouTube. */
    static final String LINK="link";
    static Service link(String url){String host=WatchResume.host(url);return new Service(LINK,host.startsWith("www.")?host.substring(4):host,url,false,host);}
    /** An https link with a host and no user info, short enough to be a real address; null otherwise. */
    static String cleanLink(String typed){
        if(typed==null)return null;String t=typed.trim();
        if(!t.contains("://"))t="https://"+t;
        if(t.length()>2048 || !t.regionMatches(true,0,"https://",0,8) || t.chars().anyMatch(ch->ch<=' '))return null;
        String h=WatchResume.host(t);return h.isEmpty() || !h.contains(".")?null:t;
    }
    static boolean youtubeLink(String url){String h=WatchResume.host(url);return h.equals("youtu.be") || WatchResume.owns(h,SERVICES[2].hosts);}

    private Ui u;
    private Household house;
    private Service service;
    private String rider;
    // The page. url, title and canGoBack follow the session's delegates.
    private GeckoView web;
    private GeckoSession session;
    private PageBridge bridge;
    private String pageUrl,pageTitle;
    private boolean canGoBack,fullScreen;
    // The page's MediaSession (GeckoView's), while it has an active one: the gate pauses and resumes through it too.
    private MediaSession media;
    private boolean mediaPlaying,heldByMedia;
    private WebRecovery recovery;
    private FrameLayout root;
    /**
     * The ride's numbers along the bottom (RideDeck), with this screen's controls at its right
     * end. The page (and a site's own full screen) sits above it, so it never covers a service's controls, and it never folds.
     */
    private RideDeck deck;
    private RideDeck.Cell gateCell;
    private TextView pausedCard,end;
    private ImageView pauseButton;
    private boolean riding;
    private RideService ride;
    private boolean bound,attached,loaded;
    private FrameLayout picker;
    private int seenAutoStarts;
    private WatchGate gate;
    private WatchGate.State shown;
    private int ticks;
    // Resuming a remembered show: the page reopened, and whether the one-time seek is still to be decided.
    private WatchMemory restored;
    private String restoreUrl;
    private boolean resumePending,seekWatching;
    // The page's latest main-video reading, and the page it came from.
    private double mainAt=-1,mainLength;
    private String stateUrl;
    private ResistanceControl resistanceControl;
    private EdgeDrawers edges;
    private boolean pagePlaying;
    // The video box (picture-in-picture). box: in it now (or going in). boxLaunch: opened straight into one (YouTube in a box).
    // boxWant: the rider's play/pause from the box's button. boxPaused: this screen paused the page's media while boxed.
    // leftBox: just expanded, so Watch mode's rules apply again as it comes back.
    private boolean box,boxLaunch,boxChecking,boxWant=true,boxPaused,boxShownWant=true,leftBox,keepMusic;
    private long lastBoxPlayAt=-1500;
    private int webW,webH,pageVideos=-1,layoutWaits;
    private long boxTipUntil,boxLeftAt=-1;
    private TextView boxNote;
    private String startUrl;
    private String youtubeBoxUrl,youtubeBoxTitle;
    private boolean rendererGone;
    private final EdgeDrawers.Host host=new EdgeDrawers.Host(){
        public RideService ride(){return attached?ride:null;}
        public void go(MainActivity.Screen screen){MainActivity.fromVideo(WatchActivity.this,new Intent().putExtra("go",screen.name()));finish();}
    };
    private final Handler ui=new Handler();
    private final ServiceConnection connection=new ServiceConnection(){
        public void onServiceConnected(ComponentName n,IBinder b){
            ride=((RideService.LocalBinder)b).service();rider=ride.rider;
            if(box || boxLaunch){
                // A box is just video: the ride is left exactly as it is (no label, no arming, no "finish first").
                gate=new WatchGate(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchDelay(rider));
                seenAutoStarts=ride.autoStarts;attached=true;ride.addListener(WatchActivity.this);ui.removeCallbacks(tick);ui.post(tick);
                if(!loaded){loaded=true;load();}
                return;
            }
            watchRules(true);
        }
        public void onServiceDisconnected(ComponentName n){ride=null;attached=false;}
    };
    /**
     * Opening or expanding a show keeps an existing cycling session. Pedaling or Start begins one if needed.
     */
    private void watchRules(boolean first){
        boolean unfinished=ride.engine.active || ride.engine.durationMs>0;
        if(ride.engine.active)ride.startLabeled("watch",title());
        boolean ask=first && !unfinished && RiderRules.pickerDue(false,RideService.lastUsedAt,SystemClock.elapsedRealtime()); // back after a long while: who's riding?
        seenAutoStarts=ride.autoStarts;
        if(!ask)ride.arm("watch",title()); // otherwise pedaling (or Start) begins the ride
        if(gate==null)gate=new WatchGate(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchDelay(rider));
        if(!attached){attached=true;ride.addListener(WatchActivity.this);ui.removeCallbacks(tick);ui.post(tick);}
        if(ask)askRider();
        else if(!loaded){loaded=true;load();} // nothing loads, so nothing plays, until the gate is running
    }
    /** Reads the page's media state (watch.state). The big card shows only while the show is held: by the gate, or because no ride is running. */
    private void mediaState(Object raw,String url){
        if(!(raw instanceof JSONObject) || isFinishing())return;
        JSONObject f=(JSONObject)raw;
        int videos=f.optInt("videos",0),playing=f.optInt("playing",0),held=f.optInt("held",0);
        double at=f.optDouble("at",-1),length=f.optDouble("length",0);
        if(Double.isNaN(at))at=-1;if(Double.isNaN(length))length=0;
        mainAt=at;mainLength=length;stateUrl=url;pagePlaying=playing>0;pageVideos=videos;
        pausedCard.setVisibility(!box && shown==WatchGate.State.PAUSED && (riding?held>0:videos>0)?View.VISIBLE:View.GONE);
        if(resumePending)resume(at,length,f.optBoolean("started"),f.optBoolean("seeked"),url);
    }
    /** Puts a reopened show back where this rider left it: once, and only if neither the service nor the rider already moved it. */
    private void resume(double at,double length,boolean started,boolean seeked,String url){
        if(!seekWatching)return; // the remembered page hasn't loaded yet
        WatchResume.Step step=!WatchResume.samePage(restoreUrl,url)?WatchResume.Step.DONE:WatchResume.step(restored.position,restored.length,at,length,started,seeked);
        if(step==WatchResume.Step.WAIT)return;
        resumePending=false;
        if(step==WatchResume.Step.SEEK)bridge.call("watch.resumeSeek",PageBridge.args("at",restored.position,"min",MIN_SECONDS),null);
        else bridge.call("watch.resumeDone",null,null);
    }
    private final Runnable tick=new Runnable(){public void run(){
        if(rendererGone)return;
        if((box || boxLaunch) && ride!=null && gate!=null && session!=null){boxTick();ui.postDelayed(this,500);return;}
        if(ride!=null && gate!=null && session!=null){
            BikeTelemetry.Sample s=ride.latest;boolean fresh=s!=null && s.fresh();
            // No ride yet, or a paused one, holds the show too; once riding, the minimum must be held again.
            riding=ride.engine.active;
            WatchGate.State state;
            if(gate.off()){
                // Minimum Off: the show plays whatever the bike or the ride is doing; only the rider's own pause stops it.
                boolean userPaused=!riding && ride.pausedByUser && ride.engine.durationMs>0;
                if(userPaused)gate.hold();
                state=userPaused?WatchGate.State.PAUSED:gate.update(SystemClock.elapsedRealtime(),fresh,fresh?s.cadence:0,fresh?s.watts:0);
            }else{
                if(!riding)gate.hold();
                state=riding?gate.update(SystemClock.elapsedRealtime(),fresh,fresh?s.cadence:0,fresh?s.watts:0):WatchGate.State.PAUSED;
            }
            if(state==WatchGate.State.PAUSED)hold(); // also catches a manual "play" while below
            else if(shown==WatchGate.State.PAUSED)release();
            if(state!=WatchGate.State.PAUSED && ticks%4==0 && youtube())poll("watch.autoplay",null,null); // a YouTube video the page didn't start
            shown=state;showGate(state);
            String url=pageUrl;poll("watch.state",PageBridge.args("min",MIN_SECONDS),r->mediaState(r,url));
            if(ticks%4==0)volume(false);
            if(++ticks%20==0)remember(); // every ~10 s
        }
        ui.postDelayed(this,500);
    }};
    /** A reading or a repeated nudge: only to a connected page (calls made while a page loads would pile up for the next one). */
    private void poll(String fn,JSONObject args,PageBridge.Answer answer){if(bridge!=null && bridge.connected())bridge.call(fn,args,answer);}
    /** The gate holds the show: through the page's MediaSession when it's playing one, and every playing media element on the page. */
    private void hold(){
        if(media!=null && mediaPlaying){media.pause();heldByMedia=true;}
        poll("watch.hold",null,null);
    }
    /** The gate lets the show go on: exactly what it held. */
    private void release(){
        if(heldByMedia && media!=null)media.play();
        heldByMedia=false;
        if(bridge!=null)bridge.call("watch.release",null,null);
    }

    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        u=new Ui(this);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        // A typed link: YouTube's own pages open as YouTube (its sign-in, memory and resume); anything else as that site alone.
        String url=cleanLink(getIntent().getStringExtra("url"));
        if(url!=null && youtubeLink(url)){service=SERVICES[2];startUrl=url.contains("://youtu.be/")?"https://m.youtube.com/watch?v="+WatchResume.path(url).substring(1):url;}
        else if(url!=null){service=link(url);startUrl=url;}
        else service=byId(getIntent().getStringExtra("service"));
        boxLaunch=getIntent().getBooleanExtra("box",false);
        house=new Household(getSharedPreferences("household",MODE_PRIVATE));rider=Household.current(house.prefs);
        root=new FrameLayout(this);root.setBackgroundColor(0xff000000);
        deck=new RideDeck(u);
        web=new GeckoView(this);web.setBackgroundColor(0xff000000);web.coverUntilFirstPaint(0xff000000);
        // The page sits above the deck, from the top edge: each site's own header (its Sign in button) and its player's
        // controls stay reachable, and nothing of this app's covers them. A site's own full screen fills the same space,
        // so the deck stays in view under the show.
        root.addView(web,pageParams());
        openSession();
        buildDeck();
        edges=EdgeDrawers.install(this,u,root,host,false); // the month's race from the left edge, over the show
        // In the box: one small line when the box is held ("Pedal to play"), and nothing else over the video. Opening straight
        // into a box, it sits at the page's top while the rider picks a video, so browsing stays usable until one plays.
        boxNote=u.text("",13,TEXT,SEMIBOLD);boxNote.setBackground(u.overVideo(12));boxNote.setPadding(u.dp(10),u.dp(4),u.dp(10),u.dp(4));boxNote.setVisibility(View.GONE);
        FrameLayout.LayoutParams bn=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);bn.topMargin=u.dp(8);root.addView(boxNote,bn); // clear of the box's own buttons
        Mixer.listen(mix);
        setContentView(root);immersive();
    }
    /** "Desktop site" for the services that need it (Disney+, Hulu, YouTube TV) unless the rider switched it off in More. */
    private boolean desktop(){return service.desktop && getSharedPreferences("household",MODE_PRIVATE).getBoolean("watch-desktop:"+service.id,true);}
    /** A fresh page: its session (the shared web sign-ins), its bridge and its recovery card. */
    private void openSession(){
        session=GeckoHost.session(this,u,GeckoHost.WEB,desktop());
        configure(session);
        bridge=new PageBridge(session);
        web.setSession(session);
        pageUrl=null;pageTitle=null;canGoBack=false;fullScreen=false;media=null;mediaPlaying=false;heldByMedia=false;
        recovery=new WebRecovery(session,root,u,0,()->service.name,this::goHome,this::account);recovery.bottom(box?0:deck.height());
    }
    private void closeSession(){
        if(recovery!=null){recovery.destroy();recovery=null;}
        if(bridge!=null){bridge.close();bridge=null;}
        if(session!=null){
            if(web!=null && web.getSession()==session)web.releaseSession();
            if(session.isOpen())session.close();
            session=null;
        }
        media=null;mediaPlaying=false;heldByMedia=false;
    }
    private String title(){return "Watching "+service.name;}
    /** Shows shorter than this are previews or ads. */
    private static final int MIN_SECONDS=60;
    private boolean youtube(){return service.id.startsWith("youtube");}
    private void open(String url){if(recovery!=null)recovery.begin(url);session.loadUri(url);}
    /** Opens where this rider left off in this service (within 30 days), or the service's home. */
    private void load(){
        if(startUrl!=null){restored=null;resumePending=false;seekWatching=false;restoreUrl=startUrl;open(startUrl);return;} // a typed link opens as typed
        WatchMemory m=WatchMemory.load(house.prefs,rider,service);
        restored=m;resumePending=m!=null && m.hasPosition() && m.position>=10;seekWatching=false;
        String url=m==null?service.url:m.url;
        if(resumePending && youtube() && WatchResume.watchPage(url))url=WatchResume.withStart(url,(long)m.position); // YouTube starts there itself
        restoreUrl=url;open(url);
    }
    /** Leaves the remembered page for the service's own home. */
    private void goHome(){
        if(!loaded || session==null)return;
        youtubeBoxUrl=null;youtubeBoxTitle=null;
        if(resumePending){resumePending=false;bridge.call("watch.resumeDone",null,null);}
        open(service.url);
    }
    /** Saves this rider's place in this service: the page, its title and the show's position. Never cookies or passwords. */
    private void remember(){
        if(!loaded || session==null || rendererGone || LINK.equals(service.id))return; // a typed link isn't remembered
        String actual=pageUrl;
        String url=youtubeBoxPage()&&youtubeBoxUrl!=null?youtubeBoxUrl:actual;
        if(url==null)return;
        if(url.startsWith("https://") && service.owns(WatchResume.host(url)) && WatchResume.home(url)){WatchMemory.forget(house.prefs,rider,service.id);return;} // back home: nothing to continue
        url=WatchResume.clean(url);if(youtube())url=WatchResume.withStart(url,0);
        if(!WatchMemory.valid(service,url))return;
        WatchMemory old=WatchMemory.load(house.prefs,rider,service);boolean same=old!=null && WatchResume.samePage(old.url,url);
        String label=WatchResume.label(youtubeBoxPage()&&youtubeBoxTitle!=null?youtubeBoxTitle:pageTitle,service.name);if(label.isEmpty() && same)label=old.title;
        // Until a reopened show is back in place, its saved position stands.
        boolean known=!(resumePending && same) && WatchResume.samePage(stateUrl,actual) && mainAt>=0 && WatchResume.plausible(mainLength);
        WatchMemory.save(house.prefs,rider,service.id,new WatchMemory(url,label,known?mainAt:same?old.position:-1,known?mainLength:same?old.length:0,System.currentTimeMillis()));
    }
    /** Top-level pages here: https, and the engine's own about:, data: and blob:. */
    private boolean allowed(Uri url){
        String scheme=url.getScheme();
        return "https".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme);
    }
    private void configure(GeckoSession s){
        // Protected (DRM) video is allowed only for the chosen service's own sites; everything else as the app's defaults.
        GeckoSession.PermissionDelegate defaults=GeckoHost.permissions(GeckoHost.WEB);
        s.setPermissionDelegate(new GeckoSession.PermissionDelegate(){
            @Override public GeckoResult<Integer> onContentPermissionRequest(GeckoSession g,ContentPermission p){
                if(p.permission==PERMISSION_MEDIA_KEY_SYSTEM_ACCESS && !service.owns(WatchResume.host(p.uri))){
                    android.util.Log.w("WatchActivity","Denied protected media to "+WatchResume.host(p.uri)+" ("+service.id+")");
                    return GeckoResult.fromValue(ContentPermission.VALUE_DENY);
                }
                return defaults.onContentPermissionRequest(g,p);
            }
            @Override public void onMediaPermissionRequest(GeckoSession g,String uri,MediaSource[] video,MediaSource[] audio,MediaCallback callback){defaults.onMediaPermissionRequest(g,uri,video,audio,callback);}
            @Override public void onAndroidPermissionsRequest(GeckoSession g,String[] permissions,Callback callback){defaults.onAndroidPermissionsRequest(g,permissions,callback);}
        });
        s.setNavigationDelegate(new GeckoSession.NavigationDelegate(){
            @Override public void onLocationChange(GeckoSession g,String url,java.util.List<GeckoSession.PermissionDelegate.ContentPermission> perms,Boolean gesture){if(g==session)pageUrl=url;}
            @Override public void onCanGoBack(GeckoSession g,boolean can){if(g==session)canGoBack=can;}
            @Override public GeckoResult<AllowOrDeny> onLoadRequest(GeckoSession g,LoadRequest r){
                Uri url=Uri.parse(r.uri);String scheme=url.getScheme();
                // A service's home redirect can still use http. Upgrade owned top-level loads before the engine sends a request;
                // credentials and media continue over HTTPS only.
                if("http".equals(scheme) && service.owns(url.getHost()) && url.getUserInfo()==null && (url.getPort()==-1 || url.getPort()==80)){
                    String https=url.buildUpon().scheme("https").encodedAuthority(url.getHost()).build().toString();
                    if(g==session)open(https);return GeckoHost.allow(false);
                }
                if(!allowed(url))return GeckoHost.allow(false); // no app intents or plain http
                // One window: a link or script asking for a new one opens here instead.
                if(r.target==TARGET_WINDOW_NEW){if(g==session)open(r.uri);return GeckoHost.allow(false);}
                if(g==session && "https".equals(scheme) && recovery!=null)recovery.begin(r.uri);
                return GeckoHost.allow(true);
            }
            @Override public GeckoResult<AllowOrDeny> onSubframeLoadRequest(GeckoSession g,LoadRequest r){
                String scheme=Uri.parse(r.uri).getScheme();
                return GeckoHost.allow("https".equals(scheme) || "http".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme) || "javascript".equals(scheme));
            }
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession g,String uri){return null;}
            @Override public GeckoResult<String> onLoadError(GeckoSession g,String uri,WebRequestError error){
                if(g==session && recovery!=null)recovery.error(uri,error);
                return null;
            }
        });
        s.setProgressDelegate(new GeckoSession.ProgressDelegate(){
            @Override public void onPageStart(GeckoSession g,String url){if(g==session && recovery!=null)recovery.started(url);}
            @Override public void onPageStop(GeckoSession g,boolean success){
                if(g!=session)return;
                if(recovery!=null)recovery.stopped(success);
                String url=pageUrl;
                // The service's own error pages (a 404, a 503) get the app's recovery card, as a failed load does.
                if(success && url!=null && url.startsWith("https://"))bridge.call("watch.status",null,status->{
                    if(status instanceof Number && ((Number)status).intValue()>=400 && recovery!=null && url.equals(pageUrl))recovery.http(url,((Number)status).intValue());
                });
                if(resumePending && !seekWatching && WatchResume.samePage(restoreUrl,url)){seekWatching=true;bridge.call("watch.seekWatch",null,null);}
            }
        });
        s.setContentDelegate(new GeckoSession.ContentDelegate(){
            @Override public void onTitleChange(GeckoSession g,String title){if(g==session)pageTitle=title;}
            /** A site's own full screen: the show fills everything above the deck (the whole box in the video box). */
            @Override public void onFullScreen(GeckoSession g,boolean full){if(g==session){fullScreen=full;immersive();}}
            @Override public void onCrash(GeckoSession g){if(g==session)pageGone("crashed");}
            @Override public void onKill(GeckoSession g){if(g==session)pageGone("reclaimed");}
        });
        s.setMediaSessionDelegate(new MediaSession.Delegate(){
            @Override public void onActivated(GeckoSession g,MediaSession m){if(g==session)media=m;}
            @Override public void onDeactivated(GeckoSession g,MediaSession m){if(g==session && media==m){media=null;mediaPlaying=false;heldByMedia=false;}}
            @Override public void onPlay(GeckoSession g,MediaSession m){if(g==session){media=m;mediaPlaying=true;}}
            @Override public void onPause(GeckoSession g,MediaSession m){if(g==session)mediaPlaying=false;}
            @Override public void onStop(GeckoSession g,MediaSession m){if(g==session)mediaPlaying=false;}
        });
    }
    /** The page's content process died (Android reclaimed it, or it crashed): the show closes; the app and the ride carry on. */
    private void pageGone(String why){
        if(rendererGone)return;rendererGone=true;
        android.util.Log.w("WatchActivity","The show's page stopped ("+why+"); closing it");
        Toast.makeText(this,"The streaming page stopped. Reopen "+service.name+" from Watch; your ride is saved.",Toast.LENGTH_LONG).show();
        if(box || isInPictureInPictureMode()){VideoBox.closed(this);finish();}else leave();
    }
    /** The page: from the top edge down to the deck; the whole window in the video box. */
    private FrameLayout.LayoutParams pageParams(){FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,-1);p.bottomMargin=box?0:deck.height();return p;}
    private void buildDeck(){
        // The deck (RideDeck): Back (the page shows which service it is), the ride's numbers, the gate's word, then the ride's
        // controls. Everything else is in More.
        deck.lead(u.iconButton(R.drawable.ic_back,"Back to app",48,0,TEXT,this::leave));
        u.tappable(deck.heart.view,8,()->{if(ride!=null)immersiveAfter(HeartSheet.show(this,u,ride,null));});
        // Tapping the gate's words adjusts the minimum without leaving the show. Words, not a number: a size that fits "Pausing".
        gateCell=deck.extra("Show","",this::minimumSheet);gateCell.value.setTextSize(sp(64));Ui.lines(gateCell.sub,1);
        labels();
        // The controls, at the deck's right end and level with Back. Auto resistance's chip (only while Auto is on) sits over them,
        // so it never pushes them off the screen.
        LinearLayout side=u.column();side.setGravity(Gravity.END);
        LinearLayout controls=u.row();
        pauseButton=u.iconButton(R.drawable.ic_play,"Start workout",48,OUTLINE,TEXT,this::togglePause);controls.addView(pauseButton);
        end=u.button("End",0,Style.GHOST,this::endWorkout);end.setMinHeight(u.dp(44));end.setMinimumHeight(u.dp(44));end.setTextSize(sp(22));
        end.setContentDescription("End workout");controls.addView(end,new LinearLayout.LayoutParams(-2,u.dp(44)));
        controls.addView(u.iconButton(R.drawable.ic_menu,"More",44,0,SECONDARY,this::moreSheet));
        controls.addView(u.iconButton(R.drawable.ic_expand_less,"Ride menu",52,OUTLINE,SECONDARY,this::openMenu));
        side.addView(controls,Ui.wrap());
        LinearLayout.LayoutParams sl=Ui.wrap();sl.bottomMargin=u.m(11);deck.trailing.addView(side,sl);
        resistanceControl=ResistanceControl.inDeck(this,u,side,()->ride);
        root.addView(deck.view,new FrameLayout.LayoutParams(-1,deck.height(),Gravity.BOTTOM));
        // Not clickable, so touches pass through to the player underneath. Centred over the page, above the deck.
        pausedCard=u.text("",sp(30),TEXT,SEMIBOLD);pausedCard.setGravity(Gravity.CENTER);pausedCard.setBackground(u.overVideo(R_PANEL));
        pausedCard.setPadding(u.m(56),u.m(36),u.m(56),u.m(36));pausedCard.setLineSpacing(0,1.25f);pausedCard.setVisibility(View.GONE);
        FrameLayout.LayoutParams cp=new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER);cp.bottomMargin=deck.height()/2;root.addView(pausedCard,cp);
    }
    /** The deck's tappable figures keep their spoken names (each update relabels a cell with its number). */
    private void labels(){deck.heart.view.setContentDescription("Heart rate");gateCell.view.setContentDescription("Effort gate");}
    /** More: the page's own actions, as a pull-up panel of plain rows. Each closes the panel, then acts. */
    private void moreSheet(){
        if(isFinishing() || box)return;
        Ui.Sheet s=u.panel(Gravity.BOTTOM,.92f);
        LinearLayout page=u.column();page.setPadding(u.m(72),u.m(4),u.m(72),u.m(40));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        page.addView(u.sheetHead(service.name,null,u.iconButton(R.drawable.ic_expand_more,"Close",52,OUTLINE,SECONDARY,()->s.close(null))));
        page.addView(u.space(24));
        java.util.List<View> rows=new java.util.ArrayList<>();
        rows.add(u.listRow("Reload","Load this page again",null,()->s.close(()->{if(session==null)return;if(recovery!=null)recovery.begin(pageUrl);session.reload();})));
        rows.add(u.listRow("Service home",service.name+"’s own home page",null,()->s.close(this::goHome)));
        // Pop out: the show into a video box over every screen.
        rows.add(u.listRow("Pop out","Keep watching in a video box over other screens",null,()->s.close(this::popOut)));
        // Volume: the mixer (this show's level, music, sounds, Android's own) and this visit's "Keep music playing".
        rows.add(u.listRow("Volume","This show, your music and the app’s sounds",null,()->s.close(this::volumeSheet)));
        if(!LINK.equals(service.id)){
            LinearLayout account=u.listRow("Account","Sign in, sign out or reset "+service.name+" on this bike",null,()->s.close(this::account));
            account.setContentDescription(service.name+" account and reset");rows.add(account);
        }
        if(service.desktop){
            // The engine asks the service for its desktop or its mobile pages (its user-agent mode); the page reopens either way.
            boolean on=desktop();
            rows.add(u.listRow(on?"Desktop site":"Mobile site",on?"Showing the desktop site · tap for the mobile one":"Showing the mobile site · tap for the desktop one",null,()->s.close(()->{
                remember();getSharedPreferences("household",MODE_PRIVATE).edit().putBoolean("watch-desktop:"+service.id,!on).apply();recreate();
            })));
        }
        u.rows(page,rows.toArray(new View[0]));
        immersiveAfter(s.show());
    }
    /**
     * The gate's word in the deck (the minimum under it; the seconds left while it warns), the paused card (a few words: what
     * plays the show again), the ride's numbers and its controls.
     */
    private void showGate(WatchGate.State state){
        boolean none=!riding && ride.engine.durationMs==0,auto=house.autoStart();
        int color;String word,note=gate.off()?"Minimum off":"Min "+gate.requirement(),card="Pedal "+gate.requirement()+" to play";
        if(state==WatchGate.State.PLAYING){color=GOOD;word="Playing";}
        else if(state==WatchGate.State.WARNING){color=WARN;word="Pausing";note="In "+gate.secondsLeft(SystemClock.elapsedRealtime())+"s";}
        else{color=DANGER;word="Paused";}
        // Not riding: what starts or continues the ride. A pause the rider chose waits for their tap.
        if(none){color=SELECTED;word="Ready";card=auto?"Pedal to start":"Tap Start";}
        else if(!riding && ride.pausedByUser){color=FAINT;word="Paused";card="Workout paused";}
        else if(!riding){color=FAINT;word="Paused";card=auto?"Pedal to resume":"Paused";}
        boolean warning=riding && state==WatchGate.State.WARNING;
        gateCell.set(word,riding);if(warning)gateCell.value.setTextColor(WARN);
        gateCell.note(note,warning?WARN:TERTIARY);
        if(!Integer.valueOf(color).equals(gateCell.label.getTag())){gateCell.label.setTag(color);gateCell.label.setCompoundDrawablesRelativeWithIntrinsicBounds(null,null,null,null);u.dotted(gateCell.label,color==SELECTED?TEXT:color==DANGER?GOLD:color);}
        MainActivity.setText(pausedCard,card);
        if(state!=WatchGate.State.PAUSED)pausedCard.setVisibility(View.GONE);
        deck.update(ride);
        labels();
        pauseButton.setImageDrawable(u.icon(riding?R.drawable.ic_pause:R.drawable.ic_play,TEXT));pauseButton.setContentDescription(riding?"Pause workout":none?"Start workout":"Resume workout");
        Ui.enable(end,!none); // nothing to end before the ride starts
    }
    /** Playing now: ScreenSleep gives it longer before the screen goes dark. */
    boolean videoPlaying(){return pagePlaying;}
    /** Back closes an open drawer first, even in full screen, where the site's full-screen view would otherwise take it. */
    @Override public boolean dispatchKeyEvent(KeyEvent e){
        if(e.getKeyCode()!=KeyEvent.KEYCODE_BACK || edges==null || !edges.isOpen())return super.dispatchKeyEvent(e);
        if(e.getAction()==KeyEvent.ACTION_UP)edges.back();
        return true;
    }
    /** Pause is the rider's own (pedaling won't undo it); Start and Resume ask the service, which may refuse another kind of ride. */
    private void togglePause(){
        if(resistanceControl!=null){resistanceControl.update();resistanceControl.boxed(box);}
        if(ride==null || !attached)return;
        if(ride.engine.active)ride.userPause();
        else{ride.arm("watch",title());if(!ride.startArmed())return;}
        ui.removeCallbacks(tick);tick.run();
    }

    private void minimumSheet(){
        if(ride==null || gate==null)return;
        Household h=house;String who=ride.rider;
        Ui.Sheet s=u.sheet("Playback minimum",null);s.body.addView(u.gap(18));
        s.body.addView(WatchScreen.minimumControls(u,h,who,()->gate.retune(h.watchMinRpm(who),h.watchMinWatts(who),h.watchDelay(who))));
        immersiveAfter(s.action("Done",Style.PRIMARY,null,true).show(560));
    }
    private final EndRide.Done ended=new EndRide.Done(){
        public void saved(){MainActivity.fromVideo(WatchActivity.this,new Intent().putExtra("ride","saved"));finish();}
        public void discarded(){MainActivity.fromVideo(WatchActivity.this,new Intent().putExtra("ride","discarded"));finish();}
        public void failed(){immersiveAfter(u.sheet("Ride not saved","Something went wrong saving. The ride is still paused, so nothing is lost.").action("OK",Style.PRIMARY,null,true).show());}
    };
    private void endWorkout(){immersiveAfter(EndRide.ask(this,u,ride,ended));}
    /** The ride menu over the show: other screens go back to the main app; another service opens here and the ride carries on. */
    private void openMenu(){
        if(resistanceControl!=null){resistanceControl.update();resistanceControl.boxed(box);}
        if(ride==null || !attached)return;
        immersiveAfter(RideMenu.show(this,u,ride,new RideMenu.Callbacks(){
            public void go(MainActivity.Screen screen){MainActivity.fromVideo(WatchActivity.this,new Intent().putExtra("go",screen.name()));finish();}
            public void watch(String id){switchService(id);}
            public void toggle(){togglePause();}
            public String watching(){return service.id;}
            public void shown(Ui.Sheet s){immersiveAfter(s);}
            public void saved(){ended.saved();}
            public void discarded(){ended.discarded();}
            public void failed(){ended.failed();}
        }));
    }
    /** Opens another service in place. The ride isn't paused on the way; the new screen relabels it ("Watching YouTube"). */
    private void switchService(String id){
        if(id.equals(service.id))return;
        setIntent(getIntent().putExtra("service",id));recreate();
    }
    private void account(){immersiveAfter(StreamingAccount.show(this,u,service.id,service.name,this::resetService,null));}
    /** Signs this bike out of the service: a fresh page, then the service's sites' cookies and storage cleared, then its home. */
    private void resetService(){
        if(fullScreen && session!=null)session.exitFullScreen();
        closeSession();openSession();
        java.util.List<GeckoResult<Void>> clearing=new java.util.ArrayList<>();java.util.Set<String> bases=new java.util.LinkedHashSet<>();
        for(String d:StreamingAccount.watchDomains(service))bases.add(baseDomain(d));
        for(String b:bases)clearing.add(GeckoHost.forget(this,b));
        Runnable home=()->{if(!isFinishing() && !isDestroyed())goHome();};
        GeckoResult.allOf(clearing).accept(done->home.run(),e->{android.util.Log.w("WatchActivity","Reset didn't finish clearing: "+e);home.run();});
    }
    /** The site a host belongs to, as the engine clears it ("accounts.google.com" → "google.com"). */
    static String baseDomain(String host){
        String[] p=host.toLowerCase(Locale.ROOT).split("\\.");
        return p.length<=2?host.toLowerCase(Locale.ROOT):p[p.length-2]+"."+p[p.length-1];
    }
    /** "Who's riding?" before the show, when the bike's been idle a while. Pedaling won't start a ride until someone's picked. */
    private void askRider(){
        if(picker!=null || ride==null)return;
        ride.disarm("watch");
        picker=RiderPicker.show(this,u,root,this::riderChosen);
    }
    private void riderChosen(String name){
        picker=null;if(ride==null || !attached)return;
        if(!name.equals(ride.rider))ride.chooseRider(name); // rideChanged follows the new rider
        ride.arm("watch",title());
        if(!loaded){loaded=true;load();}
    }
    /** Dialogs bring the system bars back; hide them again once a sheet closes. */
    private void immersiveAfter(Ui.Sheet s){if(s!=null)s.dialog.setOnDismissListener(d->immersive());}
    private void immersive(){
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY|View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
    }
    /** Follows a change of rider (their minimum; with no ride yet, their place in this service) and says who's riding when pedaling starts the ride. */
    @Override public void rideChanged(){
        if(resistanceControl!=null){resistanceControl.update();resistanceControl.boxed(box);}
        if(ride==null || !attached)return;
        if(box){ // just video: a change of rider only changes whose minimum holds the box
            if(!ride.rider.equals(rider)){rider=ride.rider;if(gate!=null)gate.retune(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchDelay(rider));}
            seenAutoStarts=ride.autoStarts;return;
        }
        if(!ride.rider.equals(rider)){
            boolean unfinished=ride.engine.active || ride.engine.durationMs>0;
            if(!unfinished)remember(); // a ride handed over was this rider's by mistake; otherwise keep the old rider's place
            rider=ride.rider;if(gate!=null)gate.retune(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchDelay(rider));
            if(loaded && !unfinished)load();
        }
        if(ride.autoStarts!=seenAutoStarts){seenAutoStarts=ride.autoStarts;RiderPicker.banner(this,u,root,14,ride,RiderRules.bannerLeft(ride.autoStartAt,SystemClock.elapsedRealtime()),this::immersiveAfter);}
        edges.update();
    }
    @Override public void onBackPressed(){
        if(picker!=null){FrameLayout p=picker;RiderPicker.close(p);riderChosen(rider);return;} // keeps the current rider
        if(edges.back())return;
        if(fullScreen && session!=null){session.exitFullScreen();return;}
        if(canGoBack && session!=null){if(!box){boxLaunch=false;youtubeBoxUrl=null;youtubeBoxTitle=null;}session.goBack();return;}
        leave();
    }
    /** Back to the app's own screen (this one runs in its own task). */
    private void leave(){if(isFinishing())return;MainActivity.fromVideo(this,null);finish();}
    @Override protected void onStart(){super.onStart();bound=bindService(new Intent(this,RideService.class),connection,BIND_AUTO_CREATE);}
    @Override protected void onResume(){
        super.onResume();if(session!=null && !rendererGone)session.setActive(true);immersive();
        if(leftBox){leftBox=false;if(ride!=null && attached && picker==null)watchRules(false);} // expanded: full Watch mode again
        else if(ride!=null && attached && picker==null && !box && !boxLaunch)ride.arm("watch",title());
    }
    /** Leaving Watch remembers and pauses the show while the cycling session carries on. */
    @Override protected void onPause(){
        if(box || isInPictureInPictureMode() || rendererGone){super.onPause();return;} // going into the box: the show plays on, the ride is left as it is
        remember();holdNow();if(session!=null)session.setActive(false);
        if(ride!=null){ride.disarm("watch");if(!ride.pausedByUser && (ride.engine.active || ride.engine.durationMs>0))ride.arm("free","");}
        super.onPause();
    }
    /** Pauses the page's media now, whether or not the page is connected yet (a page still loading gets it as it connects). */
    private void holdNow(){
        if(media!=null && mediaPlaying){media.pause();heldByMedia=true;}
        if(bridge!=null)bridge.call("watch.hold",null,null);
    }
    @Override protected void onStop(){
        // Android may stop the activity underneath another app while its PiP window remains visible.
        // Keep the live page and ride binding in that case; a screen-off or a real close still cleans up.
        android.os.PowerManager power=(android.os.PowerManager)getSystemService(POWER_SERVICE);
        if(!leftBox && (box || isInPictureInPictureMode()) && !rendererGone && power!=null && power.isInteractive()){
            super.onStop();return;
        }
        if(leftBox){leftBox=false;closeBox();} // the box was dismissed (Android's own close): it goes, its place remembered
        else if(box && !rendererGone){remember();holdNow();boxPaused=true;} // the screen went off under the box: hold it until it's seen again
        ui.removeCallbacksAndMessages(null);if(ride!=null)ride.removeListener(this);attached=false;if(bound){unbindService(connection);bound=false;}ride=null;super.onStop();
    }
    // A site's full screen is left first, then the page closes with its bridge and recovery card.
    @Override protected void onDestroy(){
        ui.removeCallbacksAndMessages(null);if(ride!=null)ride.removeListener(this);if(bound){unbindService(connection);bound=false;}ride=null;Mixer.unlisten(mix);VideoBox.closed(this);
        if(fullScreen && session!=null && session.isOpen())session.exitFullScreen();
        closeSession();if(web!=null && root!=null)root.removeView(web);
        super.onDestroy();
    }

    // ---------------------------------------------------------------- the video box (picture-in-picture)
    /** Pop out: the show shrinks into a box that floats over everything. The ride carries on exactly as it is. */
    void popOut(){
        if(box || isFinishing() || session==null)return;
        if(!VideoBox.supported(this)){boxLaunch=false;u.sheet("No video box on this tablet","Android on this tablet doesn’t offer picture-in-picture.").action("OK",Style.PRIMARY,null,true).show();return;}
        if(edges!=null)edges.close();
        if(picker!=null){FrameLayout p=picker;picker=null;RiderPicker.close(p);}
        // Just expanded: Android is still bringing the box back to full screen; going straight back in mid-way can lose the task.
        long settle=boxLeftAt<0?0:boxLeftAt+1200-SystemClock.elapsedRealtime();
        if(settle>0){ui.removeCallbacks(popAgain);ui.postDelayed(popAgain,settle);return;}
        // Straight into a box ("YouTube in a box"): the page needs its full-screen size first, which it keeps in the box.
        if((web.getWidth()==0 || web.getHeight()==0) && layoutWaits++<40){ui.postDelayed(this::popOut,50);return;}
        remember();
        if(prepareYoutubeBox())return;
        webW=web.getWidth();webH=web.getHeight();
        if(webW==0 || webH==0){android.util.DisplayMetrics dm=getResources().getDisplayMetrics();webW=dm.widthPixels;webH=dm.heightPixels-deck.height();}
        boxPaused=shown==WatchGate.State.PAUSED; // the gate held it in Watch mode: the box decides afresh
        boxWant=true;box=true;
        boolean ok;
        try{ok=enterPictureInPictureMode(VideoBox.params(this,true,videoBounds()));}catch(RuntimeException e){ok=false;}
        if(!ok){box=false;boxLaunch=false;deck.view.setVisibility(View.VISIBLE);boxNote.setVisibility(View.GONE);u.sheet("Couldn’t pop out","Android didn’t open the video box this time. The show keeps playing here.").action("OK",Style.PRIMARY,null,true).show();return;}
        boxLaunch=false;boxShownWant=true;
        if(ride!=null && "watch".equals(ride.armedMode()))ride.disarm("watch"); // pedaling now starts whatever the screen underneath arms
        MainActivity.fromVideo(this,null); // the box opens over this app, whatever Android last resumed
    }
    private final Runnable popAgain=this::popOut;
    /** Keep YouTube's official player in the box, without retaining its watch page and recommendation feed. */
    private boolean prepareYoutubeBox(){
        if(!"youtube".equals(service.id) || youtubeBoxUrl!=null || youtubeBoxPage())return false;
        String current=pageUrl,id=ScenicRules.videoId(current);if(id==null)return false;
        long seconds=WatchResume.samePage(stateUrl,current)&&mainAt>=0?(long)mainAt:0;
        youtubeBoxUrl=current;youtubeBoxTitle=pageTitle;boxLaunch=true;
        String embed="https://www.youtube.com/embed/"+id+"?autoplay=1&playsinline=1&start="+seconds;
        if(Mixer.effective(this,MixRules.Channel.VIDEO)==0)embed+="&mute=1";
        resumePending=false;seekWatching=false;restoreUrl=embed;stateUrl=null;mainAt=-1;mainLength=0;pageVideos=-1;pagePlaying=false;
        if(recovery!=null)recovery.begin(embed);
        // YouTube's embedded player needs to know who embeds it: the installed app's identity, as the page's referrer.
        String app="https://"+getPackageName()+"/";
        session.load(new GeckoSession.Loader().uri(embed).referrer(app)
            .additionalHeaders(java.util.Collections.singletonMap("Referer",app)).headerFilter(GeckoSession.HEADER_FILTER_UNRESTRICTED_UNSAFE));
        ui.removeCallbacks(tick);ui.post(tick);return true;
    }
    private boolean youtubeBoxPage(){return session!=null && "youtube".equals(service.id) && WatchResume.path(pageUrl).startsWith("/embed/");}
    /** Expanding restores the normal page, including browsing/sign-in and the current video position. */
    private void restoreYoutubePage(){
        if(youtubeBoxUrl==null)return;
        if(youtubeBoxPage()){
            remember();String page=WatchResume.withStart(youtubeBoxUrl,mainAt>=0?(long)mainAt:0);
            resumePending=false;seekWatching=false;restoreUrl=page;open(page);
        }
        youtubeBoxUrl=null;youtubeBoxTitle=null;
    }
    /** Where the video is on screen now, for Android's grow-into-the-box animation. */
    private Rect videoBounds(){Rect r=new Rect();return web.getGlobalVisibleRect(r)?r:null;}
    @Override public void onPictureInPictureModeChanged(boolean inBox,Configuration config){
        super.onPictureInPictureModeChanged(inBox,config);
        if(resistanceControl!=null)resistanceControl.boxed(inBox);
        if(inBox){
            box=true;
            FrameLayout.LayoutParams note=(FrameLayout.LayoutParams)boxNote.getLayoutParams();note.topMargin=u.dp(8);boxNote.setLayoutParams(note);
            deck.view.animate().cancel();deck.view.setAlpha(1f);deck.view.setVisibility(View.GONE);pausedCard.setVisibility(View.GONE);edges.setVisible(false);
            // Only the show's video, at the box's own size: the page shrinks to the box and the video is pinned to fill it, the
            // rest of the page left unpainted (painting a whole screen of page behind a small box runs the tablet's memory out).
            web.setLayoutParams(pageParams());if(recovery!=null)recovery.bottom(0);
            if(session!=null)session.setActive(true);
            VideoBox.opened(this);
            boxTipUntil=VideoBox.tipDue(this)?SystemClock.elapsedRealtime()+VideoBox.TIP_MS:0;
            ui.removeCallbacks(fit);ui.post(fit);
            ui.removeCallbacks(tick);ui.post(tick);
        }else{
            box=false;leftBox=true;boxLeftAt=SystemClock.elapsedRealtime();
            ui.removeCallbacks(fit);if(!rendererGone && bridge!=null)bridge.call("watch.unpin",null,null);
            web.setLayoutParams(pageParams());if(recovery!=null)recovery.bottom(deck.height());
            deck.view.setVisibility(View.VISIBLE);deck.view.setAlpha(1f);boxNote.setVisibility(View.GONE);edges.setVisible(true);
            shown=boxPaused?WatchGate.State.PAUSED:WatchGate.State.PLAYING; // Watch mode's gate takes over (and resumes what the box held)
            VideoBox.closed(this);
            if(!isFinishing() && !rendererGone)restoreYoutubePage();
        }
    }
    /** Pins the show's own video to fill the box (the page's other content stays unpainted); again every 2 s, as sites swap players. */
    private final Runnable fit=()->{
        if(!box || session==null || rendererGone)return;
        if(fullScreen || youtubeBoxPage())return; // retain the official embedded player's controls and branding
        poll("watch.pin",PageBridge.args("min",MIN_SECONDS),null);
    };
    /** A YouTube home/feed preview is not the video the rider chose. */
    private boolean boxContentPage(){return !"youtube".equals(service.id) || ScenicRules.videoId(pageUrl)!=null;}
    /** The box's Play: the page's MediaSession when it has one, and the box's video itself (YouTube's player first). */
    private void boxPlay(){
        if(media!=null && !mediaPlaying)media.play();
        heldByMedia=false;
        poll("watch.boxPlay",PageBridge.args("min",MIN_SECONDS),null);
    }
    /** Keep the page full size and interactive until the selected video is actually playing. */
    private void awaitBoxVideo(){
        if(!boxLaunch || boxChecking || !boxContentPage() || isFinishing() || (youtubeBoxUrl!=null && !youtubeBoxPage()) || bridge==null || !bridge.connected())return;
        boxChecking=true;String url=pageUrl;
        bridge.call("watch.boxReady",PageBridge.args("min",MIN_SECONDS),ready->{
            boxChecking=false;
            if(boxLaunch && !isFinishing() && !rendererGone && java.util.Objects.equals(url,pageUrl) && Boolean.TRUE.equals(ready))popOut();
        });
    }
    /**
     * Twice a second in the box: the rider's play/pause, and (with "Pause the box when I stop pedaling") their minimum, decide
     * whether the show plays. Pedaling alone counts here, not the ride: the box never looks at or changes the ride.
     */
    private void boxTick(){
        long now=SystemClock.elapsedRealtime();BikeTelemetry.Sample s=ride.latest;boolean fresh=s!=null && s.fresh();
        boolean gateOn=house.boxGate(rider);
        WatchGate.State state=gateOn?gate.update(now,fresh,fresh?s.cadence:0,fresh?s.watts:0):WatchGate.State.PLAYING;
        boolean play=boxWant && state!=WatchGate.State.PAUSED;
        if(!play){hold();boxPaused=true;}
        else if(boxContentPage() && (boxPaused || (!pagePlaying && pageVideos>0)) && now-lastBoxPlayAt>=1500){
            lastBoxPlayAt=now;boxPlay();boxPaused=false;
        }else if(boxContentPage() && ticks%4==0 && youtube())poll("watch.autoplay",null,null); // a chosen YouTube video the page didn't start
        if(boxWant)memoryPaused=false;
        String note=boxLaunch?"Pick a video":now<boxTipUntil?VideoBox.TIP:pageVideos==0?"Expand it to pick a video":!boxWant?(memoryPaused?"Paused to free memory":"Paused"):state==WatchGate.State.PAUSED?"Pedal to play":state==WatchGate.State.WARNING?"Pausing in "+gate.secondsLeft(now):"";
        MainActivity.setText(boxNote,note);boxNote.setVisibility(note.isEmpty()?View.GONE:View.VISIBLE);
        if(box && boxWant!=boxShownWant){boxShownWant=boxWant;try{setPictureInPictureParams(VideoBox.params(this,boxWant,null));}catch(RuntimeException ignored){}}
        String url=pageUrl;poll("watch.state",PageBridge.args("min",MIN_SECONDS),r->mediaState(r,url));
        if(boxLaunch)awaitBoxVideo();
        if(++ticks%4==0){ui.post(fit);volume(false);}
        if(ticks%20==0)remember();
    }
    /** The box's play/pause button. */
    @Override public void toggleBox(){boxWant=!boxWant;if(box && ride!=null && gate!=null){ui.removeCallbacks(tick);tick.run();}}
    /** Back or forward on the show's own video (the main one). The ride isn't touched: seeking adds no ride time. */
    @Override public void seekBox(int seconds){
        if(bridge==null || rendererGone)return;
        bridge.call("watch.seekBy",PageBridge.args("seconds",seconds,"min",MIN_SECONDS),null);
    }
    /**
     * Memory running short with a box open (it plays beside everything else on a small tablet): first the site's own player is asked for a
     * lower quality where it offers one (YouTube's); if it gets critical the box pauses, saying why. The ride is never touched.
     */
    @Override public void onTrimMemory(int level){
        super.onTrimMemory(level);
        if(!box || bridge==null || rendererGone || level>=TRIM_MEMORY_UI_HIDDEN)return;
        if(level>=TRIM_MEMORY_RUNNING_LOW)bridge.call("watch.lowQuality",null,null);
        if(level>=TRIM_MEMORY_RUNNING_CRITICAL && boxWant){
            android.util.Log.i("VideoBox","Memory is critical: the box pauses (the ride carries on)");
            boxWant=false;memoryPaused=true;ui.removeCallbacks(tick);tick.run();
        }
    }
    private boolean memoryPaused;
    /** The box's close button, Android's own close, or a new Watch screen or box replacing this one. Its place is remembered. */
    @Override public void closeBox(){if(isFinishing())return;remember();if(!rendererGone)holdNow();VideoBox.closed(this);finish();}

    // ---------------------------------------------------------------- volume, and music over the show
    /** The mixer, with this visit's "Keep music playing" when a music service is open. */
    private void volumeSheet(){
        MusicPlayer m=MusicPlayer.current();
        MixerSheet.Keep keep=m==null || !m.loaded()?null:new MixerSheet.Keep(){
            public boolean on(){return keepMusic;}
            public void toggle(){MusicPlayer p=MusicPlayer.current();if(p==null || !p.loaded())return;keepMusic=!keepMusic;if(keepMusic)p.play();else p.pause();}
        };
        immersiveAfter(MixerSheet.show(this,u,MixerSheet.local(this),keep));
    }
    /** The mixer's Video level on the page's own players: at once on a change, and as the page reads. */
    private final Mixer.Listener mix=()->volume(true);
    private void volume(boolean changed){
        if(bridge==null || !loaded || rendererGone)return;
        float v=Mixer.effective(this,MixRules.Channel.VIDEO);
        if(!changed && !MixRules.reapply(v,Mixer.touched(this,MixRules.Channel.VIDEO)))return;
        JSONObject args=PageBridge.args("volume",(double)MixRules.clamp(v));
        if(changed)bridge.call("watch.volume",args,null);else poll("watch.volume",args,null);
    }
}
