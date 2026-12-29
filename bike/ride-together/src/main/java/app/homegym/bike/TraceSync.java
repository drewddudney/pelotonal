package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import android.util.Base64;
import org.json.*;
import java.io.File;
import java.util.*;

/**
 * Ride charts to iCloud: each saved ride's trace file ({@link RideTraceKeeper}) as a {@code RideTrace} record named
 * {@code trace-<ride ID>} (fields rideId, rider, completedAt, format, points, trace as BYTES), which Ride Companion reads
 * for its ride detail. Runs after a successful ride sync, never delays or fails it, and retries what's left next time.
 *
 * <p>Until the RideTrace record type is deployed to the container's schema (cloudkit/RideTogether.ckdb), CloudKit refuses
 * these writes; that is expected, nothing is marked sent, and the phones say "Charts arrive after the next update".
 * Any refusal backs off quietly (6 hours when CloudKit doesn't know the record type or a field, 1 hour otherwise), so the
 * bike never keeps asking; a ride sync never waits for this or fails because of it.
 * A ride deleted on the bike has its trace record removed too. Rides restored from iCloud get their charts back.
 * QA builds never sync (CloudSync has no key there).
 */
final class TraceSync {
    interface Post {JSONObject post(String operation,JSONObject body) throws Exception;}
    static final String UPLOADED="trace-uploaded",CHECKED="trace-checked",AFTER="trace-sync-after";
    private static final int PER_SYNC=40;
    static final long SCHEMA_BACKOFF_MS=6*3600000L,ERROR_BACKOFF_MS=3600000L;
    private TraceSync(){}

