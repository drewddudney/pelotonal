package app.homegym.bike;

import android.app.Activity;
import android.content.*;
import android.content.pm.*;
import android.content.pm.Signature;
import android.graphics.*;
import android.net.*;
import android.net.nsd.*;
import android.os.*;
import android.util.Log;
import android.view.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.locks.ReentrantLock;

/**
 * Updates from the Mac: new versions of Ride Together arrive over the home Wi-Fi, so installing never depends on Wi-Fi adb
 * (which the bike turns off whenever it loses power). A small HTTP listener in Ride Together's main process, started and stopped
 * by RideService: bound to the bike's Wi-Fi address on port 47832, answering only the home network (RFC 1918, the Wi-Fi's own
 * subnet), a few requests a second per address, one request at a time, advertised over mDNS as {@code _rideupdate._tcp}; QA
 * builds also listen on loopback for the emulator's adb forward. The Mac's side is bike/tools/bike-link.py; the protocol is in
 * UpdateRules.
 *
 * Pairing: Apps → Updates → Pair a Mac shows an 8-digit code; the Mac sends it once and gets a fresh 256-bit key,
 * kept only in this app's private preferences (never shared storage, never logged). Every other request is signed with it.
 * {@code POST /update} streams the APK to files/updates (never into memory), checks its hash, package, version and signer, and
 * marks it ready; the rider installs it with a tap when nobody is riding (UpdateInstall, UpdateSheet). {@code POST /engine} stores
 * the web engine the APK leaves out (GeckoEngine) in files/engine. A build's {@link Extras} may take more. {@code /status},
 * {@code /logs} (this process's logcat) and {@code /screen} (the front Ride Together screen through PixelCopy) help from the Mac.
 */
final class UpdateLink {
    private static final String TAG="UpdateLink";
    /** App-private preferences: the key, the paired Mac, the ready update and the last result. */
    static final String PREFS="update-link";
    private static final String KEY="key",MAC="mac",PAIRED_AT="paired-at",READY_NAME="ready-name",READY_CODE="ready-code",SNOOZED="snoozed-code",
        INSTALLING="installing-code",LAST_AT="last-update-at",LAST_NAME="last-update-name",LAST_RESULT="last-result",JUST_UPDATED="just-updated";
    /** A request's head must arrive within 5 s; an upload within 10 minutes, never stalling for more than 30 s. */
    static final long HEAD_MS=5000,UPLOAD_MS=10*60_000L;
    static final int STALL_MS=30_000;
    private static UpdateLink running;
    private static final ArrayList<Runnable> listeners=new ArrayList<>();
    /** The pairing code (guarded by UpdateLink.class: the sheet on the main thread, a Mac on the listener's). */
    private static final UpdateRules.Pairing pairing=new UpdateRules.Pairing(new SecureRandom());
    /** What the listener is doing, in words (the Apps sheet, QA). */
    static volatile String status="Updates from the Mac are off";

    final Context app;
    private final Handler main=new Handler(Looper.getMainLooper());
    private final NetRules.RateLimit limit=new NetRules.RateLimit(12,250); // all sources together
    private final UpdateRules.Nonces nonces=new UpdateRules.Nonces();
    /** One request at a time, across the Wi-Fi and loopback listeners (an upload holds it for minutes). */
    private final ReentrantLock one=new ReentrantLock();
    private final ConnectivityManager connectivity;
    private ConnectivityManager.NetworkCallback wifiWatch;
    private volatile ServerSocket wifiServer,loopServer;
    private volatile Inet4Address wifiAddress;private volatile int wifiPrefix;
    private NsdManager nsd;private NsdManager.RegistrationListener registered;

    private UpdateLink(Context c){app=c.getApplicationContext();connectivity=(ConnectivityManager)app.getSystemService(Context.CONNECTIVITY_SERVICE);}

    // ---------------------------------------------------------------- lifecycle (RideService, main thread)
    static void start(Context c){
        if(running!=null)return;
        reconcile(c);running=new UpdateLink(c);running.begin();
    }
    static void stop(){UpdateLink u=running;running=null;if(u!=null)u.end();}

    private void begin(){
        if(BuildFlags.QA)loopServer=listen(InetAddress.getLoopbackAddress(),"loopback");
        wifiWatch=new ConnectivityManager.NetworkCallback(){
            @Override public void onLinkPropertiesChanged(Network n,LinkProperties p){main.post(()->wifiChanged(p));}
            @Override public void onLost(Network n){main.post(()->wifiChanged(null));}
        };
        try{connectivity.registerNetworkCallback(new NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build(),wifiWatch);}
        catch(RuntimeException e){Log.w(TAG,"Can't follow Wi-Fi",e);wifiWatch=null;}
        status="Waiting for Wi-Fi";changed();
    }
    private void end(){
        main.removeCallbacks(advertiseSoon);
        if(wifiWatch!=null)try{connectivity.unregisterNetworkCallback(wifiWatch);}catch(RuntimeException ignored){}
        wifiWatch=null;unadvertise();close(wifiServer);close(loopServer);wifiServer=null;loopServer=null;wifiAddress=null;
        status="Updates from the Mac are off";Log.i(TAG,"Stopped");changed();
    }
    /** Wi-Fi came, changed address, or went: the listener follows the bike's Wi-Fi address. */
    private void wifiChanged(LinkProperties p){
        if(running!=this)return;
        Inet4Address now=null;int prefix=0;
        if(p!=null)for(LinkAddress a:p.getLinkAddresses())if(a.getAddress() instanceof Inet4Address && !a.getAddress().isLoopbackAddress()){now=(Inet4Address)a.getAddress();prefix=a.getPrefixLength();break;}
        if(now!=null && now.equals(wifiAddress) && wifiServer!=null && !wifiServer.isClosed())return;
        unadvertise();close(wifiServer);wifiServer=null;wifiAddress=now;wifiPrefix=prefix;
        if(now==null){status="Waiting for Wi-Fi";Log.i(TAG,"No Wi-Fi address; not listening on the LAN");changed();return;}
        wifiServer=listen(now,"Wi-Fi");
        // Advertised after a short pause (it used to follow the coding alerts' advertisement); the Mac finds it by its type.
        if(wifiServer!=null){status="Listening on "+now.getHostAddress()+":"+UpdateRules.PORT;main.removeCallbacks(advertiseSoon);main.postDelayed(advertiseSoon,3000);}
        changed();
    }
    private final Runnable advertiseSoon=()->{if(running==this)advertise();};
    private ServerSocket listen(InetAddress at,String label){
        try{
            ServerSocket s=new ServerSocket();s.setReuseAddress(true);s.bind(new InetSocketAddress(at,UpdateRules.PORT),4);
            boolean loopback=at.isLoopbackAddress();
            Thread t=new Thread(()->serve(s,loopback),"UpdateLink-"+label);t.setDaemon(true);t.start();
            Log.i(TAG,"Listening on "+at.getHostAddress()+":"+UpdateRules.PORT+" ("+label+")");
            return s;
        }catch(IOException e){Log.w(TAG,"Can't listen on "+at.getHostAddress()+":"+UpdateRules.PORT+" ("+label+")",e);status="Couldn’t open port "+UpdateRules.PORT;return null;}
    }
    private static void close(ServerSocket s){if(s!=null)try{s.close();}catch(IOException ignored){}}

