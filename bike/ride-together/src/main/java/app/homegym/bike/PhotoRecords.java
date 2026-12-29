package app.homegym.bike;

import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.*;

/**
 * RiderPhoto records: each rider's profile photo, chosen on an iPhone and kept in the household's iCloud container
 * (fields rider, photo, updatedAt, removed). Only a record's creator can change it, so every iCloud user writes their
 * own record per rider; a rider's photo is their newest record by updatedAt, and removed == 1 means no photo.
 * Pure Java (Json, the app's own JSON reader, no Android), so the rules are tested on the JVM. CloudSync makes the requests
 * and RiderPhotos keeps the files.
 */
final class PhotoRecords {
    private PhotoRecords(){}
    static final String TYPE="RiderPhoto";
    /** The iPhones save 512-pixel JPEGs of about 50 KB; anything far bigger isn't one of ours. */
    static final int MAX_BYTES=2000000;

    /** One rider's newest record, as the bike needs it. */
    static final class Photo {
        final String rider,recordName,changeTag,downloadUrl;final long updatedAt;final boolean removed;
        Photo(String rider,String recordName,String changeTag,String downloadUrl,long updatedAt,boolean removed){
            this.rider=rider;this.recordName=recordName;this.changeTag=changeTag;this.downloadUrl=downloadUrl;this.updatedAt=updatedAt;this.removed=removed;
        }
    }
    /** What this bike has saved for a rider: which record its photo (or removal) came from. */
    static final class Stored {
        final String recordName,changeTag;final long updatedAt;final boolean removed;
        Stored(String recordName,String changeTag,long updatedAt,boolean removed){
            this.recordName=recordName;this.changeTag=changeTag;this.updatedAt=updatedAt;this.removed=removed;
        }
        static Stored of(Photo p){return new Stored(p.recordName,p.changeTag,p.updatedAt,p.removed);}
        @Override public boolean equals(Object o){
            if(!(o instanceof Stored))return false;Stored s=(Stored)o;
            return recordName.equals(s.recordName) && changeTag.equals(s.changeTag) && updatedAt==s.updatedAt && removed==s.removed;
        }
        @Override public int hashCode(){return Objects.hash(recordName,changeTag,updatedAt,removed);}
    }
    enum Action{NONE,DOWNLOAD,REMOVE}
    /** The record name of a picture that came from the home's own server; its change tag is the server's name for that picture. */
    static final String HOME="home";

    /** The CloudKit Web Services query for one rider: their records, newest updatedAt first, just the one. */
    static String queryBody(String rider){
        Map<String,Object> filter=map("fieldName","rider","comparator","EQUALS","fieldValue",map("value",rider,"type","STRING"));
        Map<String,Object> query=map("recordType",TYPE,"filterBy",Collections.singletonList(filter),
            "sortBy",Collections.singletonList(map("fieldName","updatedAt","ascending",false)));
        return Json.stringify(map("query",query,"resultsLimit",1L,"desiredKeys",Arrays.asList("rider","photo","updatedAt","removed")));
    }

    /** {@code rider}'s newest usable record in a query response (CloudKit sorts them; this doesn't rely on it), or null. */
    static Photo newest(String responseJson,String rider){
        Object parsed;
        try{parsed=Json.parse(responseJson);}catch(IllegalArgumentException e){return null;}
        Object records=parsed instanceof Map?((Map<?,?>)parsed).get("records"):null;
        if(!(records instanceof List))return null;
        Photo best=null;
        for(Object o:(List<?>)records){
            Photo p=photo(o);
            if(p!=null && p.rider.equals(rider) && (best==null || p.updatedAt>best.updatedAt))best=p;
        }
        return best;
    }
    /** One record from a response; null for errors, other types, and records without a date or (unless removed) a photo. */
    static Photo photo(Object record){
        if(!(record instanceof Map))return null;
        Map<?,?> r=(Map<?,?>)record;
        if(r.containsKey("serverErrorCode") || (r.containsKey("recordType") && !TYPE.equals(r.get("recordType"))))return null;
        String name=text(r.get("recordName")),tag=text(r.get("recordChangeTag"));
        Map<?,?> fields=r.get("fields") instanceof Map?(Map<?,?>)r.get("fields"):Collections.emptyMap();
        String rider=text(value(fields,"rider"));
        Object at=value(fields,"updatedAt"),removed=value(fields,"removed"),asset=value(fields,"photo");
        if(name.isEmpty() || rider.isEmpty() || !(at instanceof Number))return null;
        boolean gone=removed instanceof Number && ((Number)removed).longValue()==1;
        String url=asset instanceof Map?text(((Map<?,?>)asset).get("downloadURL")):"";
        if(!gone && url.isEmpty())return null;
        return new Photo(rider,name,tag,url,((Number)at).longValue(),gone);
    }

    /**
     * What to do with the newest record: download a photo the bike doesn't have yet (a new record or a changed one),
     * remove a photo the rider took away, or nothing. With no record at all (none yet, or the type isn't readable),
     * the bike keeps what it shows. One from the home's own server gives way only to a newer one.
     */
    static Action plan(Photo cloud,Stored local){
        if(cloud==null || local!=null && !newer(cloud.updatedAt,cloud.recordName,local))return Action.NONE;
        if(cloud.removed)return local!=null && !local.removed?Action.REMOVE:Action.NONE;
        if(local!=null && !local.removed && cloud.recordName.equals(local.recordName) && cloud.changeTag.equals(local.changeTag))return Action.NONE;
        return Action.DOWNLOAD;
    }

