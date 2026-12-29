package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.util.*;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/**
 * Updates from the Mac (UpdateLink) without Android, so they're unit-tested: the request's shape, the pairing code, the signed
 * requests and their replay window, and whether an uploaded APK may be offered for install.
 *
 * Mac → bike on port 47832 (bike/tools/bike-link.py). Pairing is the only unsigned request: {@code POST /pair} with
 * {@code {"code":"12345678","name":"Alex’s Mac"}} while Apps → Updates → Pair a Mac shows that code on the
 * bike; it answers {@code {"ok":true,"key":"<64 hex>"}}, a fresh 256-bit key (one Mac at a time: a new pairing replaces it).
 * Every other request is signed and never carries the key: {@code X-Ride-Time} (unix ms), {@code X-Ride-Nonce} (16–64 of
 * [A-Za-z0-9_-]), {@code X-Ride-Body-Sha256} (hex; the empty body's hash for a GET) and {@code X-Ride-Signature} =
 * hex(HMAC-SHA256(key bytes, method + "\n" + target + "\n" + time + "\n" + nonce + "\n" + bodySha256)), where target is the
 * request line's path with its query. A request more than 2 minutes off the bike's clock, a nonce seen in the last 10 minutes,
 * or a wrong signature gets 401; the body's hash is checked after it has streamed to disk.
 *
 * {@code GET /status}, {@code POST /update} (the APK; {@code Expect: 100-continue} lets the Mac hold the body until the head is
 * accepted), {@code POST /engine} (the web engine the APK leaves out, named by the body hash the signature covers; status's
 * "engine" says so: EngineRules), {@code GET /logs?lines=N} (N ≤ 5000) and {@code GET /screen} (PNG). A build's {@link Extras} may add
 * their own. Errors are {@code {"ok":false,"error":"…"}}.
 */
final class UpdateRules {
    private UpdateRules(){}
    static final int PORT=47832,MAX_HEAD=8192,MAX_TARGET=512,MAX_PAIR_BODY=1024,CODE_DIGITS=8;
    static final String SERVICE_TYPE="_rideupdate._tcp",SERVICE_NAME="Ride Together";
    /** The largest APK accepted (the release was 109 MB with the web engine inside, 47 MB since it's sent on its own). */
    static final long MAX_APK=320L*1024*1024;
    static final long CLOCK_SKEW_MS=120_000L,NONCE_WINDOW_MS=10*60_000L;
    /** Nonces remembered at once; past this, signed requests wait (503) rather than forget one still inside its window. */
    static final int MAX_NONCES=4096;
    static final int MAX_LOG_LINES=5000,DEFAULT_LOG_LINES=500;
    /**
     * Room an install needs while the sent APK is saved on the bike. Android 10 copies the APK into its install session (the
     * saved copy then goes), unpacks the native libraries into that session, and only then checks for room for the APK plus the
     * libraries (PackageHelper.calculateInstalledSize counts what is already in the session): the APK once and the libraries
     * twice, plus a little for compiling the code. Measured on the bike: a 111 MB APK with 183 MB
     * of libraries (so 477 MB) failed with 422 MB usable and installed with 532. A failed install deletes the APK, so it has to
     * be sent again: better to say it before.
     */
    static long installRoom(long apkBytes,long nativeBytes){return apkBytes+2*nativeBytes+INSTALL_SLACK;}
    static final long INSTALL_SLACK=16L*1024*1024;
    /** Before an upload only its size is known, so its libraries are guessed from Ride Together's own (about 1.66× the APK). */
    static final double NATIVE_GUESS=1.7;
    static long nativeGuess(long apkBytes){return (long)Math.ceil(Math.max(0,apkBytes)*NATIVE_GUESS);}
    /**
     * The native libraries Android will unpack from an APK: the uncompressed sizes of lib/<abi>/*.so for the first of the device's
     * ABIs the APK has any for, as PackageManager chooses. {@code sizes} maps every zip entry's name to its uncompressed size.
     */
    static long nativeBytes(Map<String,Long> sizes,String[] abis){
        for(String abi:abis){
            String dir="lib/"+abi+"/";long sum=0;boolean any=false;
            for(Map.Entry<String,Long> e:sizes.entrySet()){
                String n=e.getKey();
                if(n.startsWith(dir) && n.endsWith(".so") && n.indexOf('/',dir.length())<0){any=true;sum+=Math.max(0,e.getValue());}
            }
            if(any)return sum;
        }
        return 0;
    }
    static final String EMPTY_SHA256="e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";

