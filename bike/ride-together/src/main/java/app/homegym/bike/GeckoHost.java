package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.util.Log;
import android.view.Gravity;
import android.widget.EditText;
import android.widget.LinearLayout;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import org.mozilla.geckoview.AllowOrDeny;
import org.mozilla.geckoview.GeckoResult;
import org.mozilla.geckoview.GeckoRuntime;
import org.mozilla.geckoview.GeckoRuntimeSettings;
import org.mozilla.geckoview.GeckoSession;
import org.mozilla.geckoview.GeckoSessionSettings;
import org.mozilla.geckoview.StorageController;
import org.mozilla.geckoview.WebExtension;
import static app.homegym.bike.Ui.*;

/**
 * Ride Together's own browser engine: Mozilla GeckoView (Firefox's engine), bundled in the app, so Watch mode, Scenic,
 * Music and Watch never depend on the bike's system WebView (which Peloton controls and which can be rolled back to
 * a 2019 version that sites refuse).
 *
 * Its biggest part, libxul.so, may be left out of the APK: the Mac sends it once and it stays in the app's files
 * (GeckoEngine). Until it's there and checked, {@link #ready} is false, the runtime doesn't start, and every web screen says
 * so ({@link #MISSING}) instead of opening; the rest of the app doesn't need it.
 *
 * One runtime for the whole app. Sessions are created per screen with a storage context: {@link #WEB} for the streaming and
 * music services.
 *
 * Pages are controlled through the built-in "ridebridge" extension (assets/ridebridge): its content scripts register named
 * handlers (watch.js, scenic.js, siege.js, music.js) that {@link PageBridge} calls and gets answers from. There is no
 * evaluateJavascript in GeckoView; every page action is a handler.
 */
final class GeckoHost {
    static final String TAG="GeckoHost";
    /** Storage context: streaming/music services and Scenic share one. */
    static final String WEB="ride-web";
    /** The built-in extension. GeckoView reinstalls it only when its manifest's version changes: bump that version whenever the manifest (its content-script list) changes. */
    static final String BRIDGE_ID="{7c4d1f0e-52a3-4b86-9d17-3e5b0a6c2f41}",BRIDGE_URL="resource://android/assets/ridebridge/";
    private static GeckoRuntime runtime;
    private static WebExtension bridge;
    private static final List<java.util.function.Consumer<WebExtension>> waiting=new ArrayList<>();
    private GeckoHost(){}

    /** What the web screens say while the engine they need isn't on the bike (GeckoEngine). */
    static final String MISSING="Web engine missing. Send it from your Mac, then try again.";
    /** The web engine isn't on the bike (or isn't checked yet): GeckoView can't start, so nothing that needs it may open. */
    static final class NoEngine extends IllegalStateException {NoEngine(){super(MISSING);}}
    /** GeckoView can start (or has): the engine this version needs is on the bike and checked. Cheap: no hashing. */
    static boolean ready(Context c){return runtime!=null || GeckoEngine.ready(c.getApplicationContext());}
    /**
     * For the web screens' onCreate: false when the engine is here; otherwise the app's own pages come back and say so, and the
     * screen leaves at once (it only gets here when its task is brought back after an update: every way in from the app checks first).
     */
    static boolean refuse(Activity a){
        if(ready(a))return false;
        Log.w(TAG,a.getClass().getSimpleName()+" closed: the web engine isn't on the bike");
        MainActivity.fromVideo(a,new Intent().putExtra("notice",MISSING));
        return true;
    }

