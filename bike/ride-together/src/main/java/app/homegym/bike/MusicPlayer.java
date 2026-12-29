package app.homegym.bike;

import android.graphics.Bitmap;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;
import android.view.*;
import android.widget.*;
import java.util.LinkedHashSet;
import java.util.Locale;
import java.util.Set;
import java.util.function.Consumer;
import java.util.function.Supplier;
import org.json.JSONObject;
import org.mozilla.geckoview.AllowOrDeny;
import org.mozilla.geckoview.GeckoResult;
import org.mozilla.geckoview.GeckoSession;
import org.mozilla.geckoview.GeckoSessionSettings;
import org.mozilla.geckoview.GeckoView;
import org.mozilla.geckoview.MediaSession;
import org.mozilla.geckoview.WebRequestError;
import static app.homegym.bike.Ui.*;

/**
 * Music: YouTube Music on its own website, signed in there by each person; the app never sees passwords.
 * The page runs in Ride Together's own browser engine (GeckoView, {@link GeckoHost#WEB}), so it never depends on the bike's
 * system WebView. One page (GeckoSession) for the main screen's lifetime: it keeps playing on every screen, over Watch boxes
 * and other apps too, because a session's media never stops when its view is out of sight (GeckoHost: media isn't suspended
 * while inactive) and it keeps a high priority so Android doesn't reclaim it mid-song. Its view stays in this player's host,
 * slid out of sight off the Music screen. The page is read every 2 s (and on every media event), so the music drawer and the
 * watch always know what's playing.
 *
 * What plays and its controls come from GeckoView's media session first (the page's own play/pause/next/previous handlers);
 * the site's own player is read and pressed through the page bridge (assets/ridebridge/music.js) for everything else.
 *
 * Size: the bike's music area is 1920×807 screen pixels at 1.5×, which would give the page 1280×538 CSS pixels, where YouTube
 * Music's desktop layout shows little but a giant player. The page is laid out wider (music.size sets its viewport: 1600 CSS
 * pixels by default) and scaled to fit, as a desktop monitor would show it.
 */
final class MusicPlayer {
    private static final String TAG="MusicPlayer";
    static final class Service {
        final String id,name,url;final int color;final String[] hosts,accounts;
        Service(String id,String name,String url,int color,String[] hosts,String... accounts){this.id=id;this.name=name;this.url=url;this.color=color;this.hosts=hosts;this.accounts=accounts;}
        boolean owns(String host){if(host==null)return false;host=host.toLowerCase(Locale.ROOT);for(String h:hosts)if(host.equals(h)||host.endsWith("."+h))return true;return false;}
    }
    // accounts: where its sign-in lives, for "Sign out". Google's is shared with YouTube and YouTube TV in Watch mode.
    static final Service YT_MUSIC=new Service("ytmusic","YouTube Music","https://music.youtube.com/",0xffff0000,new String[]{"youtube.com","googlevideo.com","ytimg.com","google.com"},"youtube.com","music.youtube.com","google.com","accounts.google.com");
    static final Service[] SERVICES={YT_MUSIC};
    /** QA package only: a local test page with its own quiet test tone, never a real service. */
    static final Service QA_LOCAL=new Service("qa","QA test audio","about:blank",WARN,new String[0]);
    /** The household's music: YouTube Music (whatever was chosen before, Spotify and Apple Music included), or QA audio in QA. */
    static Service chosen(String id){return BuildFlags.QA && "qa".equals(id)?QA_LOCAL:YT_MUSIC;}
    /** Page widths for the Size control, in CSS pixels: the bike's own 1280 (largest), 1600 (the default), 1920 (a desktop monitor). */
    static final int[] WIDTHS={1280,1600,1920};
    static final String[] SIZE_NAMES={"Large","Medium","Small"};
    static final int DEFAULT_WIDTH=1600;
    static int width(int stored){for(int w:WIDTHS)if(w==stored)return w;return DEFAULT_WIDTH;}
    // The QA page makes an 8-second 220 Hz tone itself (no file, no network), loops it very quietly and names its track when
    // playback starts, as music sites do on each track change. Its sound is on, as a music site's is.
    private static final String QA_PAGE="<!DOCTYPE html><html><head><meta charset='utf-8'><meta name='viewport' content='width=device-width'><title>QA test track</title></head>"
        +"<body style='margin:0;background:#000;color:#98989f;font:16px sans-serif;text-align:center'>"
        +"<div style='height:60vh;display:flex;align-items:center;justify-content:center;font-size:48px;color:#f5f5f7'>&#9835;</div>"
        +"<audio id='a' loop controls style='width:80%'></audio><p>QA test track · Ride Together QA<br>A tone made by this page, not a music service</p>"
        +"<script>(function(){var r=8000,n=r*8,b=new ArrayBuffer(44+n),d=new DataView(b);function s(o,t){for(var i=0;i<t.length;i++)d.setUint8(o+i,t.charCodeAt(i));}"
        +"s(0,'RIFF');d.setUint32(4,36+n,true);s(8,'WAVE');s(12,'fmt ');d.setUint32(16,16,true);d.setUint16(20,1,true);d.setUint16(22,1,true);"
        +"d.setUint32(24,r,true);d.setUint32(28,r,true);d.setUint16(32,1,true);d.setUint16(34,8,true);s(36,'data');d.setUint32(40,n,true);"
        +"for(var i=0;i<n;i++)d.setUint8(44+i,128+Math.round(40*Math.sin(2*Math.PI*220*i/r)));"
        +"var a=document.getElementById('a');a.src=URL.createObjectURL(new Blob([b],{type:'audio/wav'}));a.volume=0.04;"
        +"a.onplaying=function(){if('mediaSession' in navigator)navigator.mediaSession.metadata=new MediaMetadata({title:'QA test track',artist:'Ride Together QA'});};"
        +"var p=a.play();if(p&&p.catch)p.catch(function(){});})();</script></body></html>";

