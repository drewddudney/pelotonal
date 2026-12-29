package app.homegym.bike;

import java.util.*;

/**
 * The web engine kept outside the APK, without Android, so it's unit-tested: what an APK says it needs (assets/engine.json),
 * when a stored engine counts as checked, what goes at startup, whether an engine sent from the Mac may be stored, and the room a
 * push from the Mac needs.
 *
 * Why: Android 10 needs room for an update's APK once and its native libraries twice (UpdateRules.installRoom), and GeckoView's
 * libxul.so is most of both, so a full APK needs more than the bike has to spare. An APK for the bike can leave libxul.so out and
 * carry assets/engine.json
 * ({@code {"sha256","bytes","versionCode","versionName"}}). The Mac sends that engine once ({@code POST /engine}, bike-link.py push
 * or engine), and it stays in files/engine/<sha256>/libxul.so beside a "verified" marker written once the upload's hash checked
 * out, so it's never hashed again at start (GeckoEngine). An update now needs about 170 MB, and the engine goes again only when
 * GeckoView itself changes: the Mac may send a newer version's engine ahead of that version's APK, and the bike keeps it.
 */
final class EngineRules {
    private EngineRules(){}
    static final String ASSET="engine.json",DIR="engine",LIB="libxul.so",PART="libxul.so.part",MARKER="verified";
    /** The largest engine accepted (GeckoView 158's libxul.so is 147 MB). */
    static final long MAX_ENGINE=512L*1024*1024;
    /** Room left over once an engine is saved, so the bike is never filled to the last megabyte (as UpdateRules.GAME_SPARE). */
    static final long SPARE=64L*1024*1024;

    /** An engine's name: its SHA-256, 64 lowercase hex characters. */
    static boolean sha(String s){return s!=null && s.length()==64 && s.matches("[0-9a-f]{64}");}

    /** What an APK needs: its assets/engine.json. */
    static final class Need {
        final String sha256,versionName;final long bytes,versionCode;
        Need(String sha256,long bytes,long versionCode,String versionName){
            this.sha256=sha256;this.bytes=bytes;this.versionCode=versionCode;this.versionName=versionName==null?"":versionName;
        }
    }
    /** engine.json's contents, or null when it doesn't name an engine (a SHA-256 and a size from 1 byte to MAX_ENGINE). */
    static Need need(String json){
        Object parsed;
        try{parsed=Json.parse(json);}catch(IllegalArgumentException e){return null;}
        if(!(parsed instanceof Map))return null;
        Map<?,?> m=(Map<?,?>)parsed;
        Object sha=m.get("sha256"),name=m.get("versionName");Long bytes=Json.whole(m.get("bytes")),code=Json.whole(m.get("versionCode"));
        if(!(sha instanceof String) || !sha((String)sha) || bytes==null || bytes<=0 || bytes>MAX_ENGINE)return null;
        return new Need((String)sha,bytes,code==null?0:code,name instanceof String?(String)name:"");
    }

    // ---------------------------------------------------------------- checked once, trusted after
    /** The marker's text: the engine's hash and size, written once its upload hashed right. */
    static String marker(String sha,long bytes){return sha+" "+bytes+"\n";}
    /** The size a marker vouches for, if it names {@code sha}; -1 when it doesn't (missing, damaged, another engine's). */
    static long marked(String sha,String markerText){
        if(!sha(sha) || markerText==null)return -1;
        String[] parts=markerText.trim().split(" ");
        if(parts.length!=2 || !parts[0].equals(sha) || !parts[1].matches("[0-9]{1,12}"))return -1;
        long bytes=Long.parseLong(parts[1]);return bytes>0?bytes:-1;
    }
    /**
     * A stored engine may load: its marker names it, at the size {@code bytes} (what the APK expects; -1 takes the marker's
     * word, for an engine sent ahead), and the file is still that size. The hash isn't read again: it was checked as it arrived.
     */
    static boolean verified(String sha,long bytes,String markerText,long fileBytes){
        long marked=marked(sha,markerText);
        return marked>0 && (bytes<0 || marked==bytes) && fileBytes==marked;
    }