    static final class Result {
        final boolean complete;final String detail;
        Result(boolean complete,String detail){this.complete=complete;this.detail=detail;}
    }
    /** A failure stays visible and respects the existing retry delay; ride summaries sync independently. */
    static Result run(Context c,SharedPreferences prefs,Household house,Post cloud){
        long now=System.currentTimeMillis();
        if(BuildFlags.QA)return new Result(false,"QA build: chart sync is off.");
        long after=prefs.getLong(AFTER,0);
        if(now<after)return new Result(false,"Chart sync waiting to retry at "+Ui.date(after,"h:mm a")+". Local charts are safe.");
        try{
            Set<String> uploaded=set(prefs,UPLOADED),checked=set(prefs,CHECKED);
            runOnce(c,prefs,house,cloud,uploaded,checked);
            if(prefs.contains(AFTER))prefs.edit().remove(AFTER).apply();
            // This worker owns the markers. Check a fresh ride list against the results
            // in hand; a ride may have been saved or deleted during the network calls.
            int pending=pending(c,house,uploaded,checked);
            return new Result(pending==0,pending==0?"Charts up to date.":pending+(pending==1?" chart waits":" charts wait")+" for the next sync.");
        }catch(Exception e){
            long delay=backoff(String.valueOf(e.getMessage()));after=now+delay;prefs.edit().putLong(AFTER,after).apply();
            return new Result(false,(delay==SCHEMA_BACKOFF_MS?"iCloud isn’t set up for charts yet. ":"Couldn’t send the charts. ")+"Next try at "+Ui.date(after,"h:mm a")+". They stay on the bike.");
        }
    }
    private static int pending(Context c,Household house,Set<String> uploaded,Set<String> checked){
        JSONArray history;
        Set<String> dead;
        // Keep the rides and deletion markers from the same save. No filesystem calls under the save lock.
        synchronized(Household.LOCK){
            history=house.readOnlyHistory();
            dead=house.tombstones();
        }
        dead.retainAll(uploaded);
        int count=dead.size();
        java.util.function.Predicate<String> onDisk=id->RideTraceKeeper.file(c,id).isFile();
        for(int i=0;i<history.length();i++){
            JSONObject ride=history.optJSONObject(i);
            if(ride==null || !Household.syncs(ride.optString("rider")) || ride.optBoolean("qa_simulated") || ride.optBoolean("qa_sample"))continue;
            String id=ride.optString("id");
            if(!id.isEmpty() && pendingChart(id,ride.optBoolean("restored_from_icloud"),uploaded,checked,onDisk))count++;
        }
        return count;
    }
    /** A file can require upload; a missing file can require restoring. Skip the disk when neither is possible. */
    static boolean pendingChart(String id,boolean restored,Set<String> uploaded,Set<String> checked,
                                java.util.function.Predicate<String> onDisk){
        boolean needsUpload=!uploaded.contains(id);
        boolean needsLookup=restored && !checked.contains(id);
        if(!needsUpload && !needsLookup)return false;
        if(needsUpload && needsLookup)return true; // pending whether or not a file exists
        return onDisk.test(id)?needsUpload:needsLookup;
    }
    /** How long to wait after CloudKit refused: hours while the RideTrace type (or a field) isn't in the schema. */
    static long backoff(String reason){
        String r=reason==null?"":reason.toLowerCase(java.util.Locale.US);
        return PhotoRecords.missingType(reason) || r.contains("record type") || r.contains("recordtype") || r.contains("field") || r.contains("schema") || r.contains("bad_request")?SCHEMA_BACKOFF_MS:ERROR_BACKOFF_MS;
    }
    private static void runOnce(Context c,SharedPreferences prefs,Household house,Post cloud,
                                Set<String> uploaded,Set<String> checked) throws Exception {
        JSONArray rides=house.readOnlyHistory();
        // 1. Upload traces this bike recorded and hasn't sent yet.
        JSONArray ops=new JSONArray();
        for(int i=0;i<rides.length();i++){
            JSONObject r=rides.optJSONObject(i);
            if(r==null || !Household.syncs(r.optString("rider")))continue;
            String id=r.optString("id");
            if(id.isEmpty() || uploaded.contains(id) || r.optBoolean("qa_simulated") || r.optBoolean("qa_sample"))continue;
            File f=RideTraceKeeper.file(c,id);
            if(!f.isFile() || f.length()>512*1024)continue;
            byte[] bytes;int points;
            try {
                bytes = java.nio.file.Files.readAllBytes(f.toPath());
                points = RideTrace.validatedPointCount(bytes);
            } catch (Exception unreadable) {
                continue;
            }
            JSONObject fields=new JSONObject()
                .put("rideId",typed(id,"STRING")).put("rider",typed(r.optString("rider"),"STRING"))
                .put("completedAt",typed(r.optLong("completed_at_ms",0),"TIMESTAMP")).put("format",typed(RideTrace.VERSION,"INT64"))
                .put("points",typed(points,"INT64")).put("trace",typed(Base64.encodeToString(bytes,Base64.NO_WRAP),"BYTES"));
            ops.put(new JSONObject().put("operationType","forceReplace").put("record",new JSONObject().put("recordType","RideTrace").put("recordName","trace-"+id).put("fields",fields)));
            if(ops.length()>=PER_SYNC)break;
        }
        if(ops.length()>0){
            JSONArray results=cloud.post("modify",new JSONObject().put("operations",ops).put("atomic",false)).optJSONArray("records");
            String refused=null;
            for(int i=0;results!=null && i<results.length();i++){
                JSONObject res=results.optJSONObject(i);if(res==null)continue;
                if(res.has("serverErrorCode")){refused=res.optString("serverErrorCode")+" "+res.optString("reason");continue;}
                String name=res.optString("recordName","");if(name.startsWith("trace-"))uploaded.add(name.substring(6));
            }
            if(refused!=null){save(prefs,uploaded,checked);throw new Exception(refused);} // back off; what did go up stays sent
        }
        // 2. Remove the trace records of rides deleted here.
        Set<String> dead=house.tombstones();dead.retainAll(uploaded);
        if(!dead.isEmpty()){
            JSONArray del=new JSONArray();for(String id:dead)del.put(new JSONObject().put("operationType","forceDelete").put("record",new JSONObject().put("recordName","trace-"+id)));
            JSONArray results=cloud.post("modify",new JSONObject().put("operations",del).put("atomic",false)).optJSONArray("records");
            for(int i=0;results!=null && i<results.length();i++){
                JSONObject res=results.optJSONObject(i);if(res==null)continue;
                String err=res.optString("serverErrorCode","");String name=res.optString("recordName","");
                if((err.isEmpty() || "NOT_FOUND".equals(err)) && name.startsWith("trace-"))uploaded.remove(name.substring(6));
                else if(!err.isEmpty()){save(prefs,uploaded,checked);throw new Exception(err+" "+res.optString("reason"));}
            }
        }
        // 3. Rides restored from iCloud (a fresh install): fetch their charts once.
        ArrayList<String> wanted=new ArrayList<>();
        for(int i=0;i<rides.length() && wanted.size()<PER_SYNC;i++){
            JSONObject r=rides.optJSONObject(i);
            if(r==null || !Household.syncs(r.optString("rider")) || !r.optBoolean("restored_from_icloud"))continue;
            String id=r.optString("id");
            if(!id.isEmpty() && !checked.contains(id) && !RideTraceKeeper.file(c,id).isFile())wanted.add(id);
        }
        if(!wanted.isEmpty()){
            JSONArray names=new JSONArray();for(String id:wanted)names.put(new JSONObject().put("recordName","trace-"+id));
            JSONArray found=cloud.post("lookup",new JSONObject().put("records",names)).optJSONArray("records");
            for(int i=0;found!=null && i<found.length();i++){
                JSONObject rec=found.optJSONObject(i);if(rec==null)continue;
                String name=rec.optString("recordName","");if(!name.startsWith("trace-"))continue;String id=name.substring(6);
                String err=rec.optString("serverErrorCode","");
                if("NOT_FOUND".equals(err)){checked.add(id);continue;} // that ride was saved without a chart
                if(!err.isEmpty()){save(prefs,uploaded,checked);throw new Exception(err+" "+rec.optString("reason"));}
                JSONObject f=rec.optJSONObject("fields");JSONObject t=f==null?null:f.optJSONObject("trace");
                if(t==null){save(prefs,uploaded,checked);throw new java.io.IOException("Cloud chart payload missing");}
                try{
                    String encoded=t.optString("value","");if(encoded.length()>700000)throw new java.io.IOException("Chart too large");
                    byte[] bytes = Base64.decode(encoded, Base64.DEFAULT);
                    RideTrace.validatedPointCount(bytes);
                    File target=RideTraceKeeper.file(c,id);File parent=target.getParentFile();
                    if(parent==null || (!parent.isDirectory() && !parent.mkdirs()))throw new java.io.IOException("Cannot create chart directory");
                    File temp=new File(target.getPath()+".download");
                    try{try(java.io.FileOutputStream out=new java.io.FileOutputStream(temp)){out.write(bytes);out.getFD().sync();}
                        if(!temp.renameTo(target))throw new java.io.IOException("Cannot save chart");
                    }finally{temp.delete();}
                    checked.add(id);uploaded.add(id);
                }catch(Exception bad){save(prefs,uploaded,checked);throw bad;}
            }
        }
        // Only these three operations can change the markers. A clean sync should
        // neither re-encode both ID lists nor edit the household preferences.
        if(ops.length()>0 || !dead.isEmpty() || !wanted.isEmpty())save(prefs,uploaded,checked);
    }
    private static void save(SharedPreferences prefs,Set<String> uploaded,Set<String> checked){
        prefs.edit().putString(UPLOADED,new JSONArray(new ArrayList<>(uploaded)).toString()).putString(CHECKED,new JSONArray(new ArrayList<>(checked)).toString()).apply();
    }
    private static Set<String> set(SharedPreferences prefs,String key){
        HashSet<String> out=new HashSet<>();
        try{JSONArray a=new JSONArray(prefs.getString(key,"[]"));for(int i=0;i<a.length();i++)out.add(a.getString(i));}catch(JSONException ignored){}
        return out;
    }
    private static JSONObject typed(Object value,String type) throws JSONException {return new JSONObject().put("value",value).put("type",type);}
}