    // ---------------------------------------------------------------- mDNS, so the Mac finds the bike again
    private void advertise(){
        if(registered!=null || wifiServer==null)return;
        try{
            if(nsd==null)nsd=(NsdManager)app.getSystemService(Context.NSD_SERVICE);
            NsdServiceInfo info=new NsdServiceInfo();info.setServiceName(UpdateRules.SERVICE_NAME);info.setServiceType(UpdateRules.SERVICE_TYPE);info.setPort(UpdateRules.PORT);
            info.setAttribute("v","1");
            NsdManager.RegistrationListener l=new NsdManager.RegistrationListener(){
                public void onServiceRegistered(NsdServiceInfo i){Log.i(TAG,"Advertised as \""+i.getServiceName()+"\" "+UpdateRules.SERVICE_TYPE);}
                public void onRegistrationFailed(NsdServiceInfo i,int code){Log.w(TAG,"mDNS registration failed ("+code+")");main.post(()->{if(registered==this)registered=null;});}
                public void onServiceUnregistered(NsdServiceInfo i){}
                public void onUnregistrationFailed(NsdServiceInfo i,int code){}
            };
            registered=l;nsd.registerService(info,NsdManager.PROTOCOL_DNS_SD,l);
        }catch(RuntimeException e){registered=null;Log.w(TAG,"No mDNS advertisement",e);}
    }
    private void unadvertise(){
        NsdManager.RegistrationListener l=registered;registered=null;
        if(l!=null && nsd!=null)try{nsd.unregisterService(l);}catch(RuntimeException ignored){}
    }

    // ---------------------------------------------------------------- one request at a time
    private void serve(ServerSocket server,boolean loopback){
        while(!server.isClosed()){
            Socket s;
            try{s=server.accept();}catch(IOException e){if(server.isClosed())break;continue;}
            try{answer(s,loopback);}catch(IOException|RuntimeException e){Log.i(TAG,"Request dropped: "+e.getClass().getSimpleName());}
            finally{try{s.close();}catch(IOException ignored){}}
        }
    }
    /** Reads stop at a deadline as well as on the socket's own stall timeout, so a trickling client can't hold the listener. */
    static final class Timed extends FilterInputStream {
        volatile long deadline;
        Timed(InputStream in,long deadline){super(in);this.deadline=deadline;}
        private void check() throws SocketTimeoutException {if(SystemClock.elapsedRealtime()>deadline)throw new SocketTimeoutException("request too slow");}
        @Override public int read() throws IOException {check();return super.read();}
        @Override public int read(byte[] b,int off,int len) throws IOException {check();return super.read(b,off,len);}
    }
    private void answer(Socket s,boolean loopback) throws IOException {
        s.setSoTimeout((int)HEAD_MS);
        byte[] from=s.getInetAddress().getAddress();
        OutputStream out=new BufferedOutputStream(s.getOutputStream(),1<<16);
        Inet4Address wifi=wifiAddress;
        boolean home=NetRules.privateSource(from,loopback && BuildFlags.QA) && (loopback || NetRules.sameSubnet(from,wifi==null?null:wifi.getAddress(),wifiPrefix));
        if(!home){reply(out,403,"home network only",from);return;}
        // Each address gets its own allowance, so one noisy device can't use up everyone's; the shared one still caps the total.
        long now=SystemClock.elapsedRealtime();boolean allowed;
        synchronized(limit){allowed=perSource(from).allow(now) && limit.allow(now);}
        if(!allowed){reply(out,429,null,from);return;}
        if(!one.tryLock()){reply(out,503,"busy with another request (an upload?); try again shortly",from);return;}
        try{handle(s,out,from,now);}finally{one.unlock();}
    }
    private void handle(Socket s,OutputStream out,byte[] from,long now) throws IOException {
        Timed timed=new Timed(s.getInputStream(),now+HEAD_MS);
        InputStream in=new BufferedInputStream(timed,1<<16);
        ByteArrayOutputStream head=new ByteArrayOutputStream();int c,blank=0; // the head ends at an empty line (CRLF or LF)
        while(true){
            try{c=in.read();}catch(SocketTimeoutException e){reply(out,408,null,from);return;}
            if(c<0)return;
            head.write(c);if(head.size()>UpdateRules.MAX_HEAD){reply(out,431,null,from);return;}
            if(c=='\n'){if(blank==1)break;blank=1;}else if(c!='\r')blank=0;
        }
        UpdateRules.Request r;
        try{r=UpdateRules.request(head.toString("ISO-8859-1"));}catch(IllegalArgumentException e){reply(out,400,e.getMessage(),from);return;}
        String path=r.path;
        if(path.equals("/pair")){if(!"POST".equals(r.method)){reply(out,405,null,from);return;}pair(r,in,out,from);return;}
        String method=path.equals("/update") || path.equals("/engine")?"POST":path.equals("/status") || path.equals("/logs") || path.equals("/screen") || path.equals("/performance")?"GET"
            :BuildFlags.EXTRAS.method(path,r.method);
        if(method==null){reply(out,404,null,from);return;}
        if(!method.equals(r.method)){reply(out,405,null,from);return;}
        UpdateRules.Verdict v;
        synchronized(nonces){v=UpdateRules.authenticate(key(app),r,System.currentTimeMillis(),SystemClock.elapsedRealtime(),nonces);}
        if(!v.ok()){reply(out,v.status,v.why,from);return;}
        if(method.equals("GET")){
            if(r.length>0){reply(out,400,"a GET has no body",from);return;}
            if(!UpdateRules.bodyMatches(r,UpdateRules.EMPTY_SHA256)){reply(out,400,"a GET signs the empty body’s hash",from);return;}
        }
        switch(path){
            case "/status":status(r.query,out,from);break;
            case "/logs":logs(r,out,from);break;
            case "/screen":screen(out,from);break;
            case "/performance":performance(out);break;
            case "/engine":engine(r,s,timed,in,out,from);break;
            case "/update":update(r,s,timed,in,out,from);break;
            default:BuildFlags.EXTRAS.answer(this,r,s,timed,in,out,from);
        }
    }
    /** Requests per source address: 3 at once, then one a second (most recently seen 64 addresses). Guarded by {@link #limit}. */
    private final LinkedHashMap<String,NetRules.RateLimit> sources=new LinkedHashMap<String,NetRules.RateLimit>(16,.75f,true){
        @Override protected boolean removeEldestEntry(Map.Entry<String,NetRules.RateLimit> e){return size()>64;}
    };
    private NetRules.RateLimit perSource(byte[] from){
        String key=NetRules.dotted(from);NetRules.RateLimit r=sources.get(key);
        if(r==null){r=new NetRules.RateLimit(3,1000);sources.put(key,r);}
        return r;
    }
    static void reply(OutputStream out,int status,String why,byte[] from){
        send(out,UpdateRules.error(status,why));
        Log.i(TAG,"Answered "+status+(why==null?"":" ("+why+")")+" to "+from(from));
    }
    static void send(OutputStream out,byte[]... parts){
        try{for(byte[] p:parts)out.write(p);out.flush();}catch(IOException ignored){}
    }
    static String from(byte[] a){String d=NetRules.dotted(a);return d.isEmpty()?"loopback":d;}
    /** A whole small body, or null when it ends early. */
    static byte[] body(InputStream in,int length) throws IOException {
        byte[] b=new byte[length];int got=0;
        while(got<length){int n=in.read(b,got,length-got);if(n<0)return null;got+=n;}
        return b;
    }