    // ---------------------------------------------------------------- the request
    /** The request line and its headers (names lowercased). */
    static final class Request {
        final String method,target,path,query;final long length;private final Map<String,String> headers;
        Request(String method,String target,Map<String,String> headers,long length){
            this.method=method;this.target=target;this.headers=headers;this.length=length;
            int q=target.indexOf('?');path=q<0?target:target.substring(0,q);query=q<0?"":target.substring(q+1);
        }
        String header(String name){return headers.get(name.toLowerCase(Locale.ROOT));}
        boolean expectsContinue(){String e=header("expect");return e!=null && e.equalsIgnoreCase("100-continue");}
    }
    /**
     * Parses "GET /status HTTP/1.1" and its headers (CRLF or LF). Length is -1 without Content-Length. Chunked bodies, a
     * repeated signature header, and targets that aren't plain printable ASCII starting with "/" are refused.
     */
    static Request request(String text){
        if(text==null)throw new IllegalArgumentException("no request");
        String[] lines=text.split("\r?\n");if(lines.length==0)throw new IllegalArgumentException("no request line");
        String[] first=lines[0].trim().split(" ");
        if(first.length!=3 || !first[2].startsWith("HTTP/1."))throw new IllegalArgumentException("bad request line");
        String method=first[0],target=first[1];
        if(!method.matches("[A-Z]{1,10}"))throw new IllegalArgumentException("bad method");
        if(!target.startsWith("/") || target.length()>MAX_TARGET || !target.matches("[\\x21-\\x7e]+"))throw new IllegalArgumentException("bad path");
        HashMap<String,String> headers=new HashMap<>();long length=-1;
        for(int i=1;i<lines.length;i++){
            String l=lines[i];int colon=l.indexOf(':');if(colon<=0)continue;
            String name=l.substring(0,colon).trim().toLowerCase(Locale.ROOT),value=l.substring(colon+1).trim();
            if(name.equals("transfer-encoding"))throw new IllegalArgumentException("chunked bodies aren't accepted");
            if(name.equals("content-length")){
                try{long n=Long.parseLong(value);if(n<0 || (length>=0 && n!=length))throw new IllegalArgumentException("bad length");length=n;}
                catch(NumberFormatException e){throw new IllegalArgumentException("bad length");}
                continue;
            }
            if(name.startsWith("x-ride-") && headers.containsKey(name))throw new IllegalArgumentException("repeated "+name);
            headers.put(name,value);
        }
        return new Request(method,target,headers,length);
    }
    /** {@code lines=N} from a /logs query: 500 when absent, at most 5000, -1 when it isn't a whole number from 1. */
    static int logLines(String query){
        if(query==null || query.isEmpty())return DEFAULT_LOG_LINES;
        for(String part:query.split("&")){
            if(!part.startsWith("lines="))continue;
            String v=part.substring(6);if(!v.matches("[0-9]{1,9}"))return -1;
            int n=Integer.parseInt(v);return n<1?-1:Math.min(MAX_LOG_LINES,n);
        }
        return DEFAULT_LOG_LINES;
    }

