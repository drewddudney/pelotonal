package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.util.Log;
import android.view.Gravity;
import android.widget.EditText;
import android.widget.LinearLayout;
import java.util.ArrayList;
import java.util.List;
import org.mozilla.geckoview.AllowOrDeny;
import org.mozilla.geckoview.GeckoPreferenceController;
import org.mozilla.geckoview.GeckoResult;
import org.mozilla.geckoview.GeckoRuntime;
import org.mozilla.geckoview.GeckoRuntimeSettings;
import org.mozilla.geckoview.GeckoSession;
import org.mozilla.geckoview.GeckoSessionSettings;
import org.mozilla.geckoview.StorageController;
import org.mozilla.geckoview.WebExtension;
import static app.homegym.bike.Ui.*;

/**
 * The app's own browser engine: Mozilla GeckoView (Firefox's engine), inside the APK, so Watch mode, Scenic and Music never
 * depend on the bike's system WebView, which can be too old for today's sites.
 *
 * One runtime for the whole app. Sessions are created per screen with a storage context: {@link #WEB} for the streaming and
 * music services.
 *
 * Pages are controlled through the built-in page bridge extension (assets/pagebridge): its content scripts register named
 * handlers (watch.js, scenic.js, music.js) that {@link PageBridge} calls and gets answers from. There is no
 * evaluateJavascript in GeckoView; every page action is a handler.
 */
final class GeckoHost {
    static final String TAG="GeckoHost";
    /** Storage context: streaming/music services and Scenic share one. */
    static final String WEB="ride-web";
    /** The built-in extension. GeckoView reinstalls it only when its manifest's version changes: bump that version whenever the manifest (its content-script list) changes. */
    static final String BRIDGE_ID="{7c4d1f0e-52a3-4b86-9d17-3e5b0a6c2f41}",BRIDGE_URL="resource://android/assets/pagebridge/";
    private static GeckoRuntime runtime;
    private static WebExtension bridge;
    private static final List<java.util.function.Consumer<WebExtension>> waiting=new ArrayList<>();
    private GeckoHost(){}

    /** The app's single runtime, created on first use (main thread). */
    static synchronized GeckoRuntime runtime(Context c){
        if(runtime!=null)return runtime;
        Context app=c.getApplicationContext();
        GeckoRuntimeSettings settings=new GeckoRuntimeSettings.Builder()
            .javaScriptEnabled(true)
            .remoteDebuggingEnabled(BuildConfig.DEBUG)
            .consoleOutput(BuildConfig.DEBUG)
            .aboutConfigEnabled(false)
            .loginAutofillEnabled(false)
            .doubleTapZoomingEnabled(false)
            .inputAutoZoomEnabled(false)
            .preferredColorScheme(GeckoRuntimeSettings.COLOR_SCHEME_DARK)
            .build();
        runtime=GeckoRuntime.create(app,settings);
        // Firefox lets one page play sound at a time: starting music would pause the show (Watch's "Keep music playing")
        // and a show would pause the music. The app's own mixer decides what's heard, so every page may play.
        pref("media.audioFocus.management",false);
        // Media is started by the bike's own playback buttons, not by a tap on the page.
        pref("media.geckoview.autoplay.request",false);
        pref("media.autoplay.default",0);
        // The page cache stays small: Firefox would size it from the bike's free space, and there is little of that.
        pref("browser.cache.disk.smart_size.enabled",false);
        pref("browser.cache.disk.capacity",64*1024);
        // No spare page process, started ahead for a next site: the screens here keep their pages open.
        pref("dom.ipc.processPrelaunch.enabled",false);
        runtime.getWebExtensionController().ensureBuiltIn(BRIDGE_URL,BRIDGE_ID).accept(ext->{
            List<java.util.function.Consumer<WebExtension>> todo;
            synchronized(GeckoHost.class){bridge=ext;todo=new ArrayList<>(waiting);waiting.clear();}
            Log.i(TAG,"Page bridge ready");
            for(java.util.function.Consumer<WebExtension> w:todo)w.accept(ext);
        },e->Log.w(TAG,"Page bridge failed to install",e));
        return runtime;
    }