    // ---------------------------------------------------------------- POST /pair (the only unsigned request)
    private void pair(UpdateRules.Request r,InputStream in,OutputStream out,byte[] from) throws IOException {
        if(r.length<0){reply(out,411,null,from);return;}
        if(r.length>UpdateRules.MAX_PAIR_BODY){reply(out,413,"1 KB at most",from);return;}
        byte[] body;
        try{body=body(in,(int)r.length);}catch(SocketTimeoutException e){reply(out,408,null,from);return;}
        if(body==null){reply(out,400,"short body",from);return;}
        Object parsed;
        try{parsed=Json.parse(new String(body,StandardCharsets.UTF_8));}catch(IllegalArgumentException e){reply(out,400,"not JSON",from);return;}
        if(!(parsed instanceof Map)){reply(out,400,"not an object",from);return;}
        Map<?,?> o=(Map<?,?>)parsed;
        Object code=o.get("code"),name=o.get("name");
        UpdateRules.Pairing.Attempt a;
        synchronized(UpdateLink.class){a=pairing.attempt(code instanceof String?((String)code).replace(" ",""):null,SystemClock.elapsedRealtime());}
        switch(a.result){
            case CLOSED:reply(out,409,"no pairing code is showing on the bike: open Apps → Updates → Pair a Mac",from);return;
            case LOCKED:reply(out,429,PhonePairing.lockedText(a.waitMs),from);main.post(UpdateLink::changed);return;
            case WRONG:reply(out,401,"wrong code"+(a.waitMs>0?". "+PhonePairing.lockedText(a.waitMs):""),from);main.post(UpdateLink::changed);return;
            default:break;
        }
        byte[] raw=new byte[32];new SecureRandom().nextBytes(raw);String key=UpdateRules.hex(raw);
        String mac=PhonePairing.clean(name instanceof String?(String)name:"");
        // Stored before answering: the Mac only hears the key once the bike has it. One Mac at a time: this replaces any other.
        boolean saved=prefs(app).edit().putString(KEY,key).putString(MAC,mac.isEmpty()?"a Mac":mac).putLong(PAIRED_AT,System.currentTimeMillis()).commit();
        if(!saved){reply(out,500,"couldn’t save the key",from);return;}
        synchronized(nonces){nonces.clear();}
        PackageInfo own=own(app);
        LinkedHashMap<String,Object> m=new LinkedHashMap<>();
        m.put("ok",true);m.put("key",key);m.put("bike","Ride Together");m.put("versionName",own==null?"":own.versionName);m.put("versionCode",own==null?0L:own.getLongVersionCode());
        send(out,UpdateRules.json(200,m));
        Log.i(TAG,"Paired with "+(mac.isEmpty()?"a Mac":mac)+" at "+from(from));
        main.post(UpdateLink::changed);
    }

    // ---------------------------------------------------------------- GET /status
    private void status(String query,OutputStream out,byte[] from){
        PackageInfo own=own(app);
        String[] rider={""};boolean riding=onMain(()->{RideService r=RideService.running;rider[0]=r!=null?r.rider:Household.current(app.getSharedPreferences("household",Context.MODE_PRIVATE));return riding(app);},true);
        Ready ready=ready(app);
        Map<String,Object> m=UpdateRules.status(own==null?"":own.versionName,own==null?0:own.getLongVersionCode(),rider[0].isEmpty()?"":Ui.riderName(rider[0]),riding,free(app),
            ready==null?null:ready.name,prefs(app).getLong(LAST_AT,0),macName(app));
        // ?storage=1 (bike/build.sh status --storage): what an install may use, and what's using the space, folder by folder.
        m.put("engine",GeckoEngine.status(app)); // also tells the Mac this version takes POST /engine
        BuildFlags.EXTRAS.status(app,m);
        if(("&"+query+"&").contains("&storage=1&")){m.put("roomBytes",room(app));m.put("storage",StorageSheet.folders(app));}
        send(out,UpdateRules.json(200,m));
    }

