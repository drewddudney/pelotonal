package app.homegym.bike;

import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import java.util.ArrayDeque;
import java.util.HashMap;
import java.util.Map;
import org.json.JSONObject;
import org.mozilla.geckoview.GeckoSession;
import org.mozilla.geckoview.WebExtension;

/**
 * Talks to the page in one GeckoSession through the built-in ridebridge extension (assets/ridebridge). The extension's
 * content script connects on every page load; {@link #call} sends a named handler and its arguments and gets the handler's
 * answer (JSON-able: a string, number, boolean, object or null). Calls made before the page has connected wait for it (up to
 * {@link #WAIT_MS}); a call with no answer within its timeout gets {@code null}. Pages can also push events
 * ({@code RideBridge.send(name, data)} in a content script) to {@link Listener#onEvent}.
 *
 * Handlers live in the extension's feature scripts (watch.js, scenic.js, siege.js, music.js) and in common.js
 * (media.state, page.info).
 */
final class PageBridge {
    interface Answer {void answer(Object result);}
    interface Listener {void onEvent(String name,Object data);}
    static final long WAIT_MS=4000,TIMEOUT_MS=4000;
    private static final String TAG="PageBridge";
    private final Handler main=new Handler(Looper.getMainLooper());
    private final Map<Integer,Answer> pending=new HashMap<>();
    private final ArrayDeque<JSONObject> queued=new ArrayDeque<>();
    private WebExtension.Port port;
    private String pageUrl="";
    private int next=1;
    private Listener listener;
    private boolean closed;

    /** Hooks the bridge into {@code session}; the extension may still be installing, in which case it hooks in when ready. */
    PageBridge(GeckoSession session){
        GeckoHost.whenBridge(ext->{
            if(closed)return;
            session.getWebExtensionController().setMessageDelegate(ext,new WebExtension.MessageDelegate(){
                @Override public void onConnect(WebExtension.Port p){main.post(()->attach(p));}
            },"ride");
        });
    }
    void setListener(Listener l){listener=l;}
    /** The page the bridge is connected to now ("" before the first). */
    String page(){return pageUrl;}
    boolean connected(){return port!=null;}

    private void attach(WebExtension.Port p){
        if(closed){p.disconnect();return;}
        port=p;
        p.setDelegate(new WebExtension.PortDelegate(){
            @Override public void onPortMessage(Object message,WebExtension.Port from){main.post(()->received(message,from));}
            @Override public void onDisconnect(WebExtension.Port from){main.post(()->{if(port==from){port=null;failAll();}});}
        });
        while(!queued.isEmpty() && port!=null)port.postMessage(queued.poll());
    }
    private void received(Object message,WebExtension.Port from){
        if(!(message instanceof JSONObject))return;
        JSONObject m=(JSONObject)message;
        if(m.has("hello")){pageUrl=m.optString("hello","");return;}
        if(m.has("event")){if(listener!=null)listener.onEvent(m.optString("event"),m.opt("data"));return;}
        int id=m.optInt("id",-1);Answer a=pending.remove(id);
        if(a==null)return;
        if(m.has("error") && !m.isNull("error"))Log.i(TAG,"Handler error: "+m.optString("error"));
        Object r=m.isNull("result")?null:m.opt("result");
        a.answer(r);
    }

    /** Runs page handler {@code fn} with {@code args} (may be null); {@code answer} (may be null) gets its result or null. */
    void call(String fn,JSONObject args,Answer answer){call(fn,args,TIMEOUT_MS,answer);}
    void call(String fn,JSONObject args,long timeoutMs,Answer answer){
        if(closed){if(answer!=null)answer.answer(null);return;}
        int id=next++;
        JSONObject m=new JSONObject();
        try{m.put("id",id);m.put("fn",fn);m.put("args",args==null?new JSONObject():args);}catch(Exception ignored){}
        if(answer!=null){
            pending.put(id,answer);
            main.postDelayed(()->{Answer a=pending.remove(id);if(a!=null)a.answer(null);},(port==null?WAIT_MS:0)+timeoutMs);
        }
        if(port!=null)port.postMessage(m);
        else{queued.add(m);while(queued.size()>32)queued.poll();}
    }
    /** Builds handler arguments: args("rate",1.5,"muted",true). */
    static JSONObject args(Object... kv){
        JSONObject o=new JSONObject();
        try{for(int i=0;i+1<kv.length;i+=2)o.put(String.valueOf(kv[i]),kv[i+1]);}catch(Exception ignored){}
        return o;
    }
    private void failAll(){
        Map<Integer,Answer> copy=new HashMap<>(pending);pending.clear();
        for(Answer a:copy.values())a.answer(null);
    }
    /** The screen is going away: no more calls, pending answers get null. */
    void close(){closed=true;queued.clear();failAll();if(port!=null){try{port.disconnect();}catch(RuntimeException ignored){}port=null;}}
}
