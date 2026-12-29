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
 * Watch mode: a streaming service in the app's own browser (GeckoView, bundled: GeckoHost), kept playing only while the rider
 * holds their minimum. Riders sign in on each service's own pages; the app never sees or stores passwords. Opening Watch
 * doesn't start a ride: pedaling (or Start) does, and it records a normal ride. Each rider reopens a service where they left off.
 *
 * The page is controlled through the ridebridge extension's Watch handlers (assets/ridebridge/watch.js, via PageBridge), and the
 * gate also pauses and resumes through GeckoView's MediaSession when the page has an active one.
 *
 * Pop out shrinks the show into a video box (Android's picture-in-picture, VideoBox) that keeps playing over the rest of Ride
 * Together and other apps. The box is just video: it never starts, pauses or relabels a ride, and pedaling while
 * it's open starts whatever ride the screen underneath would. "Apply to Mini Player" in the rider's minimum (on by
 * default) holds it below that. Expanding the box brings back full Watch mode and its rules. "YouTube in a box" opens
 * straight into a box. "Keep music playing" lets Ride Together's music carry on over a show the rider has muted.
 */
public final class WatchActivity extends Activity implements RideService.Listener, VideoBox.Host, VideoScreen {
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
    /** QA package only: a local test page with the generated test video, never a real service. */
    static final Service QA_LOCAL=new Service("qa","QA test video","about:blank",false);
    static Service byId(String id){for(Service s:SERVICES)if(s.id.equals(id))return s;return BuildFlags.QA && "qa".equals(id)?QA_LOCAL:SERVICES[0];}
    /** A video link the rider typed (a workout video, say): https only, its own site's video only. YouTube links open as YouTube. */
    static final String LINK="link";
    static Service link(String url){String host=WatchResume.host(url);return new Service(LINK,host.startsWith("www.")?host.substring(4):host,url,false,host);}
    /** An https link with a host and no user info, short enough to be a real address; null otherwise. */
    static String cleanLink(String typed){
        if(typed==null)return null;String t=typed.trim();
        if(!t.contains("://"))t="https://"+t;
        if(t.length()>2048 || !t.regionMatches(true,0,"https://",0,8) || t.chars().anyMatch(ch->ch<=' '))return null;
        String h=WatchResume.host(t);return h.isEmpty() || !h.contains(".") || NetRules.closed(t)?null:t;
    }
    static boolean youtubeLink(String url){String h=WatchResume.host(url);return h.equals("youtu.be") || WatchResume.owns(h,SERVICES[2].hosts);}

    private Ui u;
    private Household house;
    private Service service;
    private String rider;
    // The page: Ride Together's own browser engine. url, title and canGoBack follow the session's delegates.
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
     * The ride's numbers along the bottom (RideDeck), as on the bike's own class screen, with this screen's controls at its right
     * end. The page (and a site's own full screen) sits above it, so it never covers a service's controls, and it never folds.
     */
    private RideDeck deck;
    private RideDeck.Cell gateCell;
    private RideDeck.Controls controls;
    private TextView pausedCard,qaState;
    // What pauses the show, while its sheet is open.
    private WatchScreen.Minimum minimum;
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
    private EdgeDrawers edges;
    private boolean pagePlaying;
    private final WatchEnd watchEnd=new WatchEnd();
    // The video box (picture-in-picture). box: in it now (or going in). boxLaunch: opened straight into one (YouTube in a box).
    // boxWant: the rider's play/pause from the box's button. boxPaused: this screen paused the page's media while boxed.
    // leftBox: just expanded, so Watch mode's rules apply again as it comes back.
    private boolean box,boxLaunch,boxChecking,boxWant=true,boxPaused,boxShownWant=true,leftBox,keepMusic,stopped;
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
            ride=((RideService.LocalBinder)b).service();rider=ride.rider;watchEnd.from(ride.savedFromWatch,ride.discardedFromWatch,ride.failedFromWatch);
            if(box || boxLaunch){
                // A box is just video: the ride is left exactly as it is (no label, no arming, no "finish first").
                gate=new WatchGate(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchGrace(rider));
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
        if(ride.engine.active && takes())ride.startLabeled("watch",title());
        boolean ask=first && !unfinished && RiderRules.pickerDue(false,RideService.lastUsedAt,SystemClock.elapsedRealtime()); // back after a long while: who's riding?
        seenAutoStarts=ride.autoStarts;
        if(!ask)arm(); // otherwise pedaling (or Start) begins the ride
        if(gate==null)gate=new WatchGate(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchGrace(rider));
        if(!attached){attached=true;ride.addListener(WatchActivity.this);ui.removeCallbacks(tick);ui.post(tick);}
        if(ask)askRider();
        else if(!loaded){loaded=true;load();} // nothing loads, so nothing plays, until the gate is running
    }
    /** The ride may take this show's name. Not while a class or a game is unfinished: a box opened beside one and made large is still only a video. */
    private boolean takes(){return RideMenu.finishFirst(ride,"watch",title()).isEmpty();}
    private void arm(){if(takes())ride.arm("watch",title());else ride.arm("free","");}
    /** Reads the page's media state (watch.state). The big card shows only while the show is held: by the gate, or because no ride is running. */
    private void mediaState(Object raw,String url){
        if(!(raw instanceof JSONObject) || isFinishing())return;
        JSONObject f=(JSONObject)raw;
        int videos=f.optInt("videos",0),playing=f.optInt("playing",0),held=f.optInt("held",0);
        double at=f.optDouble("at",-1),length=f.optDouble("length",0);
        if(Double.isNaN(at))at=-1;if(Double.isNaN(length))length=0;
        mainAt=at;mainLength=length;stateUrl=url;pagePlaying=playing>0;pageVideos=videos;
        pausedCard.setVisibility(!box && !failed() && shown==WatchGate.State.PAUSED && (riding?held>0:videos>0)?View.VISIBLE:View.GONE);
        if(qaState!=null)MainActivity.setText(qaState,"QA video state "+videos+":"+playing+(at>=0?" at "+(int)at+"s":""));
        if(resumePending)resume(at,length,f.optBoolean("started"),f.optBoolean("seeked"),url);
    }
    /** The recovery page stands in the show's place: nothing here plays by pedaling. */
    private boolean failed(){return recovery!=null && recovery.showing();}
    /** Puts a reopened show back where this rider left it: once, and only if neither the service nor the rider already moved it. */
    private void resume(double at,double length,boolean started,boolean seeked,String url){
        if(!seekWatching)return; // the remembered page hasn't loaded yet
        boolean qa=service==QA_LOCAL;
        WatchResume.Step step=!qa && !WatchResume.samePage(restoreUrl,url)?WatchResume.Step.DONE:WatchResume.step(restored.position,restored.length,qa,at,length,started,seeked);
        if(step==WatchResume.Step.WAIT)return;
        resumePending=false;
        if(step==WatchResume.Step.SEEK)bridge.call("watch.resumeSeek",PageBridge.args("at",restored.position,"min",minSeconds()),null);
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
            String url=pageUrl;poll("watch.state",PageBridge.args("min",minSeconds()),r->mediaState(r,url));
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
        if(GeckoHost.refuse(this)){finish();return;} // no web engine on the bike yet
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
        deck=new RideDeck(u,false);
        web=new GeckoView(this);web.setBackgroundColor(0xff000000);web.coverUntilFirstPaint(0xff000000);
        // The page sits above the deck, from the top of the screen: each site's own header (its Sign in button) and its player's
        // controls stay reachable, and nothing of Ride Together's covers them. A site's own full screen fills the same space,
        // so the deck stays in view under the show.
        root.addView(web,pageParams());
        openSession();
        buildDeck();
        edges=EdgeDrawers.install(this,u,root,host,false); // the month's race from the left edge, over the show
        // In the box: one small line when the box is held ("Pedal to play"), and nothing else over the video. Opening straight
        // into a box, it sits at the page's top while the rider picks a video, so browsing stays usable until one plays.
        boxNote=WatchScreen.boxNote(u,root);
        Mixer.listen(mix);if(BuildFlags.QA)qaLast=new java.lang.ref.WeakReference<>(this);
        setContentView(root);immersive();
    }
    /** "Desktop site" for the services that need it (Disney+, Hulu, YouTube TV) unless the rider switched it off in the ride menu. */
    private boolean desktop(){return service.desktop && getSharedPreferences("household",MODE_PRIVATE).getBoolean("watch-desktop:"+service.id,true);}
    /** A fresh page: its session (the shared web sign-ins), its bridge and its recovery card. */
    private void openSession(){
        session=GeckoHost.session(this,u,GeckoHost.WEB,desktop());
        configure(session);
        bridge=new PageBridge(session);
        web.setSession(session);
        pageUrl=null;pageTitle=null;canGoBack=false;fullScreen=false;media=null;mediaPlaying=false;heldByMedia=false;
        recovery=new WebRecovery(session,root,u,0,()->service.name,this::goHome,this::account);recovery.bottom(box?0:deck.barHeight());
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
    /** Shows shorter than this are previews or ads (the QA video is short, so it counts at any length). */
    private int minSeconds(){return service==QA_LOCAL?0:60;}
    private boolean youtube(){return service.id.startsWith("youtube");}
    private void open(String url){if(recovery!=null)recovery.begin(url);session.loadUri(url);}
    /** Opens where this rider left off in this service (within 30 days), or the service's home. */
    private void load(){
        if(startUrl!=null){restored=null;resumePending=false;seekWatching=false;restoreUrl=startUrl;open(startUrl);return;} // a typed link opens as typed
        WatchMemory m=WatchMemory.load(house.prefs,rider,service);
        restored=m;resumePending=m!=null && m.hasPosition() && m.position>=10;seekWatching=false;
        if(service==QA_LOCAL){loadQa();return;}
        String url=m==null || NetRules.closed(m.url)?service.url:m.url;
        if(resumePending && youtube() && WatchResume.watchPage(url))url=WatchResume.withStart(url,(long)m.position); // YouTube starts there itself
        restoreUrl=url;open(url);
    }
    private void loadQa(){
        open(qaPage(this,"watch.html","<!doctype html><html><head><meta name='viewport' content='width=device-width'><title>QA player check</title></head><body style='margin:0;background:#000'><video src='player_check.mp4' autoplay muted loop playsinline style='width:100%;height:100vh;display:block' onclick='if(!document.fullscreenElement)this.requestFullscreen()'></video>"
            // Below the video, a long feed of cards (as a streaming site's page has), so the box's rendering cost is measured honestly.
            +"<div id='qa-feed' style='padding:24px'></div><script>var f=document.getElementById('qa-feed');for(var i=0;i<120;i++){var d=document.createElement('div');"
            +"d.style.cssText='height:220px;margin:0 0 16px;border-radius:16px;background:linear-gradient(135deg,hsl('+(i*37%360)+',70%,45%),hsl('+(i*53%360)+',60%,25%));color:#fff;font:28px sans-serif;padding:20px;box-shadow:0 8px 24px rgba(0,0,0,.5)';"
            +"d.textContent='QA feed card '+i+' · not a real service';f.appendChild(d);}</script></body></html>"));
    }
    /**
     * QA package only: a page around the generated test video, written to the app's cache beside a copy of the video and served
     * from 127.0.0.1 (QaPages): the page bridge's content scripts don't run on file: pages. "about:blank" outside QA builds.
     */
    static String qaPage(Context c,String name,String html){
        if(!BuildFlags.QA || BuildFlags.PREVIEW_RESOURCE==0)return "about:blank";
        java.io.File dir=new java.io.File(c.getCacheDir(),"ride-qa");
        if(!dir.isDirectory() && !dir.mkdirs())return "about:blank";
        java.io.File video=new java.io.File(dir,"player_check.mp4"),page=new java.io.File(dir,name);
        try{
            if(video.length()==0)try(java.io.InputStream in=c.getResources().openRawResource(BuildFlags.PREVIEW_RESOURCE);java.io.OutputStream out=new java.io.FileOutputStream(video)){
                byte[] b=new byte[65536];int n;while((n=in.read(b))>0)out.write(b,0,n);
            }
            try(java.io.OutputStream out=new java.io.FileOutputStream(page)){out.write(html.getBytes(java.nio.charset.StandardCharsets.UTF_8));}
        }catch(java.io.IOException e){android.util.Log.w("WatchActivity","QA page not written: "+e);return "about:blank";}
        int port=QaPages.port(dir);
        return port<0?"about:blank":"http://"+QaPages.HOST+":"+port+"/"+name;
    }
    /** A QA test page's address (only ever QaPages's own, on this tablet). */
    static boolean qaAddress(Uri url){return BuildFlags.QA && "http".equals(url.getScheme()) && QaPages.HOST.equals(url.getHost());}
    /**
     * QA package only: a tiny web server on 127.0.0.1 for the QA test pages and video in the app's cache (byte ranges, so the
     * video seeks). One per process, started with the first QA page.
     */
    static final class QaPages {
        static final String HOST="127.0.0.1";
        private static java.net.ServerSocket socket;
        private static java.io.File root;
        static synchronized int port(java.io.File dir){
            if(!BuildFlags.QA)return -1;
            root=dir;
            if(socket!=null && !socket.isClosed())return socket.getLocalPort();
            try{socket=new java.net.ServerSocket(0,8,java.net.InetAddress.getByName(HOST));}catch(java.io.IOException e){return -1;}
            java.net.ServerSocket server=socket;
            Thread t=new Thread(()->{
                while(!server.isClosed()){
                    try{java.net.Socket c=server.accept();Thread w=new Thread(()->serve(c),"qa-page");w.setDaemon(true);w.start();}catch(java.io.IOException e){return;}
                }
            },"qa-pages");
            t.setDaemon(true);t.start();
            return socket.getLocalPort();
        }
        private static void serve(java.net.Socket client){
            try(java.net.Socket s=client){
                s.setSoTimeout(15000);
                java.io.BufferedReader in=new java.io.BufferedReader(new java.io.InputStreamReader(s.getInputStream(),java.nio.charset.StandardCharsets.ISO_8859_1));
                String line=in.readLine();if(line==null)return;
                String[] request=line.split(" ");String path=request.length>1?request[1]:"/";
                long from=-1,to=-1;
                for(String h;(h=in.readLine())!=null && !h.isEmpty();){
                    if(!h.regionMatches(true,0,"Range: bytes=",0,13))continue;
                    String[] r=h.substring(13).trim().split("-",-1);
                    try{from=Long.parseLong(r[0]);to=r.length>1 && !r[1].isEmpty()?Long.parseLong(r[1]):-1;}catch(NumberFormatException e){from=-1;to=-1;}
                }
                String name=path.replaceFirst("^/","").replaceAll("[?#].*$","");
                java.io.File f=new java.io.File(root,name);
                java.io.OutputStream out=s.getOutputStream();
                if(name.isEmpty() || name.contains("/") || name.contains("..") || !f.isFile()){
                    out.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".getBytes(java.nio.charset.StandardCharsets.ISO_8859_1));return;
                }
                long length=f.length();boolean partial=from>=0 && from<length;
                if(!partial){from=0;to=length-1;}else if(to<0 || to>=length)to=length-1;
                String head=(partial?"HTTP/1.1 206 Partial Content\r\nContent-Range: bytes "+from+"-"+to+"/"+length+"\r\n":"HTTP/1.1 200 OK\r\n")
                    +"Content-Type: "+(name.endsWith(".mp4")?"video/mp4":"text/html; charset=utf-8")+"\r\nContent-Length: "+(to-from+1)
                    +"\r\nAccept-Ranges: bytes\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n";
                out.write(head.getBytes(java.nio.charset.StandardCharsets.ISO_8859_1));
                if(!"HEAD".equals(request[0]))try(java.io.RandomAccessFile file=new java.io.RandomAccessFile(f,"r")){
                    file.seek(from);byte[] b=new byte[65536];long left=to-from+1;int n;
                    while(left>0 && (n=file.read(b,0,(int)Math.min(b.length,left)))>0){out.write(b,0,n);left-=n;}
                }
                out.flush();
            }catch(java.io.IOException ignored){}
        }
    }
    /** Leaves the remembered page for the service's own home. */
    private void goHome(){
        if(!loaded || session==null)return;
        youtubeBoxUrl=null;youtubeBoxTitle=null;
        if(resumePending){resumePending=false;bridge.call("watch.resumeDone",null,null);}
        if(service==QA_LOCAL)loadQa();else open(service.url);
    }
    /** Saves this rider's place in this service: the page, its title and the show's position. Never cookies or passwords. */
    private void remember(){
        if(!loaded || session==null || rendererGone || LINK.equals(service.id))return; // a typed link isn't remembered
        boolean qa=service==QA_LOCAL;String actual=pageUrl;
        String url=qa?WatchMemory.QA_URL:youtubeBoxPage()&&youtubeBoxUrl!=null?youtubeBoxUrl:actual;
        if(url==null)return;
        if(!qa && url.startsWith("https://") && service.owns(WatchResume.host(url)) && WatchResume.home(url)){WatchMemory.forget(house.prefs,rider,service.id);return;} // back home: nothing to continue
        if(!qa){url=WatchResume.clean(url);if(youtube())url=WatchResume.withStart(url,0);}
        if(!WatchMemory.valid(service,url))return;
        WatchMemory old=WatchMemory.load(house.prefs,rider,service);boolean same=old!=null && (qa || WatchResume.samePage(old.url,url));
        String label=WatchResume.label(youtubeBoxPage()&&youtubeBoxTitle!=null?youtubeBoxTitle:pageTitle,service.name);if(label.isEmpty() && same)label=old.title;
        // Until a reopened show is back in place, its saved position stands.
        boolean known=!(resumePending && same) && (qa || WatchResume.samePage(stateUrl,actual)) && mainAt>=0 && WatchResume.plausible(mainLength,qa);
        WatchMemory.save(house.prefs,rider,service.id,new WatchMemory(url,label,known?mainAt:same?old.position:-1,known?mainLength:same?old.length:0,System.currentTimeMillis()));
    }
    /** Top-level pages here: https (and the engine's own about:, data: and blob:); the QA test page is served on this tablet. */
    private boolean allowed(Uri url){
        String scheme=url.getScheme();
        return "https".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme) || (service==QA_LOCAL && qaAddress(url));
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
                if(NetRules.closed(r.uri))return GeckoHost.allow(false);
                // Disney's home redirect can still use http. Upgrade owned top-level loads before the engine sends a request;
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
                if(NetRules.closed(r.uri))return GeckoHost.allow(false);
                return GeckoHost.allow("https".equals(scheme) || "http".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme) || "javascript".equals(scheme));
            }
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession g,String uri){return null;}
            @Override public GeckoResult<String> onLoadError(GeckoSession g,String uri,WebRequestError error){
                if(g==session && recovery!=null)recovery.error(uri,error);
                return null;
            }
        });
        s.setProgressDelegate(new GeckoSession.ProgressDelegate(){
            @Override public void onPageStart(GeckoSession g,String url){if(g==session){pagePlaying=false;pageVideos=-1;if(recovery!=null)recovery.started(url);}} // the last page's show is over
            @Override public void onPageStop(GeckoSession g,boolean success){
                if(g!=session)return;
                if(recovery!=null)recovery.stopped(success);
                String url=pageUrl;
                // The service's own error pages (a 404, a 503) get Ride Together's recovery card, as a failed load does.
                if(success && url!=null && url.startsWith("https://"))bridge.call("watch.status",null,status->{
                    if(status instanceof Number && ((Number)status).intValue()>=400 && recovery!=null && url.equals(pageUrl))recovery.http(url,((Number)status).intValue());
                });
                if(resumePending && !seekWatching && (service==QA_LOCAL || WatchResume.samePage(restoreUrl,url))){seekWatching=true;bridge.call("watch.seekWatch",null,null);}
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
    /** The page's content process died (Android reclaimed it, or it crashed): the show closes; Ride Together and the ride carry on. */
    private void pageGone(String why){
        if(rendererGone)return;rendererGone=true;
        android.util.Log.w("WatchActivity","The show's page stopped ("+why+"); closing it");
        String says=service.name+" stopped. Open it again from Watch.";
        if(!box && !isInPictureInPictureMode()){MainActivity.fromVideo(this,new Intent().putExtra("notice",says));finish();return;}
        VideoBox.closed(this);finish();Activity front=WakeWatcher.front();if(front!=null)new Ui(front).note(front,says); // whatever is under the box stays in front
    }
    /** The page: from the top of the screen down to the deck; the whole window in the video box. */
    private FrameLayout.LayoutParams pageParams(){FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,-1);p.bottomMargin=box?0:deck.barHeight();return p;}
    private void buildDeck(){
        // Back (the page shows which service it is), the ride's numbers, the show's state, the ride menu and Pause. What the page
        // itself can do is in the ride menu (acts).
        deck.lead(WatchScreen.back(u,this::leave));
        u.tappable(deck.heart.view,8,()->{if(ride!=null)immersiveAfter(HeartSheet.show(this,u,ride,null));});
        // Tapping the show's state adjusts the minimum without leaving it. A word, not a number: a size that fits "Pausing".
        gateCell=deck.extra("Show","",this::minimumSheet);gateCell.size(51);
        controls=deck.controls(this::openMenu,this::togglePause);
        root.addView(deck.view,new FrameLayout.LayoutParams(-1,deck.height(),Gravity.BOTTOM));
        pausedCard=WatchScreen.held(u,root,deck);qaState=WatchScreen.qaLine(u,root);deck.typing(root);
    }
    /** What this page can do besides the ride, for the ride menu (which closes first, then does it). */
    private java.util.List<RideMenu.Act> acts(){
        java.util.List<RideMenu.Act> acts=new java.util.ArrayList<>();
        acts.add(new RideMenu.Act(R.drawable.ic_volume,"Volume",this::volumeSheet));
        acts.add(new RideMenu.Act(R.drawable.ic_pip,"Mini Player",this::popOut));
        acts.add(new RideMenu.Act(R.drawable.rt_ic_refresh,"Reload",()->{if(session==null)return;if(recovery!=null)recovery.begin(pageUrl);session.reload();}));
        acts.add(new RideMenu.Act(R.drawable.ic_home,"Start Page",this::goHome));
        if(service!=QA_LOCAL && !LINK.equals(service.id))acts.add(new RideMenu.Act(R.drawable.ic_person,"Account",this::account));
        if(service.desktop){
            // The engine asks the service for its desktop or its mobile pages (its user-agent mode); the page reopens either way.
            boolean on=desktop();
            acts.add(new RideMenu.Act(on?R.drawable.ic_mobile:R.drawable.ic_tv,on?"Mobile Site":"Desktop Site",()->{
                remember();getSharedPreferences("household",MODE_PRIVATE).edit().putBoolean("watch-desktop:"+service.id,!on).apply();recreate();
            }));
        }
        acts.addAll(RideMenu.race(rider,()->edges.openRace()));
        return acts;
    }
    /**
     * The show's state in the deck (the minimum under it; the seconds left while it warns), the held card (a few words: what
     * plays the show again), the ride's numbers and its controls. "Playing" only while the page really plays.
     */
    private void showGate(WatchGate.State state){
        boolean begun=riding || ride.engine.durationMs>0,auto=house.autoStart();BikeTelemetry.Sample now=reading();
        String word=WatchScreen.word(state,riding,begun,pageVideos>0 && !failed(),pagePlaying);boolean warning="Pausing".equals(word);
        String note=warning?"In "+gate.secondsLeft(SystemClock.elapsedRealtime())+"s":gate.off()?"Auto-pause off":(gate.minRpm>0 && gate.minWatts>0?"":"Min ")+WatchScreen.limit(gate.minRpm,gate.minWatts);
        int dot="Playing".equals(word)?GOOD:warning?WARN:"Ready".equals(word)?TEXT:"Paused".equals(word) && riding?WARN:IDLE;
        gateCell.says("Auto-Pause, "+note+(word.isEmpty()?"":","),"").set(word,riding);if(warning)gateCell.value.setTextColor(WARN);
        gateCell.note(note,warning?WARN:TERTIARY);
        if(!Integer.valueOf(dot).equals(gateCell.label.getTag())){gateCell.label.setTag(dot);u.dotted(gateCell.label,dot);}
        // What plays the show again. Not riding: what starts or continues the ride; a pause the rider chose waits for their tap.
        String card=!begun?auto?"Pedal to start":"Tap Start":!riding?ride.pausedByUser?"Ride paused":auto?"Pedal to resume":"Paused":now==null?"No bike readings":"Pedal "+gate.requirement()+" to play";
        MainActivity.setText(pausedCard,card);
        if(state!=WatchGate.State.PAUSED || failed())pausedCard.setVisibility(View.GONE);
        deck.update(ride);
        controls.show(riding,!begun);
        if(minimum!=null)WatchScreen.Minimum.follow(u,minimum.state,gate,now,"Playing".equals(word));
    }
    /** What the bike reads now; null when nothing fresh arrives. */
    private BikeTelemetry.Sample reading(){BikeTelemetry.Sample s=ride.latest;return s!=null && s.fresh()?s:null;}
    /** Playing now: ScreenSleep gives it longer before the screen goes dark. */
    @Override public boolean videoPlaying(){return pagePlaying;}
    /** Back closes an open drawer first, even in full screen, where the site's full-screen view would otherwise take it. */
    @Override public boolean dispatchKeyEvent(KeyEvent e){
        if(e.getKeyCode()!=KeyEvent.KEYCODE_BACK || edges==null || !edges.isOpen())return super.dispatchKeyEvent(e);
        if(e.getAction()==KeyEvent.ACTION_UP)edges.back();
        return true;
    }
    /** Pause is the rider's own (pedaling won't undo it); Start and Resume ask the service, which may refuse another kind of ride. */
    private void togglePause(){
        if(ride==null || !attached)return;
        if(ride.engine.active)ride.userPause();
        else{arm();if(!ride.startArmed())return;}
        ui.removeCallbacks(tick);tick.run();
    }

    /** What pauses this show. A change counts at once. */
    private void minimumSheet(){
        if(ride==null || gate==null)return;
        Household h=house;String who=ride.rider;
        WatchScreen.Minimum m=minimum=new WatchScreen.Minimum(this,u,h,who,()->gate.retune(h.watchMinRpm(who),h.watchMinWatts(who),h.watchGrace(who)));
        showGate(shown);
        m.sheet.dialog.setOnDismissListener(d->{if(minimum==m)minimum=null;immersive();});
    }
    private final EndRide.Done ended=new EndRide.Done(){
        public void saved(){MainActivity.fromVideo(WatchActivity.this,new Intent().putExtra("ride","saved"));finish();}
        public void discarded(){MainActivity.fromVideo(WatchActivity.this,new Intent().putExtra("ride","discarded"));finish();}
        public void failed(){immersiveAfter(EndRide.notSaved(u));}
    };
    /** The ride menu over the show: other screens go back to the main app; another service opens here and the ride carries on. */
    private void openMenu(){
        if(ride==null || !attached)return;
        immersiveAfter(RideMenu.show(this,u,ride,new RideMenu.Callbacks(){
            public void go(MainActivity.Screen screen){MainActivity.fromVideo(WatchActivity.this,new Intent().putExtra("go",screen.name()));finish();}
            public void watch(String id){switchService(id);}
            public void toggle(){togglePause();}
            public String watching(){return service.id;}
            public java.util.List<RideMenu.Act> acts(){return WatchActivity.this.acts();}
            public void shown(Ui.Sheet s){immersiveAfter(s);}
            public void saved(){ended.saved();}
            public void discarded(){ended.discarded();}
            public void failed(){ended.failed();}
        }));
    }
    /** Opens another service in place. The ride isn't paused on the way; the new screen relabels it ("Watching YouTube"). */
    private void switchService(String id){
        if(id.equals(service.id))return;
        Intent next=getIntent().putExtra("service",id);next.removeExtra("url");next.removeExtra("box");setIntent(next);recreate(); // neither the typed link nor its box again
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
        arm();
        if(!loaded){loaded=true;load();}
    }
    /** A sheet over the page: Android's bars stay away while it's open, and after it. */
    private void immersiveAfter(Ui.Sheet s){if(s==null)return;Studio.fullScreen(s.dialog.getWindow());s.dialog.setOnDismissListener(d->immersive());}
    private void immersive(){
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY|View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
    }
    /** Follows a change of rider (their minimum; with no ride yet, their place in this service) and says who's riding when pedaling starts the ride. */
    @Override public void rideChanged(){
        if(ride==null || !attached)return;
        String news=watchEnd.news(ride.savedFromWatch,ride.discardedFromWatch,ride.failedFromWatch);if(news!=null && !box)u.note(this,news); // under a box, the page in front says it
        if(box){ // just video: a change of rider only changes whose minimum holds the box
            if(!ride.rider.equals(rider)){rider=ride.rider;if(gate!=null)gate.retune(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchGrace(rider));}
            seenAutoStarts=ride.autoStarts;return;
        }
        if(!ride.rider.equals(rider)){
            boolean unfinished=ride.engine.active || ride.engine.durationMs>0;
            if(!unfinished)remember(); // a ride handed over was this rider's by mistake; otherwise keep the old rider's place
            rider=ride.rider;if(gate!=null)gate.retune(house.watchMinRpm(rider),house.watchMinWatts(rider),house.watchGrace(rider));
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
    /** Back to Ride Together's own screen (this one runs in its own task: never Peloton's launcher behind it). */
    private void leave(){if(isFinishing())return;MainActivity.fromVideo(this,null);finish();}
    @Override protected void onStart(){
        super.onStart();stopped=false;bound=bindService(new Intent(this,RideService.class),connection,BIND_AUTO_CREATE);
        if(leftBox && !rendererGone){restoreYoutubePage();ui.removeCallbacks(tick);ui.post(tick);} // made large from under a game
    }
    @Override protected void onResume(){
        super.onResume();if(session!=null && !rendererGone)session.setActive(true);immersive();
        if(leftBox){leftBox=false;if(ride!=null && attached && picker==null)watchRules(false);} // expanded: full Watch mode again
        else if(ride!=null && attached && picker==null && !box && !boxLaunch)arm();
    }
    /** Leaving Watch remembers and pauses the show while the cycling session carries on. */
    @Override protected void onPause(){
        if(box || isInPictureInPictureMode() || rendererGone){super.onPause();return;} // going into the box: the show plays on, the ride is left as it is
        remember();holdNow();if(session!=null)session.setActive(false);
        if(ride!=null){ride.disarm(takes()?"watch":"free");if(!ride.pausedByUser && (ride.engine.active || ride.engine.durationMs>0))ride.arm("free","");}
        super.onPause();
    }
    /** Pauses the page's media now, whether or not the page is connected yet (a page still loading gets it as it connects). */
    private void holdNow(){
        if(media!=null && mediaPlaying){media.pause();heldByMedia=true;}
        if(bridge!=null)bridge.call("watch.hold",null,null);
    }
    @Override protected void onStop(){
        stopped=true;
        // Android may stop the activity underneath a foreground game while its PiP window remains visible.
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
    /** Mini Player: the show shrinks into a box that floats over everything. The ride carries on exactly as it is. */
    void popOut(){
        if(box || isFinishing() || session==null)return;
        if(!VideoBox.supported(this)){boxLaunch=false;immersiveAfter(VideoBox.missing(u));return;}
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
        if(webW==0 || webH==0){android.util.DisplayMetrics dm=getResources().getDisplayMetrics();webW=dm.widthPixels;webH=dm.heightPixels-deck.barHeight();}
        boxPaused=shown==WatchGate.State.PAUSED; // the gate held it in Watch mode: the box decides afresh
        boxWant=true;box=true;
        boolean ok;
        try{ok=enterPictureInPictureMode(VideoBox.params(this,true,videoBounds()));}catch(RuntimeException e){ok=false;}
        if(!ok){box=false;boxLaunch=false;deck.view.setVisibility(View.VISIBLE);boxNote.setVisibility(View.GONE);immersiveAfter(VideoBox.refused(u,"The show"));return;}
        boxLaunch=false;boxShownWant=true;
        if(ride!=null && "watch".equals(ride.armedMode()))ride.disarm("watch"); // pedaling now starts whatever the screen underneath arms
        MainActivity.fromVideo(this,null); // the box opens over Ride Together even if Android last resumed Peloton's launcher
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
        if(inBox){
            box=true;
            FrameLayout.LayoutParams note=(FrameLayout.LayoutParams)boxNote.getLayoutParams();note.topMargin=u.dp(8);boxNote.setLayoutParams(note);
            deck.view.animate().cancel();deck.view.setAlpha(1f);deck.view.setVisibility(View.GONE);pausedCard.setVisibility(View.GONE);edges.setVisible(false);WatchScreen.justVideo(root);
            // Only the show's video, at the box's own size: the page shrinks to the box and the video is pinned to fill it, the
            // rest of the page left unpainted (painting a whole screen of page behind a small box runs the Bike+'s memory out).
            web.setLayoutParams(pageParams());if(recovery!=null)recovery.bottom(0);
            if(session!=null)session.setActive(true);
            VideoBox.opened(this);
            boxTipUntil=VideoBox.tipDue(this)?SystemClock.elapsedRealtime()+VideoBox.TIP_MS:0;
            ui.removeCallbacks(fit);ui.post(fit);
            ui.removeCallbacks(tick);ui.post(tick);
        }else{
            box=false;leftBox=true;boxLeftAt=SystemClock.elapsedRealtime();
            ui.removeCallbacks(fit);if(!rendererGone && bridge!=null)bridge.call("watch.unpin",null,null);
            web.setLayoutParams(pageParams());if(recovery!=null)recovery.bottom(deck.barHeight());
            deck.view.setVisibility(View.VISIBLE);deck.view.setAlpha(1f);boxNote.setVisibility(View.GONE);edges.setVisible(true);
            shown=boxPaused?WatchGate.State.PAUSED:WatchGate.State.PLAYING; // Watch mode's gate takes over (and resumes what the box held)
            VideoBox.closed(this);
            if(stopped){shown=WatchGate.State.PAUSED;ui.removeCallbacks(tick);remember();if(!rendererGone)holdNow();ui.postDelayed(this::boxGone,VideoBox.GONE_MS);}
            else if(!isFinishing() && !rendererGone)restoreYoutubePage();
        }
    }
    /** Closed with the box's X, which stopped this screen first: the show is silent at once, and its page goes. */
    private void boxGone(){if(stopped && leftBox){leftBox=false;closeBox();}}
    /** Pins the show's own video to fill the box (the page's other content stays unpainted); again every 2 s, as sites swap players. */
    private final Runnable fit=()->{
        if(!box || session==null || rendererGone)return;
        if(fullScreen || youtubeBoxPage())return; // retain the official embedded player's controls and branding
        poll("watch.pin",PageBridge.args("min",minSeconds()),null);
    };
    /** A YouTube home/feed preview is not the video the rider chose. */
    private boolean boxContentPage(){return !"youtube".equals(service.id) || ScenicRules.videoId(pageUrl)!=null;}
    /** The box's Play: the page's MediaSession when it has one, and the box's video itself (YouTube's player first). */
    private void boxPlay(){
        if(media!=null && !mediaPlaying)media.play();
        heldByMedia=false;
        poll("watch.boxPlay",PageBridge.args("min",minSeconds()),null);
    }
    /** Keep the page full size and interactive until the selected video is actually playing. */
    private void awaitBoxVideo(){
        if(!boxLaunch || boxChecking || !boxContentPage() || isFinishing() || (youtubeBoxUrl!=null && !youtubeBoxPage()) || bridge==null || !bridge.connected())return;
        boxChecking=true;String url=pageUrl;
        bridge.call("watch.boxReady",PageBridge.args("min",minSeconds()),ready->{
            boxChecking=false;
            if(boxLaunch && !isFinishing() && !rendererGone && java.util.Objects.equals(url,pageUrl) && Boolean.TRUE.equals(ready))popOut();
        });
    }
    /**
     * Twice a second in the box: the rider's play/pause, and (with "Apply to Mini Player") their minimum, decide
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
        String note=boxLaunch?failed()?"":"Pick a video":now<boxTipUntil?VideoBox.TIP:failed()?service.name+" couldn’t load · Expand it to try again":pageVideos==0?"Expand it to pick a video":!boxWant?(memoryPaused?"Paused to free memory":"Paused"):state==WatchGate.State.PAUSED?"Pedal to play":state==WatchGate.State.WARNING?"Pausing in "+gate.secondsLeft(now):"";
        MainActivity.setText(boxNote,note);boxNote.setTextSize(box?13:sp(30));boxNote.setVisibility(note.isEmpty()?View.GONE:View.VISIBLE);
        if(!box){deck.update(ride);controls.show(ride.engine.active,!ride.engine.active && ride.engine.durationMs==0);} // still on the page: the ride's numbers go on
        if(box && boxWant!=boxShownWant){boxShownWant=boxWant;try{setPictureInPictureParams(VideoBox.params(this,boxWant,null));}catch(RuntimeException ignored){}}
        String url=pageUrl;poll("watch.state",PageBridge.args("min",minSeconds()),r->mediaState(r,url));
        if(boxLaunch)awaitBoxVideo();
        if(++ticks%4==0){ui.post(fit);volume(false);}
        if(ticks%20==0)remember();
    }
    /** The box's play/pause button. */
    @Override public void toggleBox(){boxWant=!boxWant;if(box && ride!=null && gate!=null){ui.removeCallbacks(tick);tick.run();}}
    /** Back or forward on the show's own video (the main one). The ride isn't touched: seeking adds no ride time. */
    @Override public void seekBox(int seconds){
        if(bridge==null || rendererGone)return;
        bridge.call("watch.seekBy",PageBridge.args("seconds",seconds,"min",minSeconds()),null);
    }
    /**
     * Memory running short with a box open (it plays beside everything else on a 4 GB bike): first the site's own player is asked for a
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
    /** QA: in the box, whether its video plays, and what holds it. */
    String boxState(){return (box?"box":"full")+":"+(pagePlaying?1:0)+":"+(boxWant?"want":"paused")+":"+boxNote.getText();}
    /** QA: the show's position (s) from the latest reading, -1 when unknown. */
    double qaAt(){return mainAt;}
    /** QA: the page's size and scale in the box ("1920x984@0.30"). */
    String qaPage(){return web.getWidth()+"x"+web.getHeight()+"@"+String.format(Locale.US,"%.2f",web.getScaleX());}
    /** QA: whether the box's video is pinned to fill the page (1 when the pinned video's rectangle is the whole page). */
    void qaPinned(PageBridge.Answer result){if(bridge==null)result.answer(null);else bridge.call("watch.qaPinned",null,result);}
    /** QA: where the box's window is on screen (empty unless it's a box). */
    Rect qaBounds(){return VideoBox.bounds(this);}
    static WatchActivity qaBox(){android.app.Activity a=VideoBox.current();return a instanceof WatchActivity?(WatchActivity)a:null;}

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
    /** QA: the page's first video element's volume ("0.40"), straight from the page. */
    private static java.lang.ref.WeakReference<WatchActivity> qaLast=new java.lang.ref.WeakReference<>(null);
    /** QA: the latest Watch screen. */
    static WatchActivity qaLast(){return qaLast.get();}
    void qaVolume(PageBridge.Answer result){if(bridge==null)result.answer(null);else bridge.call("watch.qaVolume",null,result);}
}