    /** Read-only counters; same signed home-network authentication as status/logs. No inputs or ride controls. */
    private void performance(OutputStream out){
        Map<String,Object> values=new LinkedHashMap<>();
        values.put("elapsedMs",SystemClock.elapsedRealtime());values.put("processCpuMs",android.os.Process.getElapsedCpuTime());
        Runtime runtime=Runtime.getRuntime();values.put("javaHeapBytes",runtime.totalMemory()-runtime.freeMemory());
        values.put("nativeHeapBytes",Debug.getNativeHeapAllocatedSize());
        Debug.MemoryInfo memory=new Debug.MemoryInfo();Debug.getMemoryInfo(memory);values.put("pssKiB",memory.getTotalPss());
        android.app.ActivityManager manager=(android.app.ActivityManager)app.getSystemService(Context.ACTIVITY_SERVICE);
        if(manager!=null){android.app.ActivityManager.MemoryInfo system=new android.app.ActivityManager.MemoryInfo();manager.getMemoryInfo(system);values.put("availableMemoryBytes",system.availMem);values.put("totalMemoryBytes",system.totalMem);values.put("lowMemory",system.lowMemory);}
        Map<String,Object> uiState=onMain(()->{Map<String,Object> state=new LinkedHashMap<>();Map<String,Object> game=BuildFlags.EXTRAS.performance();if(game!=null)state.put("game",game);return state;},new LinkedHashMap<>());
        values.putAll(uiState);values.put("elapsedMs",SystemClock.elapsedRealtime());values.put("processCpuMs",android.os.Process.getElapsedCpuTime());send(out,UpdateRules.json(200,values));
    }

    // ---------------------------------------------------------------- POST /update: streamed to disk, then checked
    private void update(UpdateRules.Request r,Socket s,Timed timed,InputStream in,OutputStream out,byte[] from) throws IOException {
        if(r.length<0){reply(out,411,"Content-Length required",from);return;}
        if(r.length==0){reply(out,400,"empty upload",from);return;}
        if(r.length>UpdateRules.MAX_APK){reply(out,413,UpdateRules.mb(UpdateRules.MAX_APK)+" at most",from);return;}
        if(UpdateInstall.busy()){reply(out,409,"an update is installing on the bike right now",from);return;}
        File dir=updatesDir(app);
        long before=room(app),guess=UpdateRules.nativeGuess(r.length);
        if(!UpdateRules.roomFor(r.length,guess,before-r.length)){
            // Nobody should have to visit Bike storage first: clear the page and thumbnail caches here, then measure again.
            Log.i(TAG,"Short of room for "+UpdateRules.mb(r.length)+" ("+UpdateRules.mb(before)+" usable); clearing caches");
            clearCaches(app);before=room(app);
        }
        if(!UpdateRules.roomFor(r.length,guess,before-r.length)){reply(out,507,UpdateRules.shortOfRoom(UpdateRules.installRoom(r.length,guess),before-r.length)+" (bike/build.sh status --storage shows what’s using it)",from);return;}
        if(r.expectsContinue())send(out,UpdateRules.CONTINUE); // the Mac sends the APK only now
        s.setSoTimeout(STALL_MS);timed.deadline=SystemClock.elapsedRealtime()+UPLOAD_MS;
        File part=new File(dir,"receiving.apk");
        MessageDigest sha;try{sha=MessageDigest.getInstance("SHA-256");}catch(NoSuchAlgorithmException e){reply(out,500,"no SHA-256",from);return;}
        long got=0,started=SystemClock.elapsedRealtime();
        try(FileOutputStream file=new FileOutputStream(part)){
            byte[] buf=new byte[1<<16];
            while(got<r.length){
                int n;
                try{n=in.read(buf,0,(int)Math.min(buf.length,r.length-got));}
                catch(SocketTimeoutException e){part.delete();reply(out,408,SystemClock.elapsedRealtime()>timed.deadline?"the upload took longer than 10 minutes":"the upload stalled for 30 s",from);return;}
                if(n<0){part.delete();reply(out,400,"the upload ended early ("+got+" of "+r.length+" bytes)",from);return;}
                try{file.write(buf,0,n);}catch(IOException e){part.delete();reply(out,507,"couldn’t save the upload: "+e.getMessage(),from);return;}
                sha.update(buf,0,n);got+=n;
            }
            file.getFD().sync();
        }catch(IOException e){part.delete();throw e;}
        Log.i(TAG,"Received "+UpdateRules.mb(got)+" from "+from(from)+" in "+(SystemClock.elapsedRealtime()-started)/1000+" s");
        if(!UpdateRules.bodyMatches(r,UpdateRules.hex(sha.digest()))){part.delete();reply(out,400,"the upload arrived damaged (its SHA-256 doesn’t match)",from);return;}
        UpdateRules.Apk apk=read(part);
        PackageInfo own=own(app);
        UpdateRules.Verdict v=own==null?new UpdateRules.Verdict(500,"can’t read the installed app"):
            UpdateRules.judge(own.packageName,own.getLongVersionCode(),own.versionName,signers(own),apk,part.length(),nativeBytes(part),room(app));
        if(!v.ok()){part.delete();reply(out,v.status,v.why,from);return;}
        File ready=readyFile(app);
        if(ready.exists() && !ready.delete() || !part.renameTo(ready)){part.delete();reply(out,500,"couldn’t keep the update",from);return;}
        prefs(app).edit().putString(READY_NAME,apk.versionName).putLong(READY_CODE,apk.versionCode).remove(LAST_RESULT).remove(INSTALLING).commit();
        boolean riding=onMain(()->riding(app),true);
        LinkedHashMap<String,Object> m=new LinkedHashMap<>();
        m.put("ok",true);m.put("ready",true);m.put("versionName",apk.versionName);m.put("versionCode",apk.versionCode);m.put("riding",riding);
        send(out,UpdateRules.json(200,m));
        Log.i(TAG,"Update "+apk.versionName+" ("+apk.versionCode+") is ready to install");
        main.post(UpdateLink::changed);
    }