    // ---------------------------------------------------------------- signed requests
    static String canonical(String method,String target,String time,String nonce,String bodySha256){
        return method+"\n"+target+"\n"+time+"\n"+nonce+"\n"+bodySha256;
    }
    /** hex(HMAC-SHA256(key, text)). */
    static String sign(byte[] key,String text){
        try{Mac mac=Mac.getInstance("HmacSHA256");mac.init(new SecretKeySpec(key,"HmacSHA256"));return hex(mac.doFinal(text.getBytes(StandardCharsets.UTF_8)));}
        catch(GeneralSecurityException e){throw new IllegalStateException("no HMAC-SHA256",e);}
    }
    /** Nonces seen in the last 10 minutes (a monotonic clock), oldest first. Not thread-safe: the listener holds its lock. */
    static final class Nonces {
        /** Each remembered nonce: when it arrived (monotonic) and the time the Mac signed into it. */
        private final LinkedHashMap<String,long[]> seen=new LinkedHashMap<>();
        /**
         * The latest signed time among nonces already forgotten. A request signed at or before it could replay one of them, so
         * it's refused: replay protection then holds even if the bike's wall clock is set back after the window has passed.
         */
        private long forgottenUpTo=Long.MIN_VALUE;
        boolean seen(String nonce,long now){prune(now);return seen.containsKey(nonce);}
        boolean full(long now){prune(now);return seen.size()>=MAX_NONCES;}
        void remember(String nonce,long now){remember(nonce,now,Long.MIN_VALUE);}
        void remember(String nonce,long now,long signedAt){prune(now);seen.put(nonce,new long[]{now,signedAt});}
        /** True when a request signed at {@code signedAt} is no newer than a nonce this store has already forgotten. */
        boolean stale(long signedAt,long now){prune(now);return signedAt<=forgottenUpTo;}
        void clear(){seen.clear();}
        int size(){return seen.size();}
        private void prune(long now){
            Iterator<Map.Entry<String,long[]>> it=seen.entrySet().iterator();
            while(it.hasNext()){
                long[] entry=it.next().getValue();
                if(now-entry[0]<NONCE_WINDOW_MS)break;
                forgottenUpTo=Math.max(forgottenUpTo,entry[1]);it.remove();
            }
        }
    }
    /** What a check answers: 200 when the request may go on, otherwise its status and why. */
    static final class Verdict {
        final int status;final String why;
        Verdict(int status,String why){this.status=status;this.why=why;}
        boolean ok(){return status==200;}
    }
    static final Verdict OK=new Verdict(200,"ok");
    /**
     * Checks a signed request's head against the paired key: well-formed headers, the time within 2 minutes of {@code wallNow},
     * the signature (constant time), then a nonce not seen in the last 10 minutes ({@code monoNow}), which is then remembered.
     * Only a correctly signed request is remembered, so noise can't fill the nonce list.
     */
    static Verdict authenticate(String keyHex,Request r,long wallNow,long monoNow,Nonces nonces){
        if(!wellFormedKey(keyHex))return new Verdict(401,"This bike isn’t paired with a Mac. Pair from Apps → Updates.");
        String time=r.header("x-ride-time"),nonce=r.header("x-ride-nonce"),body=r.header("x-ride-body-sha256"),sig=r.header("x-ride-signature");
        if(time==null || nonce==null || body==null || sig==null)return new Verdict(401,"unsigned request");
        body=body.toLowerCase(Locale.ROOT);sig=sig.toLowerCase(Locale.ROOT);
        if(!time.matches("[0-9]{1,15}") || !nonce.matches("[A-Za-z0-9_-]{16,64}") || !body.matches("[0-9a-f]{64}") || !sig.matches("[0-9a-f]{64}"))
            return new Verdict(401,"malformed signature headers");
        long skew=Long.parseLong(time)-wallNow;
        if(Math.abs(skew)>CLOCK_SKEW_MS)return new Verdict(401,"the Mac’s clock and the bike’s differ by "+Math.abs(skew)/1000+" s (2 minutes at most)");
        String expected=sign(unhex(keyHex),canonical(r.method,r.target,time,nonce,body));
        if(!MessageDigest.isEqual(expected.getBytes(StandardCharsets.US_ASCII),sig.getBytes(StandardCharsets.US_ASCII)))
            return new Verdict(401,"wrong signature: this Mac isn’t the one paired with the bike (pair again)");
        long signedAt=Long.parseLong(time);
        if(nonces.seen(nonce,monoNow) || nonces.stale(signedAt,monoNow))return new Verdict(401,"replayed request");
        if(nonces.full(monoNow))return new Verdict(503,"too many requests lately; try again in a few minutes");
        nonces.remember(nonce,monoNow,signedAt);
        return OK;
    }
    /** The streamed body matches the hash the signature covered. */
    static boolean bodyMatches(Request r,String actualSha256){
        String claimed=r.header("x-ride-body-sha256");
        return claimed!=null && actualSha256!=null && MessageDigest.isEqual(claimed.toLowerCase(Locale.ROOT).getBytes(StandardCharsets.US_ASCII),actualSha256.getBytes(StandardCharsets.US_ASCII));
    }

    // ---------------------------------------------------------------- pairing a Mac
    /**
     * The "Pair a Mac" code: 8 random digits (the caller passes a SecureRandom), shown while the bike's pairing sheet is open,
     * good for five minutes and once. Every 3 wrong codes lock pairing for twice as long as the last time (30 s, 1 min … at
     * most an hour; PhonePairing's ladder) and retire the code; the next one appears when the lockout ends. A day without a
     * wrong code, or a pairing, forgives earlier lockouts. Times are a monotonic clock in ms.
     */
    static final class Pairing {
        static final long CODE_MS=5*60_000L;
        static final int BATCH=3;
        enum Result {MATCH,WRONG,LOCKED,CLOSED}
        static final class Attempt {
            final Result result;final long waitMs;
            Attempt(Result result,long waitMs){this.result=result;this.waitMs=waitMs;}
        }
        private final Random random;
        private final PhonePairing.Strikes strikes=new PhonePairing.Strikes(BATCH);
        private boolean open;private String code;private long expiresAt;

