package app.homegym.bike;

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
 * Music: YouTube Music on its own website, signed in there by each person; the app never sees passwords. The page runs in the
 * app's own browser engine ({@link GeckoHost}). One page (GeckoSession) for the main screen's lifetime: it keeps playing on every screen, over Watch boxes
 * and other apps too, because a session's media never stops when its view is out of sight (GeckoHost: media isn't suspended
 * while inactive) and it keeps a high priority so Android doesn't reclaim it mid-song. Its view stays in this player's host,
 * slid out of sight off the Music screen. The page is read every 2 s (and on every media event), so the music drawer and the
 * watch always know what's playing.
 *
 * What plays and its controls come from GeckoView's media session first (the page's own play/pause/next/previous handlers);
 * the site's own player is read and pressed through the page bridge (assets/pagebridge/music.js) for everything else.
 *
 * Size: the bike's music area is 1920×918 screen pixels at 1.5×, which would give the page 1280×612 CSS pixels, where YouTube
 * Music's desktop layout shows little but a giant player. The page is laid out wider (music.size sets its viewport: 1600 CSS
 * pixels by default) and scaled to fit, as a desktop monitor would show it.
 */
final class MusicPlayer {
    private static final String TAG="MusicPlayer";
    static final class Service {
        final String id,name,url;final String[] hosts,accounts;
        Service(String id,String name,String url,String[] hosts,String... accounts){this.id=id;this.name=name;this.url=url;this.hosts=hosts;this.accounts=accounts;}
        boolean owns(String host){if(host==null)return false;host=host.toLowerCase(Locale.ROOT);for(String h:hosts)if(host.equals(h)||host.endsWith("."+h))return true;return false;}
    }
    // accounts: where its sign-in lives, for "Sign out". Google's is shared with YouTube and YouTube TV in Watch mode.
    static final Service YT_MUSIC=new Service("ytmusic","YouTube Music","https://music.youtube.com/",new String[]{"youtube.com","googlevideo.com","ytimg.com","google.com"},"youtube.com","music.youtube.com","google.com","accounts.google.com");
    /** Page widths for the Size control, in CSS pixels: the bike's own 1280 (largest), 1600 (the default), 1920 (a desktop monitor). */
    static final int[] WIDTHS={1280,1600,1920};
    static final String[] SIZE_NAMES={"Large","Medium","Small"};
    static final int DEFAULT_WIDTH=1600;
    static int width(int stored){for(int w:WIDTHS)if(w==stored)return w;return DEFAULT_WIDTH;}
    private static java.lang.ref.WeakReference<MusicPlayer> current=new java.lang.ref.WeakReference<>(null);
    /** The app's one music player, so the ride menu in Watch mode can control it; null once the main screen is gone. */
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
    private boolean pagePlaying;
    Service service;
    String title="",artist="";
    boolean playing;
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
        bar=new FrameLayout(a);host.addView(bar,new LinearLayout.LayoutParams(-1,a.dp(60)));
        page=new FrameLayout(a);page.setBackgroundColor(0xff000000);host.addView(page,new LinearLayout.LayoutParams(-1,0,1));
        reveal(false);current=new java.lang.ref.WeakReference<>(this);Mixer.listen(mix);
    }
    boolean loaded(){return service!=null;}
    private boolean revealed;
    /** The Music screen is showing the player itself (the edge music drawer stays out of its way there). */
    boolean revealed(){return revealed;}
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
     * would take the page's focus away and, as its surface goes, mark the page inactive: the page's timers slow down and a
     * playlist can stop between songs. The music belongs to the ride, whichever of the app's screens is in front, so the page
     * keeps its focus and is made active again. Nothing is drawn while the window is hidden; its surface comes back with it.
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
        GeckoSession s=GeckoHost.session(a,a.u,GeckoHost.WEB,true);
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
        return "https".equals(scheme) || "about".equals(scheme) || "data".equals(scheme) || "blob".equals(scheme); // no app intents or plain http
    }
    private GeckoSession.NavigationDelegate navigation(){
        return new GeckoSession.NavigationDelegate(){
            @Override public GeckoResult<AllowOrDeny> onLoadRequest(GeckoSession s,LoadRequest r){
                if(s!=session)return GeckoHost.allow(false);
                if(r.target==TARGET_WINDOW_NEW){
                    // A sign-in window: only on a tap, only to the service's own or its sign-in hosts (or a blank window the
                    // page then sends there).
                    boolean ok=service!=null && r.hasUserGesture && ("about:blank".equals(r.uri) || popupAllowed(service,Uri.parse(r.uri)));
                    if(!ok)Log.w(TAG,"Window kept closed: "+NetRules.host(r.uri));
                    return GeckoHost.allow(ok);
                }
                boolean ok=pageAllowed(r.uri);
                if(!ok)Log.i(TAG,"Kept from "+NetRules.host(r.uri));
                return GeckoHost.allow(ok);
            }
            @Override public GeckoResult<AllowOrDeny> onSubframeLoadRequest(GeckoSession s,LoadRequest r){return GeckoHost.allow(pageAllowed(r.uri));}
            @Override public GeckoResult<GeckoSession> onNewSession(GeckoSession s,String uri){
                if(s!=session || service==null)return GeckoResult.fromValue(null);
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
                pageTitle="";pageArtist="";pagePlaying=false;clearState();
                if(recovery!=null)recovery.started(u);
            }
            @Override public void onPageStop(GeckoSession s,boolean success){
                if(s!=session || destroyed)return;
                if(recovery!=null)recovery.stopped();
                Uri u=Uri.parse(url);
                // After switching services, Back shouldn't lead into the previous one.
                if(forgetHistory && service!=null && service.owns(u.getHost())){forgetHistory=false;s.purgeHistory();}
                size();read();
            }
        };
    }
    private GeckoSession.ContentDelegate content(){
        return new GeckoSession.ContentDelegate(){
            @Override public void onCrash(GeckoSession s){gone(s,"crashed");}
            @Override public void onKill(GeckoSession s){gone(s,"was reclaimed");}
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
        pageTitle="";pageArtist="";pagePlaying=false;clearState();
    }
    private void resetMedia(){media=null;mediaPlaying=false;mediaFeatures=0;mediaTitle="";mediaArtist="";}

    /** GeckoView's media session: what this page plays on the bike, its track, and the page's own play/pause/skip handlers. */
    private MediaSession.Delegate mediaDelegate(){
        return new MediaSession.Delegate(){
            @Override public void onActivated(GeckoSession s,MediaSession m){if(s!=session)return;media=m;merge();}
            @Override public void onDeactivated(GeckoSession s,MediaSession m){if(s!=session)return;resetMedia();merge();read();}
            @Override public void onMetadata(GeckoSession s,MediaSession m,MediaSession.Metadata meta){
                if(s!=session)return;media=m;mediaTitle=meta==null || meta.title==null?"":meta.title.trim();mediaArtist=meta==null || meta.artist==null?"":meta.artist.trim();merge();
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
    /** Where a sign-in window may go: https only, and only the service's own sites (Google's sign-in is one of them). */
    static boolean popupAllowed(Service s,Uri url){
        if(s==null || url==null || !"https".equals(url.getScheme()))return false;
        return s.owns(url.getHost());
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
        });
        FrameLayout sheet=new FrameLayout(a);sheet.setBackgroundColor(0x99000000);sheet.setClickable(true);
        LinearLayout card=new LinearLayout(a);card.setOrientation(LinearLayout.VERTICAL);card.setBackground(a.u.shape(SURFACE,R_PANEL));card.setClipToOutline(true);
        LinearLayout top=new LinearLayout(a);top.setOrientation(LinearLayout.HORIZONTAL);top.setGravity(Gravity.CENTER_VERTICAL);top.setPadding(a.u.m(32),0,a.dp(8),0);
        TextView title=a.u.title("Sign in · "+service.name);top.addView(title);
        popupHost=a.u.text("",T_CAPTION,TERTIARY,REGULAR);popupHost.setPadding(a.u.m(20),0,0,0);popupHost.setSingleLine(true);
        top.addView(popupHost,new LinearLayout.LayoutParams(0,-2,1));
        top.addView(a.u.iconButton(R.drawable.ic_close,"Close the sign-in window",48,0,SECONDARY,this::closePopup));
        card.addView(top,new LinearLayout.LayoutParams(-1,a.dp(64)));
        FrameLayout content=new FrameLayout(a);
        // Drawn in the view tree (not a surface of its own), so it stays above the music page and inside the card's corners.
        GeckoView v=new GeckoView(a);v.setViewBackend(GeckoView.BACKEND_TEXTURE_VIEW);v.coverUntilFirstPaint(SURFACE);v.setSession(w);
        content.addView(v,new FrameLayout.LayoutParams(-1,-1));card.addView(content,new LinearLayout.LayoutParams(-1,0,1));
        popupRecovery=new Recovery(content,a.u,()->service.name+" sign-in",u->{if(popup!=null)popup.loadUri(u);},()->{closePopup();home();},this::account);
        FrameLayout.LayoutParams cl=new FrameLayout.LayoutParams(Math.min(a.dp(960),Math.round(a.getResources().getDisplayMetrics().widthPixels*0.7f)),-1,Gravity.CENTER_HORIZONTAL);
        cl.topMargin=a.dp(16);cl.bottomMargin=a.dp(16);sheet.addView(card,cl);
        page.addView(sheet,new FrameLayout.LayoutParams(-1,-1));
        popupSheet=sheet;popupView=v;popup=w;popupBack=false;
        return w;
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
    void open(Service s){
        if(s==service && session!=null)return;
        service=s;load(true);startPolling();
    }
    /**
     * Opens the service's home page: always YouTube Music's desktop site (Firefox's own desktop identity), whose layout suits
     * the bike's wide screen once it has the room (music.size); its mobile site is a phone's.
     */
    private void load(boolean fresh){
        if(fresh)closePopup(); // another service: its sign-in window goes too
        GeckoSession s=session();
        int mode=GeckoSessionSettings.USER_AGENT_MODE_DESKTOP;
        GeckoSessionSettings settings=s.getSettings();
        if(settings.getUserAgentMode()!=mode)settings.setUserAgentMode(mode);
        if(settings.getViewportMode()!=GeckoSessionSettings.VIEWPORT_MODE_MOBILE)settings.setViewportMode(GeckoSessionSettings.VIEWPORT_MODE_MOBILE);
        forgetHistory|=fresh;
        if(fresh){resetMedia();pageTitle="";pageArtist="";pagePlaying=false;}
        title="";artist="";playing=false;changed();
        recovery.begin(service.url);s.loadUri(service.url);
    }
    void home(){if(service!=null)load(false);}
    private void retry(String u){if(session==null || u==null){home();return;}session.loadUri(u);}
    void reload(){if(session!=null){if(recovery!=null)recovery.begin(url);session.reload();}}
    /** Back: within an open sign-in window first (closing it at its first page), then the music page's own history. */
    boolean canGoBack(){return popup!=null || (session!=null && canBack);}
    void back(){if(popup!=null){if(popupBack)popup.goBack();else closePopup();}else if(canGoBack())session.goBack();}
    /** Leaves the page first so it can't write its sign-in back, clears this service's cookies and storage, then reopens it signed out. */
    void signOut(){
        if(session==null || service==null)return;
        Service selected=service;closePopup();dropSession();
        Set<String> domains=new LinkedHashSet<>();
        for(String d:selected.accounts){String[] parts=d.split("\\.");domains.add(parts.length<=2?d:parts[parts.length-2]+"."+parts[parts.length-1]);}
        int[] left={domains.size()};
        Runnable done=()->{if(--left[0]==0 && !destroyed && service==selected)load(true);};
        for(String d:domains)GeckoHost.forget(a,d).accept(v->done.run(),e->{Log.w(TAG,"Couldn't clear "+d,e);done.run();});
    }
    void account(){if(service!=null)StreamingAccount.show(a,a.u,service.id,service.name,this::signOut,()->MusicScreen.toolbar(a));}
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
        }else if(!skipWithMediaSession(next,feature))return;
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
     * A workout ended, saved or discarded, on the bike or from a watch (RideService.finishRide): the music pauses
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
        pagePlaying=state.optBoolean("p");
        merge();
    }
    /** What's playing, from the media session and the page together. */
    private void merge(){
        if(!playerPage()){clearState();return;}
        boolean hasMedia=media!=null;
        boolean p=pagePlaying || (hasMedia && mediaPlaying);
        String t=pageTitle,ar=pageArtist;
        if(t.isEmpty() && hasMedia && !mediaTitle.isEmpty()){t=mediaTitle;ar=mediaArtist;}
        if(skipAt>0 && !t.isEmpty() && (!t.equals(skipTitle) || !ar.equals(skipArtist))){
            long elapsed=android.os.SystemClock.elapsedRealtime()-skipAt;
            if(elapsed<=10000)Log.i(TAG,"YouTube Music track changed in "+elapsed+"ms");
            finishSkip();
        }
        if(t.equals(title) && ar.equals(artist) && p==playing)return;
        title=t;artist=ar;playing=p;changed();
    }
    private boolean playerPage(){
        if(session==null || bridge==null || service==null || destroyed)return false;
        if(url.isEmpty() || WebCompat.authPage(url))return false;Uri uri=Uri.parse(url);
        return "https".equals(uri.getScheme()) && service.owns(uri.getHost());
    }
    private boolean youtubePage(){return playerPage() && "ytmusic".equals(service.id) && "music.youtube.com".equals(Uri.parse(url).getHost());}
    private void clearState(){
        if(title.isEmpty() && artist.isEmpty() && !playing)return;
        title="";artist="";playing=false;changed();
    }
    private void changed(){if(listener!=null)listener.run();if(transportChanged!=null)transportChanged.run();}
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
     * Recovery for a top-level page (the music page or its sign-in window): a thin progress line while it loads, and when it
     * can't, what happened with Retry, the service's home page and its account & reset. Certificate errors are never bypassed.
     * Failed ads, images and media segments never replace a working player (GeckoView reports only top-level failures).
     */
    private static final class Recovery {
        private final FrameLayout parent,overlay;
        private final ProgressBar progress;
        private final Ui u;
        private final Supplier<String> name;
        private final Consumer<String> retry;
        private final Runnable home,repair;
        private final Handler main=new Handler(Looper.getMainLooper());
        private String page;
        private boolean failed,closed;
        private final Runnable slow=()->fail("This page is taking longer than usual. You can wait, retry, or open the service’s home page.",true);
        Recovery(FrameLayout parent,Ui u,Supplier<String> name,Consumer<String> retry,Runnable home,Runnable repair){
            this.parent=parent;this.u=u;this.name=name;this.retry=retry;this.home=home;this.repair=repair;
            progress=new ProgressBar(u.context,null,android.R.attr.progressBarStyleHorizontal);progress.setIndeterminate(true);progress.setVisibility(View.GONE);
            parent.addView(progress,new FrameLayout.LayoutParams(-1,u.dp(2),Gravity.TOP));
            overlay=new FrameLayout(u.context);overlay.setBackgroundColor(BG);overlay.setVisibility(View.GONE);overlay.setClickable(true);
            parent.addView(overlay,new FrameLayout.LayoutParams(-1,-1));
        }
        /** A new attempt (a load, a reload, a retry): whatever failed before is forgotten. */
        void begin(String url){
            if(closed)return;
            page=url;failed=false;overlay.setVisibility(View.GONE);main.removeCallbacks(slow);
            boolean web=url!=null && url.startsWith("https:");
            progress.setVisibility(web?View.VISIBLE:View.GONE);if(web)main.postDelayed(slow,30000);
        }
        /** A page started; the same page after a failure keeps its recovery controls. */
        void started(String url){if(closed || failed && url!=null && url.equals(page))return;begin(url);}
        void stopped(){
            if(closed)return;
            main.removeCallbacks(slow);progress.setVisibility(View.GONE);
            if(!failed)overlay.setVisibility(View.GONE);
        }
        void error(String url,WebRequestError e){
            if(closed)return;
            if(url!=null)page=url;
            int code=e==null?0:e.code,category=e==null?0:e.category;
            if(category==WebRequestError.ERROR_CATEGORY_SECURITY)
                fail("A secure connection to the service couldn’t be verified. Check the bike’s date and Wi-Fi, then retry.",false);
            else if(code==WebRequestError.ERROR_UNKNOWN_HOST || code==WebRequestError.ERROR_CONNECTION_REFUSED || code==WebRequestError.ERROR_NET_TIMEOUT
                || code==WebRequestError.ERROR_OFFLINE || code==WebRequestError.ERROR_NET_INTERRUPT || code==WebRequestError.ERROR_NET_RESET)
                fail("The service couldn’t be reached. Check the bike’s Wi-Fi, then retry. Your sign-in and ride are still saved.",false);
            else fail("The page couldn’t load. Retry first. If this service keeps failing, its account menu has a reset option.",false);
        }
        private void fail(String message,boolean waiting){
            if(closed)return;
            if(!waiting)failed=true;
            main.removeCallbacks(slow);progress.setVisibility(View.GONE);overlay.removeAllViews();
            LinearLayout words=u.column();words.setPadding(u.dp(28),u.dp(20),u.dp(28),u.dp(20));
            words.addView(u.title(name.get()+" couldn’t load"));words.addView(u.space(14));words.addView(u.caption(message));words.addView(u.space(24));
            String again=page;
            LinearLayout buttons=u.row();
            buttons.addView(u.button("Retry",0,Style.PRIMARY,()->{if(again==null){home.run();return;}begin(again);retry.accept(again);}));buttons.addView(u.space(20));
            buttons.addView(u.button("Service home",0,Style.GHOST,home));buttons.addView(u.space(20));buttons.addView(u.button("Account & reset",0,Style.GHOST,repair));words.addView(buttons);
            if(waiting){words.addView(u.space(14));words.addView(u.quietLink("Continue waiting",()->overlay.setVisibility(View.GONE)));}
            ScrollView scroll=new ScrollView(u.context);scroll.addView(words);scroll.setFillViewport(false);
            FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(Math.min(u.dp(740),u.context.getResources().getDisplayMetrics().widthPixels),-2,Gravity.CENTER);overlay.addView(scroll,p);
            overlay.setVisibility(View.VISIBLE);
        }
        void destroy(){closed=true;main.removeCallbacksAndMessages(null);parent.removeView(progress);parent.removeView(overlay);}
    }
}