    // ---------------------------------------------------------------- POST /engine: the web engine, which the APK leaves out
    /**
     * The web engine from the Mac (bike-link.py push or engine): GeckoView's libxul.so, named by the SHA-256 the request's
     * signature covers, so this version can also take the engine a newer version will need, sent ahead of its APK. Streamed to
     * files/engine/<sha>/libxul.so.part, synced, its hash checked, renamed into place, and only then marked "verified"
     * (GeckoEngine), the mark GeckoView starts by. An engine already here and checked is answered at once, unsent; the engine in
     * use is never rewritten. Refused while a game is open: GeckoView must start before a game's engine does, and one arriving
     * in between could start it in the middle of the game.
     */
    private void engine(UpdateRules.Request r,Socket s,Timed timed,InputStream in,OutputStream out,byte[] from) throws IOException {
        if(r.length<0){reply(out,411,"Content-Length required",from);return;}
        String sha=r.header("x-ride-body-sha256").toLowerCase(Locale.ROOT);
        EngineRules.Need need=GeckoEngine.need(app);String expected=need==null?null:need.sha256;
        synchronized(GeckoEngine.FILES){
            // The one this version needs counts as here only at the size its engine.json gives; otherwise it's sent again.
            if(sha.equals(expected)?GeckoEngine.verified(app,sha,need.bytes):EngineRules.have(sha,GeckoEngine.verifiedEngines(app))){
                engineAnswer(out,sha,false,GeckoEngine.lib(app,sha).length());Log.i(TAG,"Engine "+sha.substring(0,12)+" is already here");return;
            }
            if(r.length>0 && r.length<=EngineRules.MAX_ENGINE && sha.equals(expected) && r.length!=need.bytes){reply(out,422,"this version expects its engine to be "+need.bytes+" bytes, not "+r.length,from);return;}
            String busy=onMain(()->{String game=BuildFlags.EXTRAS.openGame();return game==null?null:game+" is open on the bike";},"the bike didn’t answer in time");
            if(busy!=null){reply(out,409,busy+"; send the engine again once it’s closed",from);return;}
            File root=GeckoEngine.root(app);String[] names=root.list();
            List<String> replaced=EngineRules.replaced(sha,expected,names==null?Collections.emptyList():Arrays.asList(names));
            long freed=0;for(String name:replaced)freed+=sizeOf(new File(root,name));
            long before=room(app);
            UpdateRules.Verdict v=EngineRules.accept(sha,r.length,before,freed);
            if(v.status==507){
                Log.i(TAG,"Short of room for the engine ("+UpdateRules.mb(r.length)+", "+UpdateRules.mb(before)+" usable); clearing caches");
                clearCaches(app);before=room(app);v=EngineRules.accept(sha,r.length,before,freed);
            }
            if(!v.ok()){reply(out,v.status,v.why,from);return;}
            for(String name:replaced){Log.i(TAG,"Removing "+(EngineRules.sha(name)?"engine "+name.substring(0,12):name)+" to make way for "+sha.substring(0,12));removeTree(new File(root,name));}
            File dir=GeckoEngine.dir(app,sha),part=new File(dir,EngineRules.PART),lib=GeckoEngine.lib(app,sha);
            if(!dir.isDirectory() && !dir.mkdirs()){reply(out,500,"couldn’t make the engine’s folder",from);return;}
            if(!allocate(app,dir,r.length)){reply(out,507,"Android couldn’t set aside "+UpdateRules.mb(r.length)+" for the engine",from);return;}
            if(r.expectsContinue())send(out,UpdateRules.CONTINUE); // the Mac sends the engine only now
            s.setSoTimeout(STALL_MS);timed.deadline=SystemClock.elapsedRealtime()+UPLOAD_MS;
            MessageDigest digest;try{digest=MessageDigest.getInstance("SHA-256");}catch(NoSuchAlgorithmException e){reply(out,500,"no SHA-256",from);return;}
            long got=0,started=SystemClock.elapsedRealtime();
            try(FileOutputStream file=new FileOutputStream(part)){
                byte[] buf=new byte[1<<16];
                while(got<r.length){
                    int n;
                    try{n=in.read(buf,0,(int)Math.min(buf.length,r.length-got));}
                    catch(SocketTimeoutException e){part.delete();reply(out,408,SystemClock.elapsedRealtime()>timed.deadline?"the upload took longer than 10 minutes":"the upload stalled for 30 s",from);return;}
                    if(n<0){part.delete();reply(out,400,"the upload ended early ("+got+" of "+r.length+" bytes)",from);return;}
                    try{file.write(buf,0,n);}catch(IOException e){part.delete();reply(out,507,"couldn’t save the engine: "+e.getMessage(),from);return;}
                    digest.update(buf,0,n);got+=n;
                }
                file.getFD().sync();
            }catch(IOException e){part.delete();throw e;}
            Log.i(TAG,"Received a "+UpdateRules.mb(got)+" engine from "+from(from)+" in "+(SystemClock.elapsedRealtime()-started)/1000+" s");
            if(!UpdateRules.bodyMatches(r,UpdateRules.hex(digest.digest()))){part.delete();reply(out,400,"the engine arrived damaged (its SHA-256 doesn’t match)",from);return;}
            busy=onMain(()->{String game=BuildFlags.EXTRAS.openGame();return game==null?null:game+" was opened during the upload";},"the bike didn’t answer in time");
            if(busy!=null){part.delete();reply(out,409,busy+"; send the engine again once it’s closed",from);return;}
            if(lib.exists() && !lib.delete() || !part.renameTo(lib)){part.delete();reply(out,500,"couldn’t put the engine in place",from);return;}
            GeckoEngine.syncDir(dir);
            try{GeckoEngine.writeMarker(app,sha,got);}catch(IOException e){reply(out,500,e.getMessage(),from);return;}
        }
        boolean inUse=sha.equals(expected);
        engineAnswer(out,sha,true,r.length);
        Log.i(TAG,"Web engine "+sha.substring(0,12)+(inUse?" is ready":" is kept for a newer version"));
        main.post(UpdateLink::changed);
    }
    private void engineAnswer(OutputStream out,String sha,boolean received,long bytes){
        EngineRules.Need need=GeckoEngine.need(app);
        LinkedHashMap<String,Object> m=new LinkedHashMap<>();
        m.put("ok",true);m.put("sha256",sha);m.put("bytes",bytes);m.put("received",received);m.put("inUse",need!=null && sha.equals(need.sha256));
        m.put("ready",GeckoEngine.ready(app));m.put("roomBytes",room(app));
        send(out,UpdateRules.json(200,m));
    }
    private static long sizeOf(File f){
        if(f.isFile())return f.length();
        long sum=0;File[] children=f.listFiles();if(children!=null)for(File c:children)sum+=sizeOf(c);return sum;
    }
    /** Asks Android for {@code bytes} on this file's volume, clearing other caches if it must. */
    static boolean allocate(Context app,File on,long bytes){
        try{android.os.storage.StorageManager sm=app.getSystemService(android.os.storage.StorageManager.class);sm.allocateBytes(sm.getUuidForPath(on),bytes);return true;}
        catch(IOException|RuntimeException e){Log.w(TAG,"Couldn't set aside "+UpdateRules.mb(bytes),e);return false;}
    }
    /** Deletes a folder of this app's own files; true when there was one. */
    static boolean removeTree(File dir){
        java.nio.file.Path root=dir.toPath();
        if(!java.nio.file.Files.exists(root,java.nio.file.LinkOption.NOFOLLOW_LINKS))return false;
        try{java.nio.file.Files.walkFileTree(root,new java.nio.file.SimpleFileVisitor<java.nio.file.Path>(){
            @Override public java.nio.file.FileVisitResult visitFile(java.nio.file.Path f,java.nio.file.attribute.BasicFileAttributes a)throws IOException{java.nio.file.Files.delete(f);return java.nio.file.FileVisitResult.CONTINUE;}
            @Override public java.nio.file.FileVisitResult postVisitDirectory(java.nio.file.Path d,IOException e)throws IOException{if(e!=null)throw e;java.nio.file.Files.delete(d);return java.nio.file.FileVisitResult.CONTINUE;}
        });}catch(IOException e){Log.w(TAG,"Couldn't remove "+dir.getName(),e);}
        return true;
    }