    /** iCloud's records come in its own order; as soon as the home's server is one of the two, the later picture counts. */
    static boolean newer(long updatedAt,String recordName,Stored than){
        return updatedAt>than.updatedAt || !HOME.equals(recordName) && !HOME.equals(than.recordName);
    }
    /** What to do with the picture the home's server has for a rider: nothing, take it, take ours away, or give it ours. */
    enum Exchange{NONE,TAKE,REMOVE,GIVE}
    /**
     * The newest one wins, whichever way it came. So does taking it away, also where there's no picture: with the time of it, an
     * older picture that comes from somewhere else later doesn't bring it back. {@code there} null: the server never had one.
     */
    static Exchange exchange(Stored there,Stored here){
        long theirs=there==null?0:there.updatedAt,ours=here==null?0:here.updatedAt;
        return theirs>ours?there.removed?Exchange.REMOVE:Exchange.TAKE:ours>theirs?Exchange.GIVE:Exchange.NONE;
    }
    /**
     * Whether the server has had ours before: once each, because it may write down an earlier time for it (its own clock's) or not
     * want it at all. {@code given} is the time of the one that went last, {@code kept} what the server had after that. If it has
     * something older than that now, it was put back from a copy of an earlier day, and ours goes there once more.
     */
    static boolean gave(long given,long kept,Stored there,Stored ours){return given==ours.updatedAt && (there==null?0:there.updatedAt)>=kept;}

    /** Whether a picture of the server is whole: from a JPEG's first mark to its last, and the very bytes it's named after (SHA-256). */
    static boolean sound(byte[] jpeg,String tag){
        int n=jpeg.length;if(!isJpeg(jpeg,n) || jpeg[n-2]!=(byte)0xFF || jpeg[n-1]!=(byte)0xD9)return false;
        try{return RideHex.prefix(MessageDigest.getInstance("SHA-256").digest(jpeg),32).equals(tag);}
        catch(NoSuchAlgorithmException never){throw new IllegalStateException(never);}
    }

    /** CloudKit's asset link with its file-name placeholder filled in; null unless it's an https link. */
    static String assetUrl(String downloadUrl,String fileName){
        if(downloadUrl==null || !downloadUrl.startsWith("https://"))return null;
        return downloadUrl.replace("${f}",fileName);
    }

    /** A JPEG's first bytes (the iPhones only upload JPEGs). */
    static boolean isJpeg(byte[] bytes,int length){
        return bytes!=null && length>=3 && bytes[0]==(byte)0xFF && bytes[1]==(byte)0xD8 && bytes[2]==(byte)0xFF;
    }

    /** CloudSync's error text when the RiderPhoto type (or its rider/updatedAt indexes) isn't in this environment yet. */
    static boolean missingType(String message){
        if(message==null)return false;
        for(String s:new String[]{"Did not find record type","not marked queryable","not marked sortable","indexable",CloudSync.NOT_READY})
            if(message.contains(s))return true;
        return false;
    }

    // ---- The bike's photos/index.json: {"Alex":{"recordName":…,"changeTag":…,"updatedAt":…,"removed":false}, …} ----
    static Map<String,Stored> readIndex(String json){
        LinkedHashMap<String,Stored> out=new LinkedHashMap<>();
        Object parsed;
        try{parsed=json==null || json.isEmpty()?null:Json.parse(json);}catch(IllegalArgumentException e){return out;}
        if(!(parsed instanceof Map))return out;
        for(Map.Entry<?,?> e:((Map<?,?>)parsed).entrySet()){
            if(!(e.getValue() instanceof Map))continue;
            Map<?,?> m=(Map<?,?>)e.getValue();
            String name=text(m.get("recordName"));
            if(name.isEmpty())continue;
            Object at=m.get("updatedAt");
            out.put(String.valueOf(e.getKey()),new Stored(name,text(m.get("changeTag")),at instanceof Number?((Number)at).longValue():0,Boolean.TRUE.equals(m.get("removed"))));
        }
        return out;
    }
    static String writeIndex(Map<String,Stored> index){
        LinkedHashMap<String,Object> out=new LinkedHashMap<>();
        for(Map.Entry<String,Stored> e:index.entrySet()){
            Stored s=e.getValue();
            out.put(e.getKey(),map("recordName",s.recordName,"changeTag",s.changeTag,"updatedAt",s.updatedAt,"removed",s.removed));
        }
        return Json.stringify(out);
    }

    private static Object value(Map<?,?> fields,String name){
        Object f=fields.get(name);return f instanceof Map?((Map<?,?>)f).get("value"):null;
    }
    private static String text(Object o){return o instanceof String?(String)o:"";}
    private static Map<String,Object> map(Object... pairs){
        LinkedHashMap<String,Object> m=new LinkedHashMap<>();
        for(int i=0;i+1<pairs.length;i+=2)m.put((String)pairs[i],pairs[i+1]);
        return m;
    }
}
