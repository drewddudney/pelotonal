package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;

/**
 * The rules for pairing a new phone controller, free of Android so they're unit-tested on the JVM (RideKartHost does the
 * sockets, preferences and sheets). A pairing needs three things: the bike's current 6-digit code, the right phone on the
 * home Wi-Fi, and someone at the bike tapping Pair.
 *
 * The code is random (the caller passes a SecureRandom), lasts five minutes and is used once: a right guess retires it while
 * the bike asks for approval, so a second phone needs the next code. Wrong codes count per source address and across all
 * sources; every full batch locks pairing for twice as long as the last (30 s, 1 min, 2 min … capped at an hour) and retires
 * the code being guessed. A day without a wrong code, or an approved pairing, forgives earlier lockouts. Paired phones are
 * never locked out: their tokens skip all of this.
 *
 * Times are a monotonic clock in ms (SystemClock.elapsedRealtime on the bike), except PairedPhones' wall-clock dates.
 */
final class PhonePairing {
    static final int DIGITS=6;
    static final long CODE_LIFETIME_MS=5*60_000L;
    /** How long a right code waits for someone at the bike to answer. */
    static final long APPROVAL_MS=60_000L;
    /** Wrong codes in one batch: from one address, and from everyone together. */
    static final int SOURCE_BATCH=5,GLOBAL_BATCH=10;
    static final long FIRST_LOCK_MS=30_000L,MAX_LOCK_MS=60*60_000L;
    /** Earlier lockouts are forgiven after this long without a wrong code. */
    static final long FORGIVE_MS=24*60*60_000L;
    /** Addresses remembered for lockouts (the oldest is dropped; the global count still holds). */
    static final int MAX_SOURCES=64;

    enum Result {MATCH, WRONG, LOCKED, BUSY}
    static final class Verdict {
        final Result result;
        /** LOCKED, or WRONG that started a lockout: how long until this phone may try again. */
        final long waitMs;
        /** MATCH: the request now waiting for the bike's answer. */
        final Pending pending;
        Verdict(Result result,long waitMs,Pending pending){this.result=result;this.waitMs=waitMs;this.pending=pending;}
    }
    /** A phone that gave the right code, waiting for Pair or Don't pair on the bike. */
    static final class Pending {
        final String id,label,source;final long expiresAt;
        Pending(String id,String label,String source,long expiresAt){this.id=id;this.label=label;this.source=source;this.expiresAt=expiresAt;}
    }

    private final Random random;
    private String code="";
    private long codeExpiresAt;
    private final Strikes global=new Strikes(GLOBAL_BATCH);
    private final LinkedHashMap<String,Strikes> sources=new LinkedHashMap<String,Strikes>(16,.75f,true){
        @Override protected boolean removeEldestEntry(Map.Entry<String,Strikes> eldest){return size()>MAX_SOURCES;}
    };
    private Pending pending;

    PhonePairing(Random random,long now){this.random=random;rotate(now);}

    /** The code to show now (a fresh one once the last has had its five minutes). */
    String code(long now){if(now>=codeExpiresAt)rotate(now);return code;}
    long codeExpiresAt(long now){code(now);return codeExpiresAt;}
    /** Retires the current code for a new one that differs from it. */
    void rotate(long now){
        String next;do next=String.format(Locale.US,"%0"+DIGITS+"d",random.nextInt(1_000_000));while(next.equals(code));
        code=next;codeExpiresAt=now+CODE_LIFETIME_MS;
    }

    /** A phone at {@code source} offered {@code supplied}. Only MATCH may lead to a token, and only once the bike approves. */
    Verdict attempt(String source,String supplied,String label,long now){
        String from=source==null?"":source;
        long wait=waitFor(from,now);
        if(wait>0)return new Verdict(Result.LOCKED,wait,null);
        if(pending(now)!=null)return new Verdict(Result.BUSY,0,null);
        String current=code(now);
        if(supplied!=null && supplied.length()==DIGITS &&
            MessageDigest.isEqual(current.getBytes(StandardCharsets.US_ASCII),supplied.getBytes(StandardCharsets.UTF_8))){
            rotate(now); // single use: the next phone needs the next code
            pending=new Pending(randomId(),label==null?"an iPhone":label,from,now+APPROVAL_MS);
            return new Verdict(Result.MATCH,0,pending);
        }
        boolean lockedHere=strikes(from).miss(now),lockedAll=global.miss(now);
        if(lockedHere || lockedAll)rotate(now);
        return new Verdict(Result.WRONG,waitFor(from,now),null);
    }
    /** How long {@code source} must wait before trying a code: the longer of its own lockout and everyone's. */
    long waitFor(String source,long now){Strikes s=sources.get(source==null?"":source);return Math.max(global.lockLeft(now),s==null?0:s.lockLeft(now));}
    /** Everyone's lockout (shown on the bike's pairing sheet). */
    long globalWait(long now){return global.lockLeft(now);}