    /**
     * What an APK says it is. GET_SIGNATURES is asked for alongside GET_SIGNING_CERTIFICATES: on Android 9 and 10 an archive's
     * certificates are only collected (and the APK's signature verified) when GET_SIGNATURES is set.
     */
    @SuppressWarnings("deprecation")
    private UpdateRules.Apk read(File apk){
        PackageInfo info;
        try{info=app.getPackageManager().getPackageArchiveInfo(apk.getPath(),PackageManager.GET_SIGNING_CERTIFICATES|PackageManager.GET_SIGNATURES);}
        catch(RuntimeException e){Log.w(TAG,"Couldn't read the upload",e);return null;}
        return info==null?null:new UpdateRules.Apk(info.packageName,info.getLongVersionCode(),info.versionName,signers(info));
    }
    /** SHA-256 of each certificate the APK's contents are signed with. */
    @SuppressWarnings("deprecation")
    static List<String> signers(PackageInfo info){
        Signature[] s=info.signingInfo!=null?info.signingInfo.getApkContentsSigners():info.signatures;
        ArrayList<String> out=new ArrayList<>();
        if(s!=null)for(Signature x:s)try{out.add(UpdateRules.hex(MessageDigest.getInstance("SHA-256").digest(x.toByteArray())));}catch(NoSuchAlgorithmException ignored){}
        return out;
    }
    static PackageInfo own(Context c){
        try{return c.getPackageManager().getPackageInfo(c.getPackageName(),PackageManager.GET_SIGNING_CERTIFICATES);}
        catch(PackageManager.NameNotFoundException e){return null;}
    }

    // ---------------------------------------------------------------- GET /logs: this process's logcat
    private void logs(UpdateRules.Request r,OutputStream out,byte[] from){
        int lines=UpdateRules.logLines(r.query);
        if(lines<0){reply(out,400,"lines must be a whole number from 1 to "+UpdateRules.MAX_LOG_LINES,from);return;}
        ByteArrayOutputStream text=new ByteArrayOutputStream();
        java.lang.Process p=null;
        try{
            p=new ProcessBuilder("logcat","-d","-v","threadtime","--pid="+android.os.Process.myPid(),"-t",Integer.toString(lines)).redirectErrorStream(true).start();
            java.lang.Process running=p;Thread guard=new Thread(()->{try{Thread.sleep(10_000);}catch(InterruptedException e){return;}running.destroy();},"UpdateLink-logs");guard.setDaemon(true);guard.start();
            try(InputStream in=p.getInputStream()){byte[] b=new byte[1<<14];int n;while((n=in.read(b))>0 && text.size()<16<<20)text.write(b,0,n);}
            guard.interrupt();
        }catch(IOException e){reply(out,500,"couldn’t read the log: "+e.getMessage(),from);return;}
        finally{if(p!=null)p.destroy();}
        byte[] b=text.toByteArray();
        send(out,UpdateRules.head(200,"text/plain; charset=utf-8",b.length),b);
    }