    /**
     * The app's single runtime, created on first use (main thread). Throws {@link NoEngine} when the engine isn't on the bike:
     * callers check {@link #ready} first. GeckoView loads libxul.so from the engine file (GeckoEngine) in every one of its
     * processes: the path goes in the runtime's environment, which GeckoView also hands its child processes.
     */
    @androidx.annotation.OptIn(markerClass=org.mozilla.geckoview.ExperimentalGeckoViewApi.class)
    static synchronized GeckoRuntime runtime(Context c){
        if(runtime!=null)return runtime;
        Context app=c.getApplicationContext();
        if(!GeckoEngine.ready(app))throw new NoEngine();
        android.os.Bundle extras=new android.os.Bundle();
        String library=GeckoEngine.library(app);
        if(library!=null)extras.putString("env0","MOZ_ANDROID_LIBDIR_OVERRIDE="+library); // libmozglue.so opens this libxul.so instead of the APK's
        GeckoRuntimeSettings settings=new GeckoRuntimeSettings.Builder()
            .extras(extras)
            .javaScriptEnabled(true)
            .remoteDebuggingEnabled(BuildFlags.QA || WebCompat.diagnostics(c))
            .consoleOutput(BuildFlags.QA)
            .aboutConfigEnabled(false)
            .loginAutofillEnabled(false)
            .doubleTapZoomingEnabled(false)
            .inputAutoZoomEnabled(false)
            .preferredColorScheme(GeckoRuntimeSettings.COLOR_SCHEME_DARK)
            .build();
        runtime=GeckoRuntime.create(app,settings);
        Log.i(TAG,"Web engine started"+(library==null?" (inside the APK)":" from "+library));
        BuildFlags.EXTRAS.web(c,runtime);
        // Firefox lets one page play sound at a time: starting music would pause the show (Watch's "Keep music playing")
        // and a show would pause the music. Ride Together's own mixer decides what's heard, so every page may play.
        org.mozilla.geckoview.GeckoPreferenceController.setGeckoPref("media.audioFocus.management",false,org.mozilla.geckoview.GeckoPreferenceController.PREF_BRANCH_DEFAULT)
            .accept(v->Log.i(TAG,"Pages may play sound together"),e->Log.w(TAG,"Couldn't turn off media audio focus",e));
        // Allow media controlled by the bike's playback buttons.
        org.mozilla.geckoview.GeckoPreferenceController.setGeckoPref("media.geckoview.autoplay.request",false,org.mozilla.geckoview.GeckoPreferenceController.PREF_BRANCH_DEFAULT)
            .accept(v->{},e->Log.w(TAG,"Couldn't turn off GeckoView's autoplay requests",e));
        org.mozilla.geckoview.GeckoPreferenceController.setGeckoPref("media.autoplay.default",0,org.mozilla.geckoview.GeckoPreferenceController.PREF_BRANCH_DEFAULT)
            .accept(v->Log.i(TAG,"Pages may start media"),e->Log.w(TAG,"Couldn't allow media to start",e));
        // The page cache stays small: a streamed class's video segments land in it, and Firefox would size it from the bike's
        // free space, leaving too little room to install the next update.
        org.mozilla.geckoview.GeckoPreferenceController.setGeckoPref("browser.cache.disk.smart_size.enabled",false,org.mozilla.geckoview.GeckoPreferenceController.PREF_BRANCH_DEFAULT)
            .accept(v->{},e->Log.w(TAG,"Couldn't turn off the page cache's sizing",e));
        org.mozilla.geckoview.GeckoPreferenceController.setGeckoPref("browser.cache.disk.capacity",64*1024,org.mozilla.geckoview.GeckoPreferenceController.PREF_BRANCH_DEFAULT)
            .accept(v->Log.i(TAG,"Page cache capped at 64 MB"),e->Log.w(TAG,"Couldn't cap the page cache",e));
        // No spare page process. Firefox starts one ahead for the next site; on the bike, idle, a new one started every
        // two minutes, none hosting a page, each costing a process start's CPU and memory, mid-race too. The screens here keep their pages open, so
        // a spare saves little: a page opened later starts its process then, about a second.
        org.mozilla.geckoview.GeckoPreferenceController.setGeckoPref("dom.ipc.processPrelaunch.enabled",false,org.mozilla.geckoview.GeckoPreferenceController.PREF_BRANCH_DEFAULT)
            .accept(v->Log.i(TAG,"No spare page process"),e->Log.w(TAG,"Couldn't turn off the spare page process",e));
        runtime.getWebExtensionController().ensureBuiltIn(BRIDGE_URL,BRIDGE_ID).accept(ext->{
            List<java.util.function.Consumer<WebExtension>> todo;
            synchronized(GeckoHost.class){bridge=ext;todo=new ArrayList<>(waiting);waiting.clear();}
            Log.i(TAG,"Page bridge ready");
            for(java.util.function.Consumer<WebExtension> w:todo)w.accept(ext);
        },e->Log.w(TAG,"Page bridge failed to install",e));
        return runtime;
    }

    /** Web diagnostics (Control Center): Firefox's remote debugging over adb, if the engine is running (else at its start). */
    static synchronized void remoteDebugging(boolean on){if(runtime!=null)runtime.getSettings().setRemoteDebuggingEnabled(on);}

    /** Runs {@code then} with the bridge extension as soon as it's installed (on the main thread). */
    static void whenBridge(java.util.function.Consumer<WebExtension> then){
        WebExtension ready;
        synchronized(GeckoHost.class){ready=bridge;if(ready==null){waiting.add(then);return;}}
        then.accept(ready);
    }