    private static void pref(String name,boolean value){
        applied(name,GeckoPreferenceController.setGeckoPref(name,value,GeckoPreferenceController.PREF_BRANCH_DEFAULT));
    }
    private static void pref(String name,int value){
        applied(name,GeckoPreferenceController.setGeckoPref(name,value,GeckoPreferenceController.PREF_BRANCH_DEFAULT));
    }
    private static void applied(String name,GeckoResult<?> result){result.accept(v->{},e->Log.w(TAG,"Couldn't set "+name,e));}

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
                if(a.isFinishing()){r.complete(p.dismiss());return r.result;}
                Ui.Sheet sheet=u.sheet("This page says",p.message==null?"":p.message).action("OK",Style.PRIMARY,()->{},true);
                sheet.dialog.setOnDismissListener(d->{r.complete(p.dismiss());});sheet.show();
                return r.result;
            }
            @Override public GeckoResult<PromptResponse> onButtonPrompt(GeckoSession s,ButtonPrompt p){
                Once r=new Once();
                if(a.isFinishing()){r.complete(p.dismiss());return r.result;}
                Ui.Sheet sheet=u.sheet("This page asks",p.message==null?"":p.message)
                    .action("Cancel",Style.SECONDARY,()->{r.complete(p.confirm(ButtonPrompt.Type.NEGATIVE));},true)
                    .action("OK",Style.PRIMARY,()->{r.complete(p.confirm(ButtonPrompt.Type.POSITIVE));},true);
                sheet.dialog.setOnDismissListener(d->{r.complete(p.dismiss());});sheet.show();
                return r.result;
            }
            @Override public GeckoResult<PromptResponse> onTextPrompt(GeckoSession s,TextPrompt p){
                Once r=new Once();
                if(a.isFinishing()){r.complete(p.dismiss());return r.result;}
                Ui.Sheet sheet=u.sheet("This page asks",p.message==null?"":p.message);
                EditText field=u.input("");if(p.defaultValue!=null)field.setText(p.defaultValue);
                sheet.body.addView(u.space(20));sheet.body.addView(field,new LinearLayout.LayoutParams(-1,-2));
                sheet.action("Cancel",Style.SECONDARY,()->{r.complete(p.dismiss());},true)
                     .action("OK",Style.PRIMARY,()->{r.complete(p.confirm(field.getText().toString()));},true);
                sheet.dialog.setOnDismissListener(d->{r.complete(p.dismiss());});sheet.show();
                return r.result;
            }
            @Override public GeckoResult<PromptResponse> onChoicePrompt(GeckoSession s,ChoicePrompt p){
                Once r=new Once();
                if(a.isFinishing() || p.choices==null){r.complete(p.dismiss());return r.result;}
                Ui.Sheet sheet=u.panel(Gravity.BOTTOM,.7f);
                List<ChoicePrompt.Choice> flat=new ArrayList<>();flatten(p.choices,flat);
                List<android.view.View> rows=new ArrayList<>();
                for(ChoicePrompt.Choice c:flat){
                    if(c.separator || c.disabled)continue;
                    rows.add(u.listRow(c.label==null?"":c.label,null,c.selected?u.rowValue("Selected"):null,()->{r.complete(p.confirm(c));sheet.dialog.dismiss();}));
                }
                android.widget.ScrollView scroll=new android.widget.ScrollView(a);LinearLayout list=u.column();
                u.rows(list,rows.toArray(new android.view.View[0]));scroll.addView(list);
                if(p.message!=null && !p.message.isEmpty())sheet.body.addView(u.title(p.message));
                sheet.body.addView(scroll,new LinearLayout.LayoutParams(-1,-2));
                sheet.dialog.setOnDismissListener(d->{r.complete(p.dismiss());});sheet.show();
                return r.result;
            }
        };
    }
    /** A prompt's answer, given once: whichever comes first of a button or the sheet closing. */
    private static final class Once {
        final GeckoResult<GeckoSession.PromptDelegate.PromptResponse> result=new GeckoResult<>();
        private boolean done;
        void complete(GeckoSession.PromptDelegate.PromptResponse response){if(done)return;done=true;result.complete(response);}
    }
    private static void flatten(GeckoSession.PromptDelegate.ChoicePrompt.Choice[] in,List<GeckoSession.PromptDelegate.ChoicePrompt.Choice> out){
        for(GeckoSession.PromptDelegate.ChoicePrompt.Choice c:in){if(c.items!=null)flatten(c.items,out);else out.add(c);}
    }

    /** Allow or deny, as a navigation delegate's result. */
    static GeckoResult<AllowOrDeny> allow(boolean ok){return GeckoResult.fromValue(ok?AllowOrDeny.ALLOW:AllowOrDeny.DENY);}

    /** Clears website data: caches only ({@code signIns} false) keeps everyone signed in. */
    static GeckoResult<Void> clear(Context c,boolean signIns){
        return runtime(c).getStorageController().clearData(signIns?StorageController.ClearFlags.ALL:StorageController.ClearFlags.ALL_CACHES);
    }
    /** Signs out of one site everywhere (its cookies and stored data). */
    static GeckoResult<Void> forget(Context c,String baseDomain){
        return runtime(c).getStorageController().clearDataFromBaseDomain(baseDomain,StorageController.ClearFlags.ALL);
    }
}