    private static java.lang.ref.WeakReference<MusicPlayer> current=new java.lang.ref.WeakReference<>(null);
    /** The app's one music player, so the ride menu in Watch mode and the class player can control it; null once the main screen is gone. */
    static MusicPlayer current(){return current.get();}
    private final MainActivity a;
    /** Fills the content area on the Music screen; elsewhere it slides out of sight. */
    final LinearLayout host;
    /** The Music toolbar, rebuilt by MusicScreen. */
    final FrameLayout bar;
    private final FrameLayout page;
    private GeckoView view;
    private GeckoSession session;
    private PageBridge bridge;
    private Recovery recovery;
    /** The page as it is now (GeckoView's location), and whether it has history to go back to. */
    private String url="";
    private boolean canBack;
    private boolean destroyed;
    private boolean forgetHistory,polling,reading;
    // GeckoView's media session for this page: present while the page's own media plays (or was just paused) on this bike.
    private MediaSession media;
    private long skipAt;
    private String skipTitle="",skipArtist="";
    private final Runnable skipTimeout=()->finishSkip();
    private final Runnable skipRefresh=this::read;
    private boolean mediaPlaying;
    private long mediaFeatures;
    private String mediaTitle="",mediaArtist="";
    // The page's own answer (music.state), read every 2 s.
    private String pageTitle="",pageArtist="";
    private boolean pagePlaying,pageLocal;
    Service service;
    String title="",artist="";
    boolean playing;
    /** The track's cover, once the page has named one and it's here; null without. Only the music panel shows it. */
    Bitmap cover;
    private Object coverAsked;
    private boolean localPlaybackAvailable;
    TextView qaState;
    Runnable listener;
    Runnable transportChanged;
    private final Runnable poll=new Runnable(){public void run(){read();volume(false);if(view instanceof MusicView)((MusicView)view).keepActive.run();a.ui.postDelayed(this,2000);}};
    /** The mixer's Music level on the page's own players: at once on a change, and as the page reads (new tracks, new elements). */
    private final Mixer.Listener mix=()->volume(true);
    private void volume(boolean changed){
        if(!playerPage())return;
        float v=Mixer.effective(a,MixRules.Channel.MUSIC);
        if(changed || MixRules.reapply(v,Mixer.touched(a,MixRules.Channel.MUSIC)))bridge.call("music.volume",PageBridge.args("v",(double)MixRules.clamp(v)),null);
    }