        Pairing(Random random){this.random=random;}
        /** The pairing sheet opened: a fresh code for five minutes (it shows once any lockout has passed). */
        void open(long now){open=true;rotate(now+strikes.lockLeft(now));}
        /** The sheet closed, the code ran out, or a Mac paired: no code works until the sheet opens again. */
        void close(){open=false;code=null;}
        boolean isOpen(long now){if(open && now>=expiresAt)close();return open;}
        /** The code to show, or null: no sheet, or locked out for {@link #lockLeft}. */
        String code(long now){return isOpen(now) && strikes.lockLeft(now)==0?code:null;}
        long expiresAt(){return expiresAt;}
        long lockLeft(long now){return strikes.lockLeft(now);}
        private void rotate(long from){
            String next;do next=String.format(Locale.US,"%0"+CODE_DIGITS+"d",random.nextInt(100_000_000));while(next.equals(code));
            code=next;expiresAt=from+CODE_MS;
        }
        /** A Mac offered {@code supplied}. MATCH closes pairing (single use); the caller then makes the key. */
        Attempt attempt(String supplied,long now){
            if(!isOpen(now))return new Attempt(Result.CLOSED,0);
            long wait=strikes.lockLeft(now);if(wait>0)return new Attempt(Result.LOCKED,wait);
            if(supplied!=null && supplied.length()==CODE_DIGITS &&
                MessageDigest.isEqual(code.getBytes(StandardCharsets.US_ASCII),supplied.getBytes(StandardCharsets.UTF_8))){
                close();strikes.forgive();return new Attempt(Result.MATCH,0);
            }
            if(strikes.miss(now))rotate(now+strikes.lockLeft(now)); // a lockout retires the code being guessed
            return new Attempt(Result.WRONG,strikes.lockLeft(now));
        }
    }
    /** "1234 5678": the code as the bike shows it. */
    static String spaced(String code){return code==null || code.length()!=CODE_DIGITS?"":code.substring(0,4)+" "+code.substring(4);}

    // ---------------------------------------------------------------- may this APK be offered?
    /** What PackageManager read from an uploaded APK. Signers are SHA-256 hex of each signing certificate. */
    static final class Apk {
        final String packageName,versionName;final long versionCode;final Set<String> signers;
        Apk(String packageName,long versionCode,String versionName,Collection<String> signers){
            this.packageName=packageName;this.versionCode=versionCode;this.versionName=versionName==null?"":versionName;
            this.signers=new TreeSet<>();if(signers!=null)for(String s:signers)if(s!=null)this.signers.add(s.toLowerCase(Locale.ROOT));
        }
    }
    /**
     * An upload is offered for install only if it's this app (same package), newer (a strictly greater versionCode), signed by
     * the same certificates as the running app, and the bike keeps at least 1.5× its size free after saving it. Otherwise a
     * 4xx/507 status with the reason, which the Mac prints.
     */
    static Verdict judge(String ownPackage,long ownCode,String ownName,Collection<String> ownSigners,Apk apk,long apkBytes,long nativeBytes,long freeAfter){
        if(apk==null || apk.packageName==null)return new Verdict(422,"that file isn’t an Android app the bike can read");
        if(!apk.packageName.equals(ownPackage))return new Verdict(422,"wrong app: it’s "+apk.packageName+", and this bike runs "+ownPackage);
        Set<String> own=new Apk(ownPackage,ownCode,ownName,ownSigners).signers;
        if(apk.signers.isEmpty())return new Verdict(422,"the APK isn’t signed");
        if(own.isEmpty() || !own.equals(apk.signers))return new Verdict(422,"signed with a different key than the installed app (a debug build for a release, or the other way round?)");
        if(apk.versionCode<=ownCode)return new Verdict(409,"not newer: version code "+apk.versionCode+(apk.versionName.isEmpty()?"":" ("+apk.versionName+")")+", and the bike already runs "+ownCode+(ownName==null || ownName.isEmpty()?"":" ("+ownName+")"));
        if(!roomFor(apkBytes,nativeBytes,freeAfter))return new Verdict(507,shortOfRoom(installRoom(apkBytes,nativeBytes),freeAfter));
        return OK;
    }
    /** {@link #installRoom} is left once the APK is saved. Before an upload, pass the space usable now minus its size. */
    static boolean roomFor(long apkBytes,long nativeBytes,long freeAfterSaving){return apkBytes>0 && nativeBytes>=0 && freeAfterSaving>=installRoom(apkBytes,nativeBytes);}
    /** Why an update can't install yet, with how much to free (the Mac and the bike's Apps sheet both show it). */
    static String shortOfRoom(long need,long have){return shortOfRoom(need,have,"then send it again");}
    static String shortOfRoom(long need,long have,String then){
        String tip=BuildFlags.EXTRAS.roomTip();
        return "Not enough space to install it: Android needs "+mb(need)+" free and the bike has "+mb(have)+". Free about "+(long)Math.ceil(Math.max(0,need-have)/(1024.0*1024))+" MB more"+(tip.isEmpty()?"":" ("+tip+", which an update can’t resume anyway)")+", "+then;
    }
    static String mb(long bytes){return String.format(Locale.US,"%.0f MB",Math.max(0,bytes)/(1024.0*1024));}