    // ---------------------------------------------------------------- GET /screen: the front Ride Together screen as a PNG
    private void screen(OutputStream out,byte[] from){
        CountDownLatch done=new CountDownLatch(1);Bitmap[] shot={null};
        main.post(()->capture(b->{shot[0]=b;done.countDown();}));
        try{if(!done.await(8,TimeUnit.SECONDS)){reply(out,500,"the screen didn’t copy in time",from);return;}}catch(InterruptedException e){return;}
        Bitmap b=shot[0];
        if(b==null){reply(out,409,"no Ride Together screen is in front (the bike may be asleep, or showing another app)",from);return;}
        ByteArrayOutputStream png=new ByteArrayOutputStream();b.compress(Bitmap.CompressFormat.PNG,100,png);b.recycle();
        byte[] bytes=png.toByteArray();
        send(out,UpdateRules.head(200,"image/png",bytes.length),bytes);
    }
    /** One copied surface and where it sits on the screen. */
    private static final class Layer {
        final View view;final Window window;final SurfaceView surface;final Bitmap bitmap;final int x,y;boolean copied;
        Layer(View view,Window window,SurfaceView surface){
            this.view=view;this.window=window;this.surface=surface;int[] at=new int[2];view.getLocationOnScreen(at);x=at[0];y=at[1];
            bitmap=Bitmap.createBitmap(Math.max(1,view.getWidth()),Math.max(1,view.getHeight()),Bitmap.Config.ARGB_8888);
        }
    }
    /**
     * Main thread: the front Ride Together screen as one bitmap, or null when none is in front. Its window, the SurfaceViews
     * under it (GeckoView's default view, the class player: their pixels aren't in the window) and any sheet over it are each
     * copied with PixelCopy and laid together. A window PixelCopy can't read is drawn in software instead.
     */
    private static void capture(java.util.function.Consumer<Bitmap> done){
        Activity a=WakeWatcher.front();
        if(a==null || a.isFinishing() || a.isDestroyed()){done.accept(null);return;}
        Window w=a.getWindow();View decor=w.getDecorView();
        if(!decor.isAttachedToWindow() || decor.getWidth()<=0 || decor.getHeight()<=0){done.accept(null);return;}
        ArrayList<Layer> layers=new ArrayList<>();
        ArrayList<SurfaceView> surfaces=new ArrayList<>();surfaces(decor,surfaces);
        for(SurfaceView v:surfaces)layers.add(new Layer(v,null,v));
        layers.add(new Layer(decor,w,null));
        for(Ui.Sheet s:Ui.showingSheets()){
            Window sw=s.dialog.getWindow();
            if(s.dialog.isShowing() && sw!=null && sw.getDecorView().isAttachedToWindow() && sw.getDecorView().getWidth()>0)layers.add(new Layer(sw.getDecorView(),sw,null));
        }
        Handler main=new Handler(Looper.getMainLooper());
        int[] left={layers.size()};
        Runnable compose=()->{
            int[] origin=new int[2];decor.getLocationOnScreen(origin);
            Bitmap out=Bitmap.createBitmap(decor.getWidth(),decor.getHeight(),Bitmap.Config.ARGB_8888);
            Canvas c=new Canvas(out);c.drawColor(Color.BLACK);
            for(Layer l:layers){
                if(l.copied)c.drawBitmap(l.bitmap,l.x-origin[0],l.y-origin[1],null);
                else if(l.window!=null){c.save();c.translate(l.x-origin[0],l.y-origin[1]);try{l.view.draw(c);}catch(RuntimeException ignored){}c.restore();}
                l.bitmap.recycle();
            }
            done.accept(out);
        };
        for(Layer l:layers){
            PixelCopy.OnPixelCopyFinishedListener finished=result->{l.copied=result==PixelCopy.SUCCESS;if(--left[0]==0)compose.run();};
            try{
                if(l.surface!=null)PixelCopy.request(l.surface,l.bitmap,finished,main);
                else PixelCopy.request(l.window,l.bitmap,finished,main);
            }catch(RuntimeException e){finished.onPixelCopyFinished(PixelCopy.ERROR_SOURCE_INVALID);}
        }
    }
    private static void surfaces(View v,List<SurfaceView> out){
        if(v.getVisibility()!=View.VISIBLE || v.getWidth()<=0 || v.getHeight()<=0)return;
        if(v instanceof SurfaceView){if(((SurfaceView)v).getHolder().getSurface().isValid())out.add((SurfaceView)v);return;}
        if(v instanceof ViewGroup){ViewGroup g=(ViewGroup)v;for(int i=0;i<g.getChildCount();i++)surfaces(g.getChildAt(i),out);}
    }

    // ---------------------------------------------------------------- state (the sheets read it on the main thread)
    static SharedPreferences prefs(Context c){return c.getApplicationContext().getSharedPreferences(PREFS,Context.MODE_PRIVATE);}
    private static String key(Context c){return prefs(c).getString(KEY,null);}
    static boolean paired(Context c){return UpdateRules.wellFormedKey(key(c));}
    static String macName(Context c){return paired(c)?prefs(c).getString(MAC,"a Mac"):null;}
    static long pairedAt(Context c){return prefs(c).getLong(PAIRED_AT,0);}
    static long lastUpdateAt(Context c){return prefs(c).getLong(LAST_AT,0);}
    /** How the last install attempt went, when it didn't (cancelled, refused), else "". */
    static String lastResult(Context c){return prefs(c).getString(LAST_RESULT,"");}
    static long free(Context c){try{return new StatFs(c.getFilesDir().getAbsolutePath()).getAvailableBytes();}catch(RuntimeException e){return 0;}}
    /**
     * Space an install can really use: what Android lets this app allocate (free space above its low-storage reserve, plus
     * caches it may clear), the measure its own installer applies. Plain free space if that can't be read.
     */
    /** The native libraries Android will unpack from {@code apk} on this bike (UpdateRules.nativeBytes); the guess if it can't be read. */
    static long nativeBytes(File apk){
        LinkedHashMap<String,Long> sizes=new LinkedHashMap<>();
        try(java.util.zip.ZipFile zip=new java.util.zip.ZipFile(apk)){
            java.util.Enumeration<? extends java.util.zip.ZipEntry> all=zip.entries();
            while(all.hasMoreElements()){java.util.zip.ZipEntry e=all.nextElement();if(e.getName().startsWith("lib/"))sizes.put(e.getName(),e.getSize());}
        }catch(IOException|RuntimeException e){Log.w(TAG,"Couldn't list the update's libraries",e);return UpdateRules.nativeGuess(apk.length());}
        return UpdateRules.nativeBytes(sizes,Build.SUPPORTED_ABIS);
    }
    static long room(Context c){
        try{android.os.storage.StorageManager sm=c.getSystemService(android.os.storage.StorageManager.class);return sm.getAllocatableBytes(sm.getUuidForPath(c.getFilesDir()));}
        catch(IOException|RuntimeException e){return free(c);}
    }
    /** Clears the page and thumbnail caches (StorageSheet.clearCaches) from a worker thread, waiting up to 20 s. */
    static void clearCaches(Context c){
        long free=free(c);CountDownLatch done=new CountDownLatch(1);
        new Handler(Looper.getMainLooper()).post(()->StorageSheet.clearCaches(c,(all,thumbnails)->done.countDown()));
        try{if(!done.await(20,TimeUnit.SECONDS))Log.w(TAG,"Clearing caches took longer than 20 s");}catch(InterruptedException e){Thread.currentThread().interrupt();}
        Log.i(TAG,"Cleared caches: "+UpdateRules.mb(Math.max(0,free(c)-free))+" more free");
    }
    static File updatesDir(Context c){File d=new File(c.getFilesDir(),"updates");if(!d.isDirectory() && !d.mkdirs())Log.w(TAG,"No updates folder");return d;}
    static File readyFile(Context c){return new File(updatesDir(c),"incoming.apk");}
    /** "Alex is mid-ride": a ride recording or paused, or one left unfinished before a restart. Main thread. */
    static boolean riding(Context c){RideService r=RideService.running;return r!=null?r.engine.active || r.engine.durationMs>0:RideService.unfinishedCheckpoint(c);}