    /**
     * A new, open session in {@code context}. Desktop sessions ask sites for their desktop pages (Disney+, Hulu, YouTube TV
     * need them); mobile sessions get the phone layout. Media keeps playing when the view isn't focused (the video box, music
     * under other screens). The screen sets its own navigation and content delegates; permissions and prompts get the
     * defaults below unless it replaces them.
     */
    static GeckoSession session(Activity a,Ui u,String context,boolean desktop){
        GeckoSessionSettings settings=new GeckoSessionSettings.Builder()
            .contextId(context)
            .userAgentMode(desktop?GeckoSessionSettings.USER_AGENT_MODE_DESKTOP:GeckoSessionSettings.USER_AGENT_MODE_MOBILE)
            .viewportMode(desktop?GeckoSessionSettings.VIEWPORT_MODE_DESKTOP:GeckoSessionSettings.VIEWPORT_MODE_MOBILE)
            .suspendMediaWhenInactive(false)
            .useTrackingProtection(false) // streaming players and sign-ins break under strict blocking
            .build();
        GeckoSession session=new GeckoSession(settings);
        session.setPermissionDelegate(permissions(context));
        session.setPromptDelegate(prompts(a,u));
        session.open(runtime(a));
        return session;
    }

    /**
     * Default permissions: media may autoplay (the engine allows it anyway: see runtime) and use DRM (Disney+ and Hulu
     * play protected media through Android's Widevine); everything else a page might ask for (location, notifications, devices
     * on the network, VR) is refused.
     * Cameras and microphones are refused here.
     */
    static GeckoSession.PermissionDelegate permissions(String context){
        return new GeckoSession.PermissionDelegate(){
            @Override public GeckoResult<Integer> onContentPermissionRequest(GeckoSession s,ContentPermission p){
                switch(p.permission){
                    case PERMISSION_AUTOPLAY_AUDIBLE:case PERMISSION_AUTOPLAY_INAUDIBLE:case PERMISSION_MEDIA_KEY_SYSTEM_ACCESS:case PERMISSION_PERSISTENT_STORAGE:case PERMISSION_STORAGE_ACCESS:
                        return GeckoResult.fromValue(ContentPermission.VALUE_ALLOW);
                    default:
                        Log.i(TAG,"Refused permission "+p.permission+" for "+p.uri);
                        return GeckoResult.fromValue(ContentPermission.VALUE_DENY);
                }
            }
            @Override public void onMediaPermissionRequest(GeckoSession s,String uri,MediaSource[] video,MediaSource[] audio,MediaCallback callback){callback.reject();}
            @Override public void onAndroidPermissionsRequest(GeckoSession s,String[] permissions,Callback callback){callback.reject();}
        };
    }