    // ---------------------------------------------------------------- answers
    static String reason(int status){
        switch(status){
            case 100:return "Continue";case 200:return "OK";case 400:return "Bad Request";case 401:return "Unauthorized";case 403:return "Forbidden";
            case 404:return "Not Found";case 405:return "Method Not Allowed";case 408:return "Request Timeout";case 409:return "Conflict";
            case 411:return "Length Required";case 413:return "Payload Too Large";case 422:return "Unprocessable Content";case 429:return "Too Many Requests";
            case 431:return "Request Header Fields Too Large";case 500:return "Internal Server Error";case 503:return "Service Unavailable";
            case 507:return "Insufficient Storage";default:return "Error";
        }
    }
    static final byte[] CONTINUE="HTTP/1.1 100 Continue\r\n\r\n".getBytes(StandardCharsets.US_ASCII);
    /** A response head that closes the connection after {@code length} bytes of {@code type}. */
    static byte[] head(int status,String type,long length){
        return ("HTTP/1.1 "+status+" "+reason(status)+"\r\nContent-Type: "+type+"\r\nContent-Length: "+length
            +"\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n").getBytes(StandardCharsets.US_ASCII);
    }
    /** A complete JSON answer. */
    static byte[] json(int status,Map<String,Object> body){
        byte[] b=(Json.stringify(body)+"\n").getBytes(StandardCharsets.UTF_8),h=head(status,"application/json; charset=utf-8",b.length);
        byte[] out=new byte[h.length+b.length];System.arraycopy(h,0,out,0,h.length);System.arraycopy(b,0,out,h.length,b.length);return out;
    }
    static byte[] error(int status,String why){
        LinkedHashMap<String,Object> m=new LinkedHashMap<>();m.put("ok",false);m.put("error",why==null?reason(status):why);return json(status,m);
    }
    /** GET /status. */
    static Map<String,Object> status(String versionName,long versionCode,String rider,boolean riding,long freeBytes,String updateReady,long lastUpdateAt,String mac){
        LinkedHashMap<String,Object> m=new LinkedHashMap<>();
        m.put("ok",true);m.put("versionName",versionName);m.put("versionCode",versionCode);m.put("rider",rider);m.put("riding",riding);
        m.put("freeBytes",freeBytes);m.put("updateReady",updateReady);m.put("lastUpdateAt",lastUpdateAt>0?lastUpdateAt:null);m.put("pairedMac",mac);
        return m;
    }

    // ---------------------------------------------------------------- keys and hex
    /** A paired key looks right: 64 lowercase hex characters (32 random bytes). */
    static boolean wellFormedKey(String k){return k!=null && k.matches("[0-9a-f]{64}");}
    static String hex(byte[] bytes){return NetRules.hex(bytes);}
    static byte[] unhex(String s){
        if(s==null || s.length()%2!=0)throw new IllegalArgumentException("odd hex");
        byte[] out=new byte[s.length()/2];
        for(int i=0;i<out.length;i++){int hi=Character.digit(s.charAt(2*i),16),lo=Character.digit(s.charAt(2*i+1),16);if(hi<0 || lo<0)throw new IllegalArgumentException("not hex");out[i]=(byte)((hi<<4)|lo);}
        return out;
    }
    static String sha256(byte[] data){
        try{return hex(MessageDigest.getInstance("SHA-256").digest(data));}catch(GeneralSecurityException e){throw new IllegalStateException(e);}
    }
}