    MusicPlayer(MainActivity a){
        this.a=a;host=a.u.column();host.setBackgroundColor(BG);
        bar=new FrameLayout(a);a.u.shellLayer(bar);host.addView(bar,new LinearLayout.LayoutParams(-1,a.dp(60))); // beside the web page, never around it
        page=new FrameLayout(a);page.setBackgroundColor(0xff000000);host.addView(page,new LinearLayout.LayoutParams(-1,0,1));
        reveal(false);current=new java.lang.ref.WeakReference<>(this);Mixer.listen(mix);
    }
    boolean loaded(){return service!=null;}
    private boolean revealed;
    /** The Music screen is showing the player itself (the edge music drawer stays out of its way there). */
    boolean revealed(){return revealed;}
    /** Whether previous/next can press the site's own skip buttons (the QA page has none). */
    boolean canSkip(){return service==YT_MUSIC;}
    boolean canControl(){return service!=null;}
    boolean transportReady(){return playerPage() && (media!=null || !title.isEmpty());}
    boolean changingTrack(){return skipAt>0;}
    /**
     * Within the main screen the page only moves out of sight off the Music screen; its session plays on wherever its view
     * is (and with no view at all, behind Watch mode or another app).
     */
    void reveal(boolean on){
        revealed=on;host.setTranslationX(on?0:-a.dp(4000));
        host.setImportantForAccessibility(on?View.IMPORTANT_FOR_ACCESSIBILITY_AUTO:View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        host.setDescendantFocusability(on?ViewGroup.FOCUS_AFTER_DESCENDANTS:ViewGroup.FOCUS_BLOCK_DESCENDANTS);
        if(!on && view!=null)view.clearFocus();
    }

    /**
     * The music page's view. When its window is hidden (Watch mode, a video box's app, another app, the screen off) GeckoView
     * would take the page's focus away and, as its surface goes, mark the page inactive: the page reads either as "in the
     * background", and some sites stop there (YouTube Music pauses without Premium). A music player must play on, so, as the
     * old WebView was always told its window was visible, the page keeps its focus and is made active again. Nothing is drawn
     * while the window is hidden (its surface still goes and comes back with the window); the page's own timers run as usual,
     * which is what keeps a playlist going.
     */
    static final class MusicView extends GeckoView {
        MusicView(android.content.Context c){super(c);}
        final Runnable keepActive=()->{GeckoSession s=getSession();if(s!=null && s.isOpen() && getWindowVisibility()!=View.VISIBLE)s.setActive(true);};
        @Override protected void onWindowVisibilityChanged(int visibility){
            super.onWindowVisibilityChanged(View.VISIBLE); // never "hidden" to GeckoView's focus handling; the surface sees the real visibility
            removeCallbacks(keepActive);
            if(visibility!=View.VISIBLE)postDelayed(keepActive,300); // after the surface has gone (GeckoView sets the page inactive then)
        }
    }

    // ---------------------------------------------------------------- the page
    /** The music page, made on first use (and again after its content process went). */
    private GeckoSession session(){
        if(session!=null)return session;
        GeckoSession s=GeckoHost.session(a,a.u,GeckoHost.WEB,service!=null && service!=QA_LOCAL);
        s.getSettings().setViewportMode(GeckoSessionSettings.VIEWPORT_MODE_MOBILE); // the desktop site, at the width music.size gives it
        // Unseen (a Watch box or another app in front) its content process stays as important as when it's on screen.
        s.setPriorityHint(GeckoSession.PRIORITY_HIGH);
        s.setPermissionDelegate(permissions(GeckoHost.permissions(GeckoHost.WEB)));
        s.setNavigationDelegate(navigation());
        s.setProgressDelegate(progress());
        s.setContentDelegate(content());
        s.setMediaSessionDelegate(mediaDelegate());
        if(view==null){
            view=new MusicView(a);view.coverUntilFirstPaint(0xff000000);
            page.addView(view,0,new FrameLayout.LayoutParams(-1,-1));
        }
        view.setSession(s);
        if(recovery==null)recovery=new Recovery(page,a.u,()->service==null?"Music":service.name,this::retry,this::home,this::account);
        recovery.painted=false; // a new page: black until it draws
        session=s;bridge=new PageBridge(s);
        bridge.setListener((event,data)->{
            if(s==session && "music.track".equals(event) && data instanceof JSONObject && youtubePage())acceptState((JSONObject)data);
        });
        size(); // queued until the page's bridge connects
        return s;
    }
    /** Protected (DRM) audio only for the chosen service's own sites; the rest as every web page here (GeckoHost). */
    private GeckoSession.PermissionDelegate permissions(GeckoSession.PermissionDelegate base){
        return new GeckoSession.PermissionDelegate(){
            @Override public GeckoResult<Integer> onContentPermissionRequest(GeckoSession s,ContentPermission p){
                if(p.permission==PERMISSION_MEDIA_KEY_SYSTEM_ACCESS){
                    boolean ok=service!=null && service.owns(Uri.parse(p.uri==null?"":p.uri).getHost());
                    if(!ok)Log.i(TAG,"Protected media refused for "+p.uri);
                    return GeckoResult.fromValue(ok?ContentPermission.VALUE_ALLOW:ContentPermission.VALUE_DENY);
                }
                return base.onContentPermissionRequest(s,p);
            }
            @Override public void onMediaPermissionRequest(GeckoSession s,String uri,MediaSource[] video,MediaSource[] audio,MediaCallback callback){callback.reject();}
            @Override public void onAndroidPermissionsRequest(GeckoSession s,String[] permissions,Callback callback){callback.reject();}
        };
    }
    /** Top-level pages and frames: https (and data:, blob:, about:), never an app link or plain http. */
    static boolean pageAllowed(String uri){
        if(uri==null)return false;
        String scheme=Uri.parse(uri).getScheme();
        if(!("https".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme)))return false; // no app intents or plain http
        return !NetRules.closed(uri);
    }
    private GeckoSession.NavigationDelegate navigation(){
        return new GeckoSession.NavigationDelegate(){
            @Override public GeckoResult<AllowOrDeny> onLoadRequest(GeckoSession s,LoadRequest r){
                if(s!=session)return GeckoHost.allow(false);
                if(r.target==TARGET_WINDOW_NEW){
                    // A sign-in window: only on a tap, only to the service's own or its sign-in hosts (or a blank window the
                    // page then sends there).
                    boolean ok=service!=null && service!=QA_LOCAL && r.hasUserGesture && ("about:blank".equals(r.uri) || popupAllowed(service,Uri.parse(r.uri)));
                    if(!ok)Log.w(TAG,"Window kept closed: "+NetRules.host(r.uri));
                    return GeckoHost.allow(ok);
                }
                boolean ok=pageAllowed(r.uri) || qaFile(r.uri);
                if(!ok)Log.i(TAG,"Kept from "+NetRules.host(r.uri));
                return GeckoHost.allow(ok);
            }
            @Override public GeckoResult<AllowOrDeny> onSubframeLoadRequest(GeckoSession s,LoadRequest r){return GeckoHost.allow(pageAllowed(r.uri));}
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession s,String uri){
                if(s!=session || service==null || service==QA_LOCAL)return GeckoResult.fromValue(null);
                return GeckoResult.fromValue(popup());
            }
            @Override public void onLocationChange(GeckoSession s,String u,java.util.List<GeckoSession.PermissionDelegate.ContentPermission> perms,Boolean gesture){
                if(s!=session)return;
                url=u==null?"":u;
            }
            @Override public void onCanGoBack(GeckoSession s,boolean can){if(s==session)canBack=can;}
            @Override public GeckoResult<String> onLoadError(GeckoSession s,String uri,WebRequestError error){
                if(s==session && recovery!=null)recovery.error(uri,error);
                return null; // the load stops; the recovery sheet says what happened
            }
        };
    }
    private GeckoSession.ProgressDelegate progress(){
        return new GeckoSession.ProgressDelegate(){
            @Override public void onPageStart(GeckoSession s,String u){
                if(s!=session || destroyed)return;
                finishSkip();
                pageTitle="";pageArtist="";pagePlaying=false;pageLocal=false;clearState();
                if(recovery!=null)recovery.started(u);
            }
            @Override public void onPageStop(GeckoSession s,boolean success){
                if(s!=session || destroyed)return;
                if(recovery!=null)recovery.stopped();
                Uri u=Uri.parse(url);
                // After switching services, Back shouldn't lead into the previous one.
                if(forgetHistory && service!=null && (service==QA_LOCAL || service.owns(u.getHost()))){forgetHistory=false;s.purgeHistory();}
                size();read();
            }
        };
    }
    private GeckoSession.ContentDelegate content(){
        return new GeckoSession.ContentDelegate(){
            @Override public void onCrash(GeckoSession s){gone(s,"crashed");}
            @Override public void onKill(GeckoSession s){gone(s,"was reclaimed");}
            @Override public void onFirstContentfulPaint(GeckoSession s){if(s==session && recovery!=null)recovery.painted();}
        };
    }
    /** The page's content process went: a fresh page reopens the service; nothing else stops. */
    private void gone(GeckoSession s,String why){
        if(s!=session)return;
        Log.w(TAG,"The music page stopped (it "+why+"); reopening it");
        closePopup();dropSession();
        a.ui.postDelayed(()->{if(!destroyed && service!=null && session==null)load(false);},1000);
    }
    /** Lets the page go (its content with it); the view stays for the next one. */
    private void dropSession(){
        GeckoSession s=session;session=null;
        finishSkip();a.ui.removeCallbacks(skipRefresh);
        if(bridge!=null){bridge.close();bridge=null;}
        if(view!=null && view.getSession()==s)view.releaseSession();
        if(s!=null)s.close();
        url="";canBack=false;reading=false;resetMedia();
        pageTitle="";pageArtist="";pagePlaying=false;pageLocal=false;clearState();
    }
    private void resetMedia(){media=null;mediaPlaying=false;mediaFeatures=0;mediaTitle="";mediaArtist="";cover=null;coverAsked=null;}
    /** The picture the page names for its track, read by the page's own engine. Nothing waits for it, and without it nothing is missing. */
    private void cover(org.mozilla.geckoview.Image art){
        Object asked=new Object();coverAsked=asked;if(art==null){cover=null;return;}
        try{art.getBitmap(600).accept(b->{if(coverAsked==asked)cover=b;},e->{if(coverAsked==asked)cover=null;});}
        catch(RuntimeException e){cover=null;Log.w(TAG,"No cover",e);}
    }

    /** GeckoView's media session: what this page plays on the bike, its track, and the page's own play/pause/skip handlers. */
    private MediaSession.Delegate mediaDelegate(){
        return new MediaSession.Delegate(){
            @Override public void onActivated(GeckoSession s,MediaSession m){if(s!=session)return;media=m;merge();}
            @Override public void onDeactivated(GeckoSession s,MediaSession m){if(s!=session)return;resetMedia();merge();read();}
            @Override public void onMetadata(GeckoSession s,MediaSession m,MediaSession.Metadata meta){
                if(s!=session)return;media=m;mediaTitle=meta==null || meta.title==null?"":meta.title.trim();mediaArtist=meta==null || meta.artist==null?"":meta.artist.trim();cover(meta==null?null:meta.artwork);merge();
            }
            @Override public void onFeatures(GeckoSession s,MediaSession m,long features){if(s==session){media=m;mediaFeatures=features;}}
            @Override public void onPlay(GeckoSession s,MediaSession m){if(s!=session)return;media=m;mediaPlaying=true;merge();read();}
            @Override public void onPause(GeckoSession s,MediaSession m){if(s!=session)return;media=m;mediaPlaying=false;merge();read();}
            @Override public void onStop(GeckoSession s,MediaSession m){if(s!=session)return;mediaPlaying=false;merge();read();}
        };
    }

    // ---------------------------------------------------------------- sign-in windows
    private FrameLayout popupSheet;
    private GeckoView popupView;
    private GeckoSession popup;
    private boolean popupBack;
    private Recovery popupRecovery;
    private TextView popupHost;
    /** Sign-in providers a service's own sign-in hands over to, beyond its own sites (which owns() covers). */
    static String[] signInHosts(Service s){return new String[0];} // Google's sign-in is on google.com, which YouTube Music owns
    /** Where a sign-in window may go: https only, and only the chosen service's own sites or its sign-in providers. */
    static boolean popupAllowed(Service s,Uri url){
        if(s==null || url==null || !"https".equals(url.getScheme()))return false;
        String host=url.getHost();if(host==null)return false;host=host.toLowerCase(Locale.ROOT);
        if(s.owns(host))return true;
        for(String h:signInHosts(s))if(host.equals(h) || host.endsWith("."+h))return true;
        return false;
    }
    /**
     * A sign-in window in a sheet over the music page: one at a time; it closes on window.close(), its Close button or Back.
     * The page that opened it gets it as its window (window.opener works), in the same storage as the music page.
     */
    private GeckoSession popup(){
        closePopup();
        GeckoSession w=new GeckoSession(new GeckoSessionSettings.Builder().contextId(GeckoHost.WEB)
            .userAgentMode(GeckoSessionSettings.USER_AGENT_MODE_MOBILE).viewportMode(GeckoSessionSettings.VIEWPORT_MODE_MOBILE)
            .useTrackingProtection(false).build()); // not opened here: GeckoView opens it as the page's new window
        w.setPromptDelegate(GeckoHost.prompts(a,a.u));
        // No DRM, camera or microphone in a sign-in window; storage, as sign-ins need it.
        w.setPermissionDelegate(new GeckoSession.PermissionDelegate(){
            @Override public GeckoResult<Integer> onContentPermissionRequest(GeckoSession s,ContentPermission p){
                boolean ok=p.permission==PERMISSION_STORAGE_ACCESS || p.permission==PERMISSION_PERSISTENT_STORAGE;
                return GeckoResult.fromValue(ok?ContentPermission.VALUE_ALLOW:ContentPermission.VALUE_DENY);
            }
            @Override public void onMediaPermissionRequest(GeckoSession s,String uri,MediaSource[] video,MediaSource[] audio,MediaCallback callback){callback.reject();}
            @Override public void onAndroidPermissionsRequest(GeckoSession s,String[] permissions,Callback callback){callback.reject();}
        });
        w.setNavigationDelegate(new GeckoSession.NavigationDelegate(){
            @Override public GeckoResult<AllowOrDeny> onLoadRequest(GeckoSession s,LoadRequest r){
                if(s!=popup)return GeckoHost.allow(false);
                Uri u=Uri.parse(r.uri);
                if(r.target==TARGET_WINDOW_NEW){ // one window: a link to another opens here, on the same rules
                    if(popupAllowed(service,u))s.loadUri(r.uri);
                    return GeckoHost.allow(false);
                }
                if("about".equals(u.getScheme()))return GeckoHost.allow(true);
                if(popupAllowed(service,u))return GeckoHost.allow(true);
                Log.w(TAG,"Sign-in window kept off "+u.getHost());
                return GeckoHost.allow(false);
            }
            @Override public GeckoResult<AllowOrDeny> onSubframeLoadRequest(GeckoSession s,LoadRequest r){
                String scheme=Uri.parse(r.uri).getScheme();
                return GeckoHost.allow("https".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme));
            }
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession s,String uri){return GeckoResult.fromValue(null);}
            @Override public void onLocationChange(GeckoSession s,String u,java.util.List<GeckoSession.PermissionDelegate.ContentPermission> perms,Boolean gesture){
                if(s!=popup || u==null)return;
                Uri x=Uri.parse(u);
                if("about".equals(x.getScheme()))return;
                if(!popupAllowed(service,x)){Log.w(TAG,"Sign-in window closed: "+x.getHost());a.ui.post(MusicPlayer.this::closePopup);return;}
                if(popupHost!=null)MainActivity.setText(popupHost,x.getHost());
            }
            @Override public void onCanGoBack(GeckoSession s,boolean can){if(s==popup)popupBack=can;}
            @Override public GeckoResult<String> onLoadError(GeckoSession s,String uri,WebRequestError error){
                if(s==popup && popupRecovery!=null)popupRecovery.error(uri,error);
                return null;
            }
        });
        w.setProgressDelegate(new GeckoSession.ProgressDelegate(){
            @Override public void onPageStart(GeckoSession s,String u){if(s==popup && popupRecovery!=null)popupRecovery.started(u);}
            @Override public void onPageStop(GeckoSession s,boolean success){if(s==popup && popupRecovery!=null)popupRecovery.stopped();}
        });
        w.setContentDelegate(new GeckoSession.ContentDelegate(){
            @Override public void onCloseRequest(GeckoSession s){if(s==popup)a.ui.post(MusicPlayer.this::closePopup);}
            @Override public void onCrash(GeckoSession s){if(s==popup)a.ui.post(MusicPlayer.this::closePopup);}
            @Override public void onKill(GeckoSession s){if(s==popup)a.ui.post(MusicPlayer.this::closePopup);}
            @Override public void onFirstContentfulPaint(GeckoSession s){if(s==popup && popupRecovery!=null)popupRecovery.painted();}
        });
        SignIn window=new SignIn(a.u,service.name,this::closePopup);popupHost=window.host;
        // Drawn in the view tree (not a surface of its own), so it stays above the music page and inside the card's corners.
        GeckoView v=new GeckoView(a);v.setViewBackend(GeckoView.BACKEND_TEXTURE_VIEW);v.coverUntilFirstPaint(SURFACE);v.setSession(w);
        window.content.addView(v,new FrameLayout.LayoutParams(-1,-1));
        popupRecovery=new Recovery(window.content,a.u,()->service.name+" sign-in",u->{if(popup!=null)popup.loadUri(u);},()->{closePopup();home();},this::account);
        page.addView(window.sheet,new FrameLayout.LayoutParams(-1,-1));
        popupSheet=window.sheet;popupView=v;popup=w;popupBack=false;
        return w;
    }
    /** The sign-in window's frame, over the dimmed page: what it's for, which site is showing, and the way out. */
    private static final class SignIn {
        final FrameLayout sheet,content;final TextView host;
        SignIn(Ui u,String service,Runnable close){
            sheet=new FrameLayout(u.context);sheet.setBackgroundColor(DIM);sheet.setClickable(true);
            LinearLayout card=Ui.raised(u.column()),top=u.row();card.setBackground(u.shape(SURFACE,R_SHEET/1.5f));card.setClipToOutline(true);u.shellLayer(top);
            top.setPadding(u.m(48),0,u.m(48),0);top.addView(u.title("Sign In to "+service));
            host=u.text("",sp(24),TERTIARY,MEDIUM);host.setPadding(u.m(24),u.m(5),u.m(24),0);host.setSingleLine(true);host.setEllipsize(android.text.TextUtils.TruncateAt.END);top.addView(host,Ui.weight(1));
            top.addView(u.round(R.drawable.ic_close,"Close the sign-in window",84,close));
            content=new FrameLayout(u.context);card.addView(top,new LinearLayout.LayoutParams(-1,u.m(108)));card.addView(content,new LinearLayout.LayoutParams(-1,0,1));
            FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(Math.min(u.m(1440),Math.round(u.context.getResources().getDisplayMetrics().widthPixels*.7f)),-1,Gravity.CENTER_HORIZONTAL);
            at.topMargin=u.m(16);at.bottomMargin=u.m(24);sheet.addView(card,at);
        }
    }
    /** Closes the sign-in window, if any (the page that opened it carries on, signed in if the sign-in finished). */
    void closePopup(){
        GeckoSession w=popup;GeckoView v=popupView;FrameLayout sheet=popupSheet;popup=null;popupView=null;popupSheet=null;popupHost=null;popupBack=false;
        if(popupRecovery!=null){popupRecovery.destroy();popupRecovery=null;}
        if(v!=null)v.releaseSession();
        if(sheet!=null)page.removeView(sheet);
        if(w!=null)w.close();
    }
    /** The page's width in CSS pixels (WIDTHS), the household's Size choice. */
    int width(){return width(a.prefs.getInt("music-width",DEFAULT_WIDTH));}
    void setWidth(int w){a.prefs.edit().putInt("music-width",width(w)).apply();size();}
    /** Tells the page its width (music.size); the page keeps it across its own navigation. */
    private void size(){if(bridge!=null && service==YT_MUSIC)bridge.call("music.size",PageBridge.args("w",width()),null);}
    /** Switches to a service; the old one's page (and its sound) is replaced. Without the web engine the page says so instead. */
    void open(Service s){
        boolean ready=GeckoHost.ready(a);missing(!ready);
        if(!ready){Log.i(TAG,"Music can't open: the web engine isn't on the bike");return;}
        if(s==service && session!=null)return;
        service=s;load(true);startPolling();
    }
    private View missing;
    /** "The web engine isn't on the bike yet", where the page would be (GeckoEngine). */
    private void missing(boolean show){
        if(show && missing==null){
            Ui u=a.u;FrameLayout f=new FrameLayout(a);f.setBackgroundColor(BG);u.shellLayer(f);
            u.at(f,Studio.picture(u,Scene.NIGHT,R_PICTURE,1094,.5f,.5f),Studio.EDGE,9,1094,-1);((FrameLayout.LayoutParams)f.getChildAt(0).getLayoutParams()).bottomMargin=u.m(24);
            LinearLayout words=u.column(),buttons=u.row();words.setGravity(Gravity.CENTER_VERTICAL);TextView updates=u.button("Bike Updates",0,Style.START,()->UpdateSheet.show(a));
            words.addView(Studio.headline(u,"Music needs\nthe web engine",56));words.addView(u.space(20));
            words.addView(u.text("Send it from your Mac, then try again.",sp(26),TERTIARY,MEDIUM));words.addView(u.space(44));
            buttons.addView(updates,Ui.lp(-2,u.m(84)));buttons.addView(u.space(16));
            buttons.addView(u.button("Try Again",0,Style.SECONDARY,()->a.show(MainActivity.Screen.MUSIC)),Ui.lp(-2,u.m(84)));words.addView(buttons);
            u.at(f,words,1230,0,626,-1);f.setTag(updates);missing=f;page.addView(missing,new FrameLayout.LayoutParams(-1,-1));
        }
        if(missing==null)return;
        missing.setVisibility(show?View.VISIBLE:View.GONE);if(show)((Pill)missing.getTag()).repaint(); // somebody else may be riding by now
    }
    /**
     * Opens the service's home page: always YouTube Music's desktop site (Firefox's own desktop identity), whose layout suits
     * the bike's wide screen once it has the room (music.size); its mobile site is a phone's.
     */
    private void load(boolean fresh){
        boolean qa=service==QA_LOCAL;
        if(fresh)closePopup(); // another service: its sign-in window goes too
        GeckoSession s=session();
        int mode=qa?GeckoSessionSettings.USER_AGENT_MODE_MOBILE:GeckoSessionSettings.USER_AGENT_MODE_DESKTOP;
        GeckoSessionSettings settings=s.getSettings();
        if(settings.getUserAgentMode()!=mode)settings.setUserAgentMode(mode);
        if(settings.getViewportMode()!=GeckoSessionSettings.VIEWPORT_MODE_MOBILE)settings.setViewportMode(GeckoSessionSettings.VIEWPORT_MODE_MOBILE);
        forgetHistory|=fresh;
        if(fresh){resetMedia();pageTitle="";pageArtist="";pagePlaying=false;pageLocal=false;}
        title="";artist="";playing=false;localPlaybackAvailable=false;changed();
        if(qa){recovery.begin(null);s.loadUri(qaPage());}
        else{recovery.begin(service.url);s.loadUri(service.url);}
    }
    /**
     * QA only: the QA page as a file in the app's cache, a document of its own as a music site is, for GeckoView's media
     * session (what "QA music state" and the music drawer follow); a data: page didn't get one in testing. The page bridge
     * doesn't run on local pages, so the QA page is read and controlled through the media session alone.
     */
    private String qaPage(){
        java.io.File f=new java.io.File(a.getCacheDir(),"qa-music.html");
        try(java.io.FileOutputStream out=new java.io.FileOutputStream(f)){out.write(QA_PAGE.getBytes(java.nio.charset.StandardCharsets.UTF_8));}
        catch(java.io.IOException e){Log.w(TAG,"QA page not written",e);}
        return Uri.fromFile(f).toString();
    }
    private boolean qaFile(String uri){return BuildFlags.QA && service==QA_LOCAL && uri!=null && uri.equals(Uri.fromFile(new java.io.File(a.getCacheDir(),"qa-music.html")).toString());}
    void home(){if(service!=null)load(false);}
    private void retry(String u){if(session==null || u==null){home();return;}session.loadUri(u);}
    void reload(){if(session!=null){if(recovery!=null)recovery.begin(url);session.reload();}}
    /** Back: within an open sign-in window first (closing it at its first page), then the music page's own history. */
    boolean canGoBack(){return popup!=null || (session!=null && canBack);}
    void back(){if(popup!=null){if(popupBack)popup.goBack();else closePopup();}else if(canGoBack())session.goBack();}
    /** Leaves the page first so it can't write its sign-in back, clears this service's cookies and storage, then reopens it signed out. */
    void signOut(){
        if(session==null || service==null || service==QA_LOCAL)return;
        Service selected=service;closePopup();dropSession();
        Set<String> domains=new LinkedHashSet<>();
        for(String d:selected.accounts){String[] parts=d.split("\\.");domains.add(parts.length<=2?d:parts[parts.length-2]+"."+parts[parts.length-1]);}
        int[] left={domains.size()};
        Runnable done=()->{if(--left[0]==0 && !destroyed && service==selected)load(true);};
        for(String d:domains)GeckoHost.forget(a,d).accept(v->done.run(),e->{Log.w(TAG,"Couldn't clear "+d,e);done.run();});
    }
    void account(){if(service!=null && service!=QA_LOCAL)StreamingAccount.show(a,a.u,service.id,service.name,this::signOut,()->MusicScreen.toolbar(a));}
    void toggle(){setPlaying(!playing);}
    void next(){skip(true);}
    void previous(){skip(false);}
    /**
     * The page's own next/previous: YouTube Music's player-bar buttons first, its media session when the bridge isn't there
     * or finds no button.
     */
    private void skip(boolean next){
        if(!playerPage())return;
        boolean youtube=youtubePage();
        long feature=next?MediaSession.Feature.NEXT_TRACK:MediaSession.Feature.PREVIOUS_TRACK;
        if(youtube){
            long pressed=SystemClock.elapsedRealtime();
            skipAt=pressed;skipTitle=title;skipArtist=artist;
            a.ui.removeCallbacks(skipTimeout);a.ui.postDelayed(skipTimeout,10000);
            if(transportChanged!=null)transportChanged.run();
            PageBridge source=bridge;
            if(!source.connected() && skipWithMediaSession(next,feature)){
                logSkipDispatch("media session",pressed);
            }else{
                source.call("music.skip",PageBridge.args("next",next),reply->{
                    if(source!=bridge || !youtubePage())return;
                    // An explicit no-button reply can fall back. A timeout could already have clicked.
                    if("button".equals(reply))logSkipDispatch("player bar",pressed);
                    if("none".equals(reply)){
                        if(skipWithMediaSession(next,feature))logSkipDispatch("media session",pressed);
                        else if(skipAt==pressed)finishSkip();
                    }
                });
            }
        }else if(!skipWithMediaSession(next,feature))return; // the QA page: its media session or nothing
        a.ui.removeCallbacks(skipRefresh);
        a.ui.postDelayed(skipRefresh,youtube?750:600);
        a.ui.postDelayed(skipRefresh,1800);
    }
    private void logSkipDispatch(String route,long pressed){
        Log.i(TAG,"YouTube Music skip sent via "+route+" in "+(SystemClock.elapsedRealtime()-pressed)+"ms");
    }
    private void finishSkip(){
        if(skipAt==0)return;
        skipAt=0;a.ui.removeCallbacks(skipTimeout);
        if(transportChanged!=null)transportChanged.run();
    }
    private boolean skipWithMediaSession(boolean next,long feature){
        if(media==null || (mediaFeatures&feature)==0)return false;
        if(next)media.nextTrack();else media.previousTrack();
        return true;
    }
    /** Reads the page's track and state now (it's also read every 2 s while a service is open, on every screen). */
    void refresh(){read();}
    void pause(){if(session!=null && service!=null)setPlaying(false);}
    void play(){if(session!=null && service!=null)setPlaying(true);}
    /**
     * A workout ended, saved or discarded, from any screen, the phone or the watch (RideService.finishRide): the music pauses
     * and stays paused. The page's media session first; if the page still says it plays a moment later, its own player too
     * (music.set with play false only ever pauses).
     */
    static void workoutEnded(){
        if(Looper.myLooper()!=Looper.getMainLooper()){new Handler(Looper.getMainLooper()).post(MusicPlayer::workoutEnded);return;}
        MusicPlayer m=current();if(m==null || !m.playerPage())return;
        m.setPlaying(false);
        m.a.ui.postDelayed(()->{if(m.playing && m.playerPage())m.bridge.call("music.set",PageBridge.args("play",false),null);},2500);
    }
    /** The page's own play/pause through its media session; with none (nothing has played yet), its player. */
    private void setPlaying(boolean play){
        if(!playerPage())return;
        if(media!=null){if(play)media.play();else media.pause();}
        else bridge.call("music.set",PageBridge.args("play",play),null);
        a.ui.postDelayed(this::read,400);a.ui.postDelayed(this::read,1500);
    }
    void startPolling(){if(service!=null && !polling){polling=true;a.ui.post(poll);}}
    void stopPolling(){polling=false;a.ui.removeCallbacks(poll);}
    private void read(){
        if(!playerPage()){clearState();return;} // no stale indicator on a sign-in or another site's page
        if(reading)return;
        reading=true;
        GeckoSession source=session;Service selected=service;String at=url;PageBridge b=bridge;
        b.call("music.state",null,r->{
            if(bridge==b)reading=false;
            if(session!=source || service!=selected || !at.equals(url) || !playerPage())return;
            if(r instanceof JSONObject)acceptState((JSONObject)r);
        });
    }
    private void acceptState(JSONObject state){
        pageTitle=state.optString("t").trim();pageArtist=state.optString("a").trim();
        pagePlaying=state.optBoolean("p");pageLocal=state.optBoolean("local");
        merge();
    }
    /** What's playing, from the media session and the page together. */
    private void merge(){
        if(!playerPage()){clearState();return;}
        boolean hasMedia=media!=null;
        boolean p=pagePlaying || (hasMedia && mediaPlaying),local=true;
        String t=pageTitle,ar=pageArtist;
        if(t.isEmpty() && hasMedia && !mediaTitle.isEmpty()){t=mediaTitle;ar=mediaArtist;}
        if(skipAt>0 && !t.isEmpty() && (!t.equals(skipTitle) || !ar.equals(skipArtist))){
            long elapsed=android.os.SystemClock.elapsedRealtime()-skipAt;
            if(elapsed<=10000)Log.i(TAG,"YouTube Music track changed in "+elapsed+"ms");
            finishSkip();
        }
        if(t.equals(title) && ar.equals(artist) && p==playing && local==localPlaybackAvailable)return;
        title=t;artist=ar;playing=p;localPlaybackAvailable=local;changed();
    }
    private boolean playerPage(){
        if(session==null || bridge==null || service==null || destroyed)return false;if(service==QA_LOCAL)return true;
        if(url.isEmpty() || WebCompat.authPage(url))return false;Uri uri=Uri.parse(url);
        return "https".equals(uri.getScheme()) && service.owns(uri.getHost());
    }
    private boolean youtubePage(){return playerPage() && "ytmusic".equals(service.id) && "music.youtube.com".equals(Uri.parse(url).getHost());}
    private void clearState(){
        if(title.isEmpty() && artist.isEmpty() && !playing && !localPlaybackAvailable)return;
        title="";artist="";playing=false;localPlaybackAvailable=false;changed();
    }
    private void changed(){if(qaState!=null)MainActivity.setText(qaState,"QA music state "+(playing?1:0));if(listener!=null)listener.run();if(transportChanged!=null)transportChanged.run();}
    /** QA only: the page's main media element now (media.state: time, paused, volume…), wherever the app is; null without one. */
    void qaProbe(PageBridge.Answer result){
        if(!BuildFlags.QA || bridge==null || service!=QA_LOCAL){result.answer(null);return;}
        bridge.call("media.state",null,result);
    }
    void destroy(){
        destroyed=true;Mixer.unlisten(mix);stopPolling();closePopup();
        if(recovery!=null){recovery.destroy();recovery=null;}
        if(current.get()==this)current.clear();
        dropSession();
        if(view!=null){page.removeView(view);view=null;}
        playing=false;
    }

    // ---------------------------------------------------------------- when a page can't load
    /**
     * Recovery for a top-level page (the music page or its sign-in window): which page is opening until it draws something, a thin
     * progress line while it loads, and when it can't, what happened with Try Again, the service's start page and its account &
     * reset. All of it lies over the page, in sections of its own (Ui.shellLayer). Certificate errors are never bypassed.
     * Failed ads, images and media segments never replace a working player (GeckoView reports only top-level failures).
     */
    private static final class Recovery {
        private final FrameLayout parent,opening,overlay;
        private final TextView what;
        private final ProgressBar progress;
        private final Ui u;
        private final Supplier<String> name;
        private final Consumer<String> retry;
        private final Runnable home,repair;
        private final Handler main=new Handler(Looper.getMainLooper());
        private String page;
        private boolean failed,closed,painted;
        private final Runnable slow=()->fail("If this keeps happening, check the bike’s Wi-Fi.",true);
        Recovery(FrameLayout parent,Ui u,Supplier<String> name,Consumer<String> retry,Runnable home,Runnable repair){
            this.parent=parent;this.u=u;this.name=name;this.retry=retry;this.home=home;this.repair=repair;
            progress=new ProgressBar(u.context,null,android.R.attr.progressBarStyleHorizontal);progress.setIndeterminate(true);progress.setVisibility(View.GONE);
            progress.setIndeterminateTintList(android.content.res.ColorStateList.valueOf(SECONDARY));parent.addView(progress,new FrameLayout.LayoutParams(-1,u.m(4),Gravity.TOP));
            opening=new FrameLayout(u.context);what=u.text("",sp(28),TERTIARY,MEDIUM);opening.addView(what);opening.setVisibility(View.GONE);u.shellLayer(opening);
            parent.addView(opening,new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER));
            overlay=new FrameLayout(u.context);overlay.setVisibility(View.GONE);overlay.setClickable(true);u.shellLayer(overlay);
            parent.addView(overlay,new FrameLayout.LayoutParams(-1,-1));
        }
        /** A new attempt (a load, a reload, a retry): whatever failed before is forgotten. */
        void begin(String url){
            if(closed)return;
            page=url;failed=false;overlay.setVisibility(View.GONE);main.removeCallbacks(slow);
            boolean web=url!=null && url.startsWith("https:");
            MainActivity.setText(what,"Opening "+name.get()+"…");loading(web);if(web)main.postDelayed(slow,30000);
        }
        /** The line along the top while a page loads, and in the middle which one, as long as there's only black. */
        private void loading(boolean on){progress.setVisibility(on?View.VISIBLE:View.GONE);opening.setVisibility(on && !painted?View.VISIBLE:View.GONE);}
        /** The page has drawn something of its own. */
        void painted(){painted=true;opening.setVisibility(View.GONE);}
        /** A page started; the same page after a failure keeps its recovery controls. */
        void started(String url){if(closed || failed && url!=null && url.equals(page))return;begin(url);}
        void stopped(){
            if(closed)return;
            main.removeCallbacks(slow);loading(false);
            if(!failed)overlay.setVisibility(View.GONE);
        }
        void error(String url,WebRequestError e){
            if(closed)return;
            if(url!=null)page=url;
            int code=e==null?0:e.code,category=e==null?0:e.category;
            if(category==WebRequestError.ERROR_CATEGORY_SECURITY)
                fail("The connection couldn’t be verified as secure.\nCheck the bike’s date and Wi-Fi, then try again.",false);
            else if(code==WebRequestError.ERROR_UNKNOWN_HOST || code==WebRequestError.ERROR_CONNECTION_REFUSED || code==WebRequestError.ERROR_NET_TIMEOUT
                || code==WebRequestError.ERROR_OFFLINE || code==WebRequestError.ERROR_NET_INTERRUPT || code==WebRequestError.ERROR_NET_RESET)
                fail("Check the bike’s Wi-Fi, then try again.\nYour ride and your sign-in are safe.",false);
            else fail("If this keeps happening, try Account & Reset.",false);
        }
        private void fail(String message,boolean waiting){
            if(closed)return;
            if(!waiting)failed=true;
            main.removeCallbacks(slow);loading(false);overlay.removeAllViews();
            overlay.setBackgroundColor(onSheet(overlay)?SURFACE:BG);
            LinearLayout words=u.column(),buttons=u.row();words.setGravity(Gravity.CENTER);
            TextView title=u.text(waiting?name.get()+" is taking a while":name.get()+" couldn’t load",sp(44),TEXT,BOLD),line=u.text(message,sp(26),TERTIARY,MEDIUM);
            title.setAccessibilityHeading(true);line.setMaxWidth(u.m(900));line.setBreakStrategy(android.graphics.text.LineBreaker.BREAK_STRATEGY_BALANCED);for(TextView t:new TextView[]{title,line})t.setGravity(Gravity.CENTER);
            words.addView(title,Ui.wrap());words.addView(u.space(16));words.addView(line,Ui.wrap());words.addView(u.space(40));words.addView(buttons,Ui.wrap());
            String again=page;
            buttons.addView(u.button("Try Again",0,Style.START,()->{if(again==null){home.run();return;}begin(again);retry.accept(again);}),Ui.lp(-2,u.m(84)));
            if(waiting)other(buttons,"Continue Waiting",()->{overlay.setVisibility(View.GONE);loading(true);});
            other(buttons,"Start Page",home);other(buttons,"Account & Reset",repair);
            overlay.addView(words,new FrameLayout.LayoutParams(-1,-1));
            overlay.setVisibility(View.VISIBLE);
        }
        private void other(LinearLayout buttons,String label,Runnable run){buttons.addView(u.space(16));buttons.addView(u.button(label,0,Style.SECONDARY,run),Ui.lp(-2,u.m(84)));}
        void destroy(){closed=true;main.removeCallbacksAndMessages(null);parent.removeView(progress);parent.removeView(opening);parent.removeView(overlay);}
    }
}