    /** Page dialogs (alert, confirm, text input, drop-down lists) as the app's own sheets. Sign-in forms need these. */
    static GeckoSession.PromptDelegate prompts(Activity a,Ui u){
        return new GeckoSession.PromptDelegate(){
            @Override public GeckoResult<PromptResponse> onAlertPrompt(GeckoSession s,AlertPrompt p){
                Once r=new Once();
                if(a.isFinishing()){r.complete(p::dismiss);return r.result;}
                Ui.Sheet sheet=u.sheet("This Page Says",p.message==null?"":p.message).action("OK",Style.PRIMARY,()->{},true);
                sheet.dialog.setOnDismissListener(d->{r.complete(p::dismiss);});ask(sheet,u);
                return r.result;
            }
            @Override public GeckoResult<PromptResponse> onButtonPrompt(GeckoSession s,ButtonPrompt p){
                Once r=new Once();
                if(a.isFinishing()){r.complete(p::dismiss);return r.result;}
                Ui.Sheet sheet=u.sheet("This Page Asks",p.message==null?"":p.message)
                    .action("Cancel",Style.SECONDARY,()->{r.complete(()->p.confirm(ButtonPrompt.Type.NEGATIVE));},true)
                    .action("OK",Style.PRIMARY,()->{r.complete(()->p.confirm(ButtonPrompt.Type.POSITIVE));},true);
                sheet.dialog.setOnDismissListener(d->{r.complete(p::dismiss);});ask(sheet,u);
                return r.result;
            }
            @Override public GeckoResult<PromptResponse> onTextPrompt(GeckoSession s,TextPrompt p){
                Once r=new Once();
                if(a.isFinishing()){r.complete(p::dismiss);return r.result;}
                Ui.Sheet sheet=u.sheet("This Page Asks",p.message==null?"":p.message);
                EditText field=u.input("");if(p.defaultValue!=null)field.setText(p.defaultValue);
                sheet.body.addView(u.space(20));sheet.body.addView(field,new LinearLayout.LayoutParams(-1,-2));
                sheet.action("Cancel",Style.SECONDARY,()->{r.complete(p::dismiss);},true)
                     .action("OK",Style.PRIMARY,()->{r.complete(()->p.confirm(field.getText().toString()));},true);
                sheet.dialog.setOnDismissListener(d->{r.complete(p::dismiss);});ask(sheet,u);
                return r.result;
            }
            @Override public GeckoResult<PromptResponse> onChoicePrompt(GeckoSession s,ChoicePrompt p){
                Once r=new Once();
                if(a.isFinishing() || p.choices==null){r.complete(p::dismiss);return r.result;}
                Ui.Sheet sheet=u.panel(Gravity.BOTTOM,.8f).wide(1000);
                List<ChoicePrompt.Choice> flat=new ArrayList<>();flatten(p.choices,flat);
                List<android.view.View> rows=new ArrayList<>();
                for(ChoicePrompt.Choice c:flat){
                    if(c.separator || c.disabled)continue;
                    rows.add(u.listRow(c.label==null?"":c.label,null,u.chosen(c.selected),()->{r.complete(()->p.confirm(c));sheet.dialog.dismiss();}));
                }
                LinearLayout list=u.column();list.setPadding(u.m(60),u.m(8),u.m(60),u.m(32));sheet.body.addView(list,new LinearLayout.LayoutParams(-1,-2));
                if(p.message!=null && !p.message.isEmpty()){list.addView(u.sheetHead(p.message,null,null));list.addView(u.space(14));}
                u.rows(list,rows.toArray(new android.view.View[0]));
                sheet.dialog.setOnDismissListener(d->{r.complete(p::dismiss);});ask(sheet,u);
                return r.result;
            }
        };
    }
    /** A page asks when it likes, so Manual stays in reach beside the question while Auto is on. */
    private static void ask(Ui.Sheet sheet,Ui u){ResistanceControl.beside(sheet,u,()->RideService.running);sheet.show();}
    /** A prompt's answer, given once. */
    private static final class Once {
        final GeckoResult<GeckoSession.PromptDelegate.PromptResponse> result=new GeckoResult<>();
        private final PageAnswer<GeckoSession.PromptDelegate.PromptResponse> page=new PageAnswer<>(result::complete);
        void complete(java.util.function.Supplier<GeckoSession.PromptDelegate.PromptResponse> answer){page.give(answer);}
    }
    private static void flatten(GeckoSession.PromptDelegate.ChoicePrompt.Choice[] in,List<GeckoSession.PromptDelegate.ChoicePrompt.Choice> out){
        for(GeckoSession.PromptDelegate.ChoicePrompt.Choice c:in){if(c.items!=null)flatten(c.items,out);else out.add(c);}
    }

    /** Allow or deny, as a navigation delegate's result. */
    static GeckoResult<AllowOrDeny> allow(boolean ok){return GeckoResult.fromValue(ok?AllowOrDeny.ALLOW:AllowOrDeny.DENY);}

    /**
     * Clears website data: caches only ({@code signIns} false) keeps everyone signed in. Without the engine nothing of GeckoView's
     * is running, so its caches (cache/<profile>.default, cache/gecko_temp) are simply deleted; sign-ins can't be cleared then.
     */
    static GeckoResult<Void> clear(Context c,boolean signIns){
        if(!ready(c)){
            if(signIns)return GeckoResult.fromException(new NoEngine());
            GeckoResult<Void> done=new GeckoResult<>(); // answered on this thread's looper, like the engine's own
            File cache=c.getApplicationContext().getCacheDir();
            new Thread(()->{
                File[] dirs=cache.listFiles();
                if(dirs!=null)for(File d:dirs)if(d.isDirectory() && (d.getName().endsWith(".default") || d.getName().equals("gecko_temp")))UpdateLink.removeTree(d);
                done.complete(null);
            },"Clear page caches").start();
            return done;
        }
        return runtime(c).getStorageController().clearData(signIns?StorageController.ClearFlags.ALL:StorageController.ClearFlags.ALL_CACHES);
    }
    /** Signs out of one site everywhere (its cookies and stored data); fails with {@link NoEngine} when the engine isn't here. */
    static GeckoResult<Void> forget(Context c,String baseDomain){
        if(!ready(c))return GeckoResult.fromException(new NoEngine());
        return runtime(c).getStorageController().clearDataFromBaseDomain(baseDomain,StorageController.ClearFlags.ALL);
    }
}