    /** The request waiting for an answer, if it hasn't run out. */
    Pending pending(long now){return pending!=null && now<pending.expiresAt?pending:null;}
    /** The request whose minute ran out (it's cleared), or null. */
    Pending expire(long now){if(pending==null || now<pending.expiresAt)return null;Pending p=pending;pending=null;return p;}
    /**
     * Someone at the bike tapped Pair: the request ends and its address (and everyone's count) starts clean. Null when it's
     * not the request waiting, or its minute is up (then {@link #expire} still reports it).
     */
    Pending approve(String id,long now){
        Pending p=pending(now);if(p==null || !p.id.equals(id))return null;
        pending=null;sources.remove(p.source);global.forgive();return p;
    }
    /** Don't pair, or the phone left: the request ends with no token. */
    Pending decline(String id){return take(id);}
    private Pending take(String id){if(pending==null || id==null || !pending.id.equals(id))return null;Pending p=pending;pending=null;return p;}

    private Strikes strikes(String source){Strikes s=sources.get(source);if(s==null){s=new Strikes(SOURCE_BATCH);sources.put(source,s);}return s;}
    private String randomId(){byte[] b=new byte[8];random.nextBytes(b);return NetRules.hex(b);}

    /** Lockout length after {@code lockouts} earlier ones: 30 s doubling, at most an hour. */
    static long lockMs(int lockouts){long ms=FIRST_LOCK_MS;for(int i=0;i<lockouts && ms<MAX_LOCK_MS;i++)ms*=2;return Math.min(ms,MAX_LOCK_MS);}

    /** Wrong codes from one place (or everywhere). */
    static final class Strikes {
        final int batch;int misses,lockouts;long lockedUntil=Long.MIN_VALUE,lastMiss=Long.MIN_VALUE;
        Strikes(int batch){this.batch=batch;}
        /** Counts a wrong code; true when it completes a batch and starts a lockout. */
        boolean miss(long now){
            if(lastMiss!=Long.MIN_VALUE && now-lastMiss>=FORGIVE_MS){misses=0;lockouts=0;}
            lastMiss=now;
            if(++misses<batch)return false;
            misses=0;lockedUntil=now+lockMs(lockouts);lockouts++;return true;
        }
        long lockLeft(long now){return lockedUntil!=Long.MIN_VALUE && lockedUntil>now?lockedUntil-now:0;}
        void forgive(){misses=0;lockouts=0;lockedUntil=Long.MIN_VALUE;lastMiss=Long.MIN_VALUE;}
    }

    /** "30 seconds", "2 minutes", "1 hour": a wait rounded up, for the phone and the bike. */
    static String waitWords(long ms){
        long s=Math.max(1,(ms+999)/1000);if(s<60)return s+(s==1?" second":" seconds");
        long m=(s+59)/60;if(m>=60)return "1 hour";return m+(m==1?" minute":" minutes");
    }
    static String lockedText(long ms){return "Too many wrong codes. Try again in "+waitWords(ms)+", with the new code on the bike.";}

    /** What to call a phone on the bike: its device name, else its owner's ("Alex’s iPhone"), else "an iPhone". */
    static String label(String deviceName,String name){
        String device=clean(deviceName),owner=clean(name);
        if(!device.isEmpty() && !generic(device))return device;
        if(!owner.isEmpty() && !generic(owner))return owner;
        return "an iPhone";
    }
    private static boolean generic(String name){String n=name.toLowerCase(Locale.ROOT);return n.equals("iphone")||n.equals("ipad")||n.equals("ipod")||n.equals("an iphone");}
    private static final int LONGEST=40;
    /** Printable text on one line: names come from the phone and appear on the bike's screen. One over 40 characters ends at a whole word. */
    static String clean(String text){
        if(text==null)return "";
        StringBuilder b=new StringBuilder();
        for(int i=0;i<text.length() && b.length()<=LONGEST;){
            int c=text.codePointAt(i);i+=Character.charCount(c);
            if(Character.isISOControl(c) || Character.getType(c)==Character.FORMAT || Character.getType(c)==Character.LINE_SEPARATOR || Character.getType(c)==Character.PARAGRAPH_SEPARATOR)c=' ';
            if(Character.isWhitespace(c) || Character.isSpaceChar(c)){if(b.length()>0 && b.charAt(b.length()-1)!=' ')b.append(' ');continue;}
            b.appendCodePoint(c);
        }
        String all=b.toString().trim();if(all.length()<=LONGEST)return all;
        int space=all.lastIndexOf(' ',LONGEST);if(space>=LONGEST/2)return all.substring(0,space);
        return all.substring(0,Character.isLowSurrogate(all.charAt(LONGEST))?LONGEST-1:LONGEST); // one very long word
    }