    /** An update waiting for its Install tap. */
    static final class Ready {
        final String name;final long code;
        Ready(String name,long code){this.name=name;this.code=code;}
    }
    static Ready ready(Context c){
        SharedPreferences p=prefs(c);long code=p.getLong(READY_CODE,0);
        if(code<=0)return null;
        if(!readyFile(c).isFile() && !p.contains(INSTALLING)){p.edit().remove(READY_CODE).remove(READY_NAME).apply();return null;} // an install has it now
        return new Ready(p.getString(READY_NAME,""),code);
    }
    /** "Later" on the Home sheet: it doesn't ask about this update again until the bike next wakes. */
    static void snooze(Context c,long code){prefs(c).edit().putLong(SNOOZED,code).apply();}
    static boolean snoozed(Context c,long code){return prefs(c).getLong(SNOOZED,0)==code;}
    /** The bike woke (WakeWatcher): a snoozed update is offered again. */
    static void woke(Context c){if(prefs(c).contains(SNOOZED))prefs(c).edit().remove(SNOOZED).apply();}
    /** Forget Mac: its key stops working at once. */
    static void forget(Context c){
        prefs(c).edit().remove(KEY).remove(MAC).remove(PAIRED_AT).commit();
        UpdateLink u=running;if(u!=null)synchronized(u.nonces){u.nonces.clear();}
        Log.i(TAG,"Forgot the paired Mac");changed();
    }
    static void installing(Context c,long code){prefs(c).edit().putLong(INSTALLING,code).commit();}
    /** An install that never started (not enough room): the update stays ready for another tap, with why on the Updates sheet. Main thread. */
    static void installHeld(Context c,String why){
        prefs(c).edit().remove(INSTALLING).putString(LAST_RESULT,why).commit();
        Log.i(TAG,"Install held: "+why);changed();
    }
    /** An install ended (UpdateInstall): success, or a failure in words. Either way the APK goes; a failed update is sent again. */
    static void installFinished(Context c,boolean ok,String why){
        SharedPreferences p=prefs(c);SharedPreferences.Editor e=p.edit().remove(INSTALLING);
        if(ok && !p.contains(READY_CODE)){e.apply();return;} // already counted when the new version started (reconcile)
        String name=p.getString(READY_NAME,"");
        if(ok)e.putLong(LAST_AT,System.currentTimeMillis()).putString(LAST_NAME,name).putString(JUST_UPDATED,name).remove(LAST_RESULT);
        else e.putString(LAST_RESULT,why==null?"The install didn’t finish":why);
        e.remove(READY_CODE).remove(READY_NAME).remove(SNOOZED).commit();
        File f=readyFile(c);if(f.exists() && !f.delete())Log.w(TAG,"Couldn't delete "+f);
        Log.i(TAG,ok?"Installed "+name:"Install of "+name+" didn't finish: "+why);
        changed();
    }
    /**
     * At every process start (RideApp): replacing this app ends its process before Android's success can arrive, so a ready
     * update that's now installed counts as done here (its APK is deleted). Stray partial uploads go too.
     */
    static void reconcile(Context c){
        if(!c.getPackageName().equals(android.app.Application.getProcessName()))return; // the engine's helper processes share these files
        try{
            SharedPreferences p=prefs(c);PackageInfo own=own(c);if(own==null)return;
            long code=p.getLong(READY_CODE,0);
            if(code>0 && code<=own.getLongVersionCode()){Log.i(TAG,"The update to "+own.versionName+" is installed");installFinished(c,true,null);}
            else if(p.contains(INSTALLING)){ // the process ended with Android's confirmation unanswered: that session is gone too
                Log.i(TAG,"An install was left unfinished");installFinished(c,false,"The last install didn’t finish. Send the update again from the Mac.");
            }
            File part=new File(new File(c.getFilesDir(),"updates"),"receiving.apk");
            if(part.exists() && (running==null || !running.one.isLocked()))part.delete();
        }catch(RuntimeException e){Log.w(TAG,"Couldn't check the last update",e);}
    }
    /** The version just installed from the Mac, once (the shell says so), else null. */
    static String takeJustUpdated(Context c){
        SharedPreferences p=prefs(c);String name=p.getString(JUST_UPDATED,null);if(name==null)return null;
        p.edit().remove(JUST_UPDATED).apply();return name.isEmpty()?"":name;
    }

    // ---------------------------------------------------------------- pairing (the bike's sheet, main thread)
    static synchronized void openPairing(){pairing.open(SystemClock.elapsedRealtime());}
    static synchronized void closePairing(){pairing.close();}
    static synchronized boolean pairingOpen(){return pairing.isOpen(SystemClock.elapsedRealtime());}
    static synchronized String pairingCode(){return pairing.code(SystemClock.elapsedRealtime());}
    static synchronized long pairingLockLeft(){return pairing.lockLeft(SystemClock.elapsedRealtime());}
    static synchronized long pairingLeft(){return Math.max(0,pairing.expiresAt()-SystemClock.elapsedRealtime());}
    /** "10.0.0.8:47832" while listening on Wi-Fi, else "". */
    static String address(){UpdateLink u=running;Inet4Address a=u==null?null:u.wifiAddress;return a==null || u.wifiServer==null?"":a.getHostAddress()+":"+UpdateRules.PORT;}
    static boolean listening(){UpdateLink u=running;return u!=null && (u.wifiServer!=null || u.loopServer!=null);}

    // ---------------------------------------------------------------- listeners (main thread)
    static void listen(Runnable r){if(!listeners.contains(r))listeners.add(r);}
    static void unlisten(Runnable r){listeners.remove(r);}
    static void changed(){
        if(Looper.myLooper()!=Looper.getMainLooper()){new Handler(Looper.getMainLooper()).post(UpdateLink::changed);return;}
        for(Runnable r:new ArrayList<>(listeners))r.run();
    }
    /** Runs {@code task} on the main thread and waits up to 3 s for its answer. */
    <T> T onMain(Callable<T> task,T fallback){
        FutureTask<T> f=new FutureTask<>(task);main.post(f);
        try{return f.get(3,TimeUnit.SECONDS);}catch(Exception e){f.cancel(false);return fallback;}
    }
}