    // ---------------------------------------------------------------- what stays
    /** One folder of files/engine at startup: its name, whether its engine is checked, and when its marker was written (ms, 0 without one). */
    static final class Stored {
        final String name;final boolean verified;final long receivedAt;
        Stored(String name,boolean verified,long receivedAt){this.name=name;this.verified=verified;this.receivedAt=receivedAt;}
    }
    /**
     * What startup removes from files/engine: everything but the engine this version needs ({@code expected}; null when its
     * engine is inside the APK) and the newest checked engine received since this version was installed ({@code installedAt}),
     * which is waiting for a newer version sent ahead of it. An older version's engine, half-received ones and stray files go.
     */
    static List<String> prune(Collection<Stored> stored,String expected,long installedAt){
        String waiting=null;long newest=Long.MIN_VALUE;
        for(Stored s:stored)
            if(!s.name.equals(expected) && sha(s.name) && s.verified && s.receivedAt>installedAt && s.receivedAt>newest){waiting=s.name;newest=s.receivedAt;}
        ArrayList<String> out=new ArrayList<>();
        for(Stored s:stored)if(!s.name.equals(expected) && !s.name.equals(waiting))out.add(s.name);
        return out;
    }

    // ---------------------------------------------------------------- an engine from the Mac
    /** True when the engine the Mac offers is already here and checked: the bike answers at once and the file isn't sent. */
    static boolean have(String sha,Collection<String> verified){return sha(sha) && verified!=null && verified.contains(sha);}
    /**
     * Folders removed before {@code incoming} is stored: its own leftovers (a half-received or unchecked copy) and, when it isn't
     * the engine this version needs, any other engine sent ahead (one waits at a time). The engine in use always stays.
     */
    static List<String> replaced(String incoming,String expected,Collection<String> stored){
        ArrayList<String> out=new ArrayList<>();
        for(String name:stored){
            if(name.equals(expected) && !name.equals(incoming))continue;
            if(name.equals(incoming) || !incoming.equals(expected))out.add(name);
        }
        return out;
    }
    /**
     * Whether an engine the Mac declares (by the hash its signature covers, and its length) may be stored: a hash, a sensible
     * size, and room for it with SPARE to spare. {@code room} is what Android lets the app use now; {@code freed} what storing it
     * removes first (replaced).
     */
    static UpdateRules.Verdict accept(String sha,long bytes,long room,long freed){
        if(!sha(sha))return new UpdateRules.Verdict(400,"an engine is named by its SHA-256 (64 lowercase hex)");
        if(bytes<=0)return new UpdateRules.Verdict(400,"empty upload");
        if(bytes>MAX_ENGINE)return new UpdateRules.Verdict(413,UpdateRules.mb(MAX_ENGINE)+" at most");
        long need=bytes+SPARE,have=Math.max(0,room)+Math.max(0,freed);
        if(have<need)return new UpdateRules.Verdict(507,shortOfRoom(need,have));
        return UpdateRules.OK;
    }
    static String shortOfRoom(long need,long have){
        String tip=BuildFlags.EXTRAS.roomTip();
        return "Not enough space for the web engine: it needs "+UpdateRules.mb(need)+" free and the bike has "+UpdateRules.mb(have)
            +". Free about "+(long)Math.ceil(Math.max(0,need-have)/(1024.0*1024))+" MB more"+(tip.isEmpty()?"":" ("+tip+")")+", then send it again";
    }
    /**
     * Room a push from the Mac needs before anything goes (bike-link.py's push does the same sums): the engine and SPARE when only
     * the engine goes, the engine and the APK's own room (the saved APK, then UpdateRules.installRoom) when the APK goes too.
     */
    static long pushRoom(long engineBytes,long apkBytes,long nativeBytes){
        long engine=Math.max(0,engineBytes);
        if(apkBytes<=0)return engine>0?engine+SPARE:0;
        return engine+apkBytes+UpdateRules.installRoom(apkBytes,nativeBytes);
    }

    // ---------------------------------------------------------------- GET /status
    /**
     * Status's "engine": the engine this version needs (null sha256 when it's inside the APK), whether it's here and checked
     * (ready), every checked engine on the bike (have: the one in use and any sent ahead) and what files/engine holds in bytes.
     */
    static Map<String,Object> status(Need need,boolean ready,Collection<String> verified,long storedBytes){
        LinkedHashMap<String,Object> m=new LinkedHashMap<>();
        m.put("sha256",need==null?null:need.sha256);m.put("bytes",need==null?null:need.bytes);m.put("inApk",need==null);
        m.put("ready",ready);m.put("have",new ArrayList<>(new TreeSet<>(verified)));m.put("storedBytes",Math.max(0,storedBytes));
        return m;
    }
}