    /**
     * The phones that hold a token, for "Paired phones" on the bike. The set of token hashes (preference
     * ridekart-phone-hashes, as before) decides who's paired; this adds each one's name and pairing date (preference
     * ridekart-phones). Phones paired before names were kept show up as "iPhone" (renamed on their next hello), "paired earlier".
     */
    static final class PairedPhones {
        static final int MAX=8;
        static final class Phone {
            final String hash;String name;long pairedAt;
            Phone(String hash,String name,long pairedAt){this.hash=hash;this.name=name;this.pairedAt=pairedAt;}
        }
        private final LinkedHashMap<String,Phone> phones=new LinkedHashMap<>();

        PairedPhones(Set<String> hashes,String records){
            Map<String,Phone> known=new HashMap<>();
            try{
                Object root=records==null || records.isEmpty()?null:Json.parse(records);
                Object list=root instanceof Map?((Map<?,?>)root).get("phones"):null;
                if(list instanceof List)for(Object o:(List<?>)list){
                    if(!(o instanceof Map))continue;Map<?,?> m=(Map<?,?>)o;
                    Object hash=m.get("hash"),name=m.get("name");Long at=Json.whole(m.get("paired_at"));
                    if(hash instanceof String)known.put((String)hash,new Phone((String)hash,name instanceof String?clean((String)name):"",at==null?0:Math.max(0,at)));
                }
            }catch(RuntimeException unreadable){/* names are a nicety; the hashes alone still pair */}
            if(hashes!=null)for(String hash:new TreeSet<>(hashes)){Phone p=known.get(hash);phones.put(hash,p!=null?p:new Phone(hash,"",0));}
        }
        Set<String> hashes(){return new HashSet<>(phones.keySet());}
        boolean contains(String hash){return phones.containsKey(hash);}
        /** Newest first; those from before dates were kept last. */
        List<Phone> list(){
            ArrayList<Phone> out=new ArrayList<>(phones.values());
            out.sort((a,b)->a.pairedAt!=b.pairedAt?Long.compare(b.pairedAt,a.pairedAt):a.hash.compareTo(b.hash));
            return out;
        }
        static String name(Phone p){return p.name.isEmpty() || p.name.equals("an iPhone")?"iPhone":p.name;}
        /** Adds a newly approved phone; returns the hashes pushed out to keep at most MAX (the oldest). */
        List<String> add(String hash,String name,long pairedAt){
            phones.put(hash,new Phone(hash,clean(name),pairedAt));
            ArrayList<String> evicted=new ArrayList<>();
            while(phones.size()>MAX){
                Phone oldest=null;for(Phone p:phones.values())if(!p.hash.equals(hash) && (oldest==null || p.pairedAt<oldest.pairedAt))oldest=p;
                if(oldest==null)break;phones.remove(oldest.hash);evicted.add(oldest.hash);
            }
            return evicted;
        }
        /** A paired phone said hello: keep its name current. True when something changed. */
        boolean named(String hash,String name){
            Phone p=phones.get(hash);String n=clean(name);if(p==null || n.isEmpty() || n.equals(p.name))return false;
            p.name=n;return true;
        }
        boolean remove(String hash){return phones.remove(hash)!=null;}
        void clear(){phones.clear();}
        String json(){
            ArrayList<Object> list=new ArrayList<>();
            for(Phone p:phones.values()){LinkedHashMap<String,Object> m=new LinkedHashMap<>();m.put("hash",p.hash);m.put("name",p.name);m.put("paired_at",p.pairedAt);list.add(m);}
            LinkedHashMap<String,Object> root=new LinkedHashMap<>();root.put("v",1L);root.put("phones",list);return Json.stringify(root);
        }
    }
}
