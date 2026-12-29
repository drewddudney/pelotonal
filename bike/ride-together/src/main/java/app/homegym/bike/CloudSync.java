package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.PrivateKey;
import java.time.YearMonth;
import java.util.*;
import java.util.concurrent.*;

/**
 * Backs up the rides and settings of a home of its own (HomeSeed) to that home's iCloud container (CloudKit public database,
 * server-to-server key) and restores them onto a fresh install. A build without the container's key does nothing here and shows nothing of it.
 * The phones and watches read the same records.
 * Each sync is a full reconciliation, so rides saved offline upload later. QA builds never sync.
 * After a successful sync it also writes "Event" records (EventRules and the weekly challenges), which the iPhones
 * subscribe to,
 * reads the active calories each iPhone shared for the monthly race (CalorieRace),
 * and downloads the riders' profile photos (RiderPhoto records, set on the iPhones) for the avatars.
 */
final class CloudSync {
    interface Listener {void syncChanged();}
    enum State {NOT_SET_UP,READY,SYNCING,SYNCED,PARTIAL,OFFLINE,FAILED}
    private static final String HOST="https://api.apple-cloudkit.com";
    private static CloudSync instance;
    static synchronized CloudSync get(Context c){if(instance==null)instance=new CloudSync(c.getApplicationContext());return instance;}

    private final Context app;
    private final SharedPreferences prefs;
    private final Household house;
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final Handler main=new Handler(Looper.getMainLooper());
    private final CopyOnWriteArraySet<Listener> listeners=new CopyOnWriteArraySet<>();
    private String container,environment,keyId;
    private PrivateKey key;
    volatile State state;
    volatile String detail="";
    private boolean running,queued;
    private volatile String charts="Not checked yet.",photos="Not checked yet.",calories="";

    private CloudSync(Context c){
        app=c;prefs=c.getSharedPreferences("household",Context.MODE_PRIVATE);house=new Household(prefs);
        if(!BuildFlags.QA)try(InputStream in=c.getAssets().open("cloudkit.json")){
            JSONObject o=new JSONObject(readResponse(in));
            container=o.getString("container");environment=o.getString("environment");keyId=o.getString("keyId");
            key=CloudKitAuth.privateKey(o.getString("privateKey"));
        }catch(Exception e){key=null;}
        state=key==null?State.NOT_SET_UP:State.READY;
        charts=prefs.getString("sync-charts-detail","Not checked yet.");photos=prefs.getString("sync-photos-detail","Not checked yet.");
        if(key!=null)eventsSince();
    }
    boolean canRestore(){return key!=null && !Household.seed().riders.isEmpty() && Household.profiles().all.isEmpty();}
    boolean configured(){return key!=null && !Household.own().isEmpty();}
    long lastSynced(){return prefs.getLong("sync-last-ok",0);}
    void addListener(Listener l){listeners.add(l);}
    void removeListener(Listener l){listeners.remove(l);}
    private void set(State s,String d){state=s;detail=d;main.post(()->{for(Listener l:listeners)l.syncChanged();});}

    /** Plain-language status for the Connections sheet and History. */
    String describe(){
        if(!configured())return "On this bike";
        switch(state){
            case NOT_SET_UP:return "Not connected";
            case SYNCING:return "Syncing…";
            case PARTIAL:return "Check charts or photos";
            case OFFLINE:return "Offline · Will retry";
            case FAILED:return "Sync failed · Rides saved on bike";
            default:
                long at=lastSynced();
                return at>0?"Last backup "+Ui.ago(at):"Ready";
        }
    }

    void requestSync(){
        main.post(()->{
            if(!configured())return;
            if(running){queued=true;return;}
            running=true;set(State.SYNCING,"");
            worker.execute(()->{
                State result;String why="";
                try{
                    syncOnce();prefs.edit().putLong("sync-last-ok",System.currentTimeMillis()).putBoolean("sync-components-ok",false).apply();
                    syncCalories(); // before the events, so a finished month is announced with its final numbers
                    charts="Checking charts…";photos="Checking profile photos…";set(State.SYNCING,"Rides and settings backed up. Checking charts and photos…");
                    boolean photoOk=syncPhotos();TraceSync.Result trace=TraceSync.run(app,prefs,house,this::post);charts=trace.detail;
                    prefs.edit().putString("sync-charts-detail",charts).putString("sync-photos-detail",photos).putBoolean("sync-components-ok",photoOk && trace.complete).apply();
                    result=photoOk && trace.complete?State.SYNCED:State.PARTIAL;
                    worker.execute(this::postEvents); // runs after this sync reports back, so events never delay or fail it
                }
                catch(UnknownHostException|SocketTimeoutException|ConnectException|NoRouteToHostException e){result=State.OFFLINE;}
                catch(CloudError e){result=State.FAILED;why=e.getMessage();}
                catch(Exception e){result=State.FAILED;why="iCloud sync failed ("+e.getClass().getSimpleName()+"). Rides are safe on the bike.";}
                final State done=result;final String reason=why;
                main.post(()->{
                    running=false;set(done,reason);
                    if(done==State.OFFLINE)main.postDelayed(this::requestSync,60000);
                    if(queued){queued=false;requestSync();}
                });
            });
        });
    }
    void retryNow(){
        main.post(()->{
            if(running)return;long now=System.currentTimeMillis();
            if(now-prefs.getLong("sync-manual-retry",0)>=60000)prefs.edit().putLong("sync-manual-retry",now).remove(TraceSync.AFTER).remove("photo-sync-after").apply();
            requestSync();
        });
    }
    /** Each part of the backup with how it stands. Rides never wait for charts or pictures. */
    Ui.Sheet showStatus(Ui u){
        Ui.Sheet s=u.sheet("iCloud Backup","Every ride is saved on the bike first");
        String[] names={"Rides and settings","Charts","Profile pictures","Calories"};
        android.widget.TextView[] now=new android.widget.TextView[4];android.view.View[] rows=new android.view.View[4],lines=new android.view.View[4];
        s.body.addView(u.space(24));
        for(int i=0;i<4;i++){
            if(i>0)s.body.addView(lines[i]=u.divider());
            android.widget.LinearLayout r=u.column();r.setPadding(0,u.m(17),0,u.m(17));
            r.addView(u.text(names[i],Ui.T_SUBHEAD,Ui.TEXT,Ui.MEDIUM));r.addView(u.space(5));r.addView(now[i]=u.text("",Ui.sp(23),Ui.TERTIARY,Ui.REGULAR));rows[i]=r;s.body.addView(r);
        }
        Listener refresh=()->{
            long at=lastSynced();
            String[] words={state==State.FAILED && !detail.isEmpty()?detail:state==State.OFFLINE?describe():at>0?"Backed up "+Ui.ago(at):describe(),charts,photos,calories};
            for(int i=0;i<4;i++){
                if(words[i].indexOf('.')==words[i].length()-1 && !words[i].isEmpty())words[i]=words[i].substring(0,words[i].length()-1); // one sentence stands without its period
                MainActivity.setText(now[i],words[i]);int shown=words[i].isEmpty()?android.view.View.GONE:android.view.View.VISIBLE;rows[i].setVisibility(shown);if(i>0)lines[i].setVisibility(shown);}
        };
        addListener(refresh);refresh.syncChanged();s.dialog.setOnDismissListener(d->removeListener(refresh));
        if(configured())s.action("Try Again",Ui.Style.SECONDARY,this::retryNow,false);
        return s.action("Done",Ui.Style.PRIMARY,null,true).show(600);
    }

    private void syncOnce() throws Exception {
        Map<String,JSONObject> cloud=queryAll("Ride");
        HashMap<String,Boolean> deleted=new HashMap<>();
        for(Map.Entry<String,JSONObject> e:cloud.entrySet()){
            boolean removed=longField(e.getValue(),"deleted")==1;
            if(removed || Household.syncs(stringField(e.getValue(),"rider")))deleted.put(e.getKey(),removed);
        }
        JSONArray uploads=new JSONArray();
        synchronized(Household.LOCK){
            if(!house.historyReadable())throw new CloudError("Backup paused. Couldn’t read saved rides on the bike.");
            JSONArray history=house.readOnlyHistory();
            LinkedHashMap<String,JSONObject> local=new LinkedHashMap<>();
            for(int i=0;i<history.length();i++){JSONObject r=history.optJSONObject(i);if(r!=null && !r.optString("id").isEmpty())local.put(r.optString("id"),r);}
            Set<String> tombstones=house.tombstones();
            // Keep local-only rows in their original order when merging, outside both directions of sync.
            Set<String> localOnly=new HashSet<>();
            for(Map.Entry<String,JSONObject> item:local.entrySet())
                if(!Household.syncs(item.getValue().optString("rider")))localOnly.add(item.getKey());
            SyncPlan plan=SyncPlan.plan(local.keySet(),tombstones,deleted,localOnly);
            // A matching ride can receive recovered zones or a separate estimate for an unmonitored ride.
            // Clone the affected rows, since the history snapshot may still be displayed by another thread.
            Map<JSONObject,JSONObject> recovered=new IdentityHashMap<>();
            for(String id:plan.shared){
                JSONObject saved=local.get(id),record=cloud.get(id);
                ChartZones zones=ChartZones.matching(saved::opt,id,field->value(record,field));
                Long credit=RaceCredit.change(saved::opt,id,field->value(record,field));
                if(zones==null && credit==null)continue;
                JSONObject copy=new JSONObject(saved.toString());
                copy.remove(RaceCredit.LOCAL);
                if(zones!=null){
                    copy.put("zone_ms",new JSONArray(zones.times)).put("zone_max_heart",zones.maxHeart)
                        .put("zone_source",ChartZones.SOURCE);
                }else if(credit>0){
                    copy.put(RaceCredit.LOCAL,credit);
                }else{
                    // A real summary may have replaced a previous estimate in the backup.
                    JSONObject updated=fromCloud(id,record);
                    if(updated!=null)for(String key:new String[]{"heart_ms","average_heart","max_heart","zone_ms","zone_max_heart","zone_source"})
                        if(updated.has(key))copy.put(key,updated.get(key));
                }
                recovered.put(saved,copy);
            }
            if(plan.changesLocal() || !recovered.isEmpty()){
                JSONArray next=new JSONArray();
                for(int i=0;i<history.length();i++){
                    JSONObject row=history.optJSONObject(i);
                    if(row==null)next.put(history.opt(i));
                    else if(!plan.removeLocally.contains(row.optString("id")))next.put(recovered.getOrDefault(row,row));
                }
                for(String id:plan.addFromCloud){JSONObject r=fromCloud(id,cloud.get(id));if(r!=null)next.put(r);}
                tombstones.addAll(plan.removeLocally);
                if(!prefs.edit().putString("history",next.toString()).putString("sync-tombstones",new JSONArray(new ArrayList<>(tombstones)).toString()).commit())
                    throw new CloudError("Couldn’t save the updated ride history on the bike.");
            }
            for(String id:plan.upload)uploads.put(op(toCloud(local.get(id))));
            for(String id:plan.uploadDeletions)uploads.put(op(deletion(id,cloud.get(id))));
        }
        for(int i=0;i<uploads.length();i+=100){
            JSONArray batch=new JSONArray();for(int j=i;j<Math.min(uploads.length(),i+100);j++)batch.put(uploads.get(j));
            JSONObject body=new JSONObject();body.put("operations",batch);body.put("atomic",false);
            checkRecords(post("modify",body));
        }
        syncSettings();
    }
    /** The race's first month as the iPhones know it. */
    private String firstMonth(){
        String saved=prefs.getString(Household.PRIZE_START,"");List<Race.Rule> rules=Household.race().rules;
        return !saved.isEmpty() || rules.isEmpty() || rules.get(0).from==null?saved:rules.get(0).from.toString();
    }
    private void syncSettings() throws Exception {
        JSONObject body=new JSONObject();body.put("records",new JSONArray().put(new JSONObject().put("recordName","settings")));
        JSONArray found=post("lookup",body).optJSONArray("records");
        JSONObject record=found==null || found.length()==0?null:found.getJSONObject(0);
        boolean exists=record!=null && !record.has("serverErrorCode");
        long cloudAt=exists?longField(record,"updatedAt"):0,localAt=prefs.getLong("settings-updated-at",0);
        if(exists && cloudAt>localAt){
            SharedPreferences.Editor e=prefs.edit();
            for(String r:Household.own()){
                long goal=longField(record,"goal"+r+"Minutes");if(goal>0)e.putLong("weekly-goal:"+r,goal);else e.remove("weekly-goal:"+r);
                String name=stringField(record,"fund"+r+"Name");if(!name.isEmpty())e.putString("fund-name:"+r,name);
                e.putLong("fund-target:"+r,Math.max(0,longField(record,"fund"+r+"Target")));
            }
            String start=stringField(record,"prizeStartMonth");if(!start.isEmpty())e.putString(Household.PRIZE_START,start);
            // A typed max heart rate is no longer allowed (zones come from Apple Health only), so one from iCloud is dropped.
            for(String r:Household.own())e.remove("max-heart:"+r);
            e.putLong("settings-updated-at",cloudAt).commit();Household.readRace(prefs); // it may begin in another month
        }else if(localAt>cloudAt){
            JSONObject fields=new JSONObject();
            for(String r:Household.own()){
                fields.put("goal"+r+"Minutes",typed(house.goalMinutes(r),"INT64"));
                fields.put("fund"+r+"Name",typed(house.fundName(r),"STRING"));
                fields.put("fund"+r+"Target",typed(house.fundTarget(r),"INT64"));
            }
            String start=firstMonth();if(!start.isEmpty())fields.put("prizeStartMonth",typed(start,"STRING"));
            JSONObject hearts=new JSONObject();for(String r:Household.own())hearts.put(r,0); // no typed max: Apple Health sets the zones
            fields.put("maxHearts",typed(hearts.toString(),"STRING"));
            fields.put("updatedAt",typed(localAt,"TIMESTAMP"));
            JSONObject rec=new JSONObject().put("recordType","Household").put("recordName","settings").put("fields",fields);
            JSONObject req=new JSONObject().put("operations",new JSONArray().put(new JSONObject().put("operationType","forceReplace").put("record",rec))).put("atomic",false);
            checkRecords(post("modify",req));
        }
    }

    /**
     * What the iPhones have counted for the calorie race (CalorieRace), read only: the newest reading of each rider's month.
     * Never throws: a failure keeps the numbers the bike has, each with the time it was counted, and the next sync tries again.
     */
    private void syncCalories(){
        CalorieRace race=house.calorieRace();if(race==null)return;
        try{
            JSONObject found=post("query",new JSONObject(CalorieRace.queryBody()));checkRecords(found);
            String next=race.with(CalorieRace.parse(found.toString(),Household.own())).encode();
            if(!next.equals(prefs.getString(Household.CALORIES,"")))prefs.edit().putString(Household.CALORIES,next).apply();
            calories="Up to date with the iPhones.";
        }catch(Exception e){calories="Couldn’t read the iPhones’ counts. The last ones stay.";}
    }

    // ---- Household notifications: Event records (kind, rider, title, body, at, rideId) the iPhones subscribe to ----
    /** When notifications first ran on this bike. Rides saved before it (or restored and re-uploaded) never notify. */
    private long eventsSince(){
        if(!prefs.contains("events-since"))prefs.edit().putLong("events-since",System.currentTimeMillis()).apply();
        return prefs.getLong("events-since",System.currentTimeMillis());
    }
    /** Never throws: anything that fails is retried on the next sync, and deterministic record names prevent repeats. */
    private void postEvents(){
        try{postEventsOnce();}catch(Exception ignored){}
    }
    private void postEventsOnce() throws Exception {
        long now = System.currentTimeMillis();
        long since = eventsSince();
        Race race = Household.race();
        List<YearMonth> pending = EventRules.pendingMonths(race, since, now,
                month -> prefs.getBoolean("announced-month:" + month, false));

        // Save may replace history while a sync is in flight. Score every event against the same snapshot.
        String saved = prefs.getString("history", "[]");
        ChallengeCenter.Snapshot challenges = ChallengeCenter.snapshot(saved);
        Set<String> done = postedRideIds();
        Map<String, JSONObject> rows = eventRows(Household.shared(saved));
        boolean changed = done.retainAll(rows.keySet());
        List<EventRules.Ride> rides = eventRides(rows, done, since, !pending.isEmpty());

        Map<String, List<EventRules.Event>> byRide = rideEvents(rides, done, race, since, now, challenges);
        Map<String, EventRules.Event> months = new LinkedHashMap<>();
        if (!pending.isEmpty()) {
            Map<String, String> funds = new HashMap<>();
            for (String rider : Household.own()) funds.put(rider, house.fundName(rider));
            for (Prize.Month month : EventRules.dueMonths(rides, Household.own(), pending, now, race, challenges, house.calorieRace()))
                months.put(month.key(), EventRules.month(month, funds));
        }

        List<EventRules.Event> events = new ArrayList<>();
        for (List<EventRules.Event> group : byRide.values()) events.addAll(group);
        events.addAll(months.values());
        List<EventRules.Event> challengeEvents = ChallengeCenter.events(app, challenges, now, since);
        events.addAll(challengeEvents);
        Set<String> created = events.isEmpty() ? Collections.emptySet() : createEvents(events);
        if (!challengeEvents.isEmpty()) ChallengeCenter.posted(app, created);

        changed |= done.addAll(EventRules.confirmedRides(byRide, created));
        if (!changed && months.isEmpty()) return;
        SharedPreferences.Editor edit = prefs.edit();
        if (changed) edit.putString("events-done", new JSONArray(new ArrayList<>(done)).toString());
        for (Map.Entry<String, EventRules.Event> month : months.entrySet()) {
            if (created.contains(month.getValue().recordName))
                edit.putBoolean("announced-month:" + month.getKey(), true);
        }
        edit.commit();
    }

    private Set<String> postedRideIds() {
        Set<String> done = new HashSet<>();
        try {
            JSONArray ids = new JSONArray(prefs.getString("events-done", "[]"));
            for (int i = 0; i < ids.length(); i++) done.add(ids.getString(i));
        } catch (JSONException ignored) { /* Missing IDs retry safely. */ }
        return done;
    }

    private static Map<String, JSONObject> eventRows(JSONArray history) {
        Map<String, JSONObject> rows = new LinkedHashMap<>();
        for (int i = 0; i < history.length(); i++) {
            JSONObject row = history.optJSONObject(i);
            if (row == null || !Household.syncs(row.optString("rider"))) continue;
            String id = row.optString("id");
            if (!id.isEmpty()) rows.putIfAbsent(id, row);
        }
        return rows;
    }

    /** The usual sync has nothing to score. Skip converting and sorting everything in that case. */
    private static List<EventRules.Ride> eventRides(Map<String, JSONObject> rows, Set<String> done,
            long since, boolean monthDue) {
        if (!monthDue && rows.entrySet().stream().noneMatch(row ->
                !done.contains(row.getKey()) && row.getValue().optLong("completed_at_ms", 0) >= since))
            return Collections.emptyList();
        List<EventRules.Ride> rides = new ArrayList<>(rows.size());
        for (JSONObject row : rows.values()) rides.add(eventRide(row));
        rides.sort(Comparator.comparingLong(ride -> ride.completedAtMs));
        return rides;
    }

    /** Upload the oldest 60 outstanding rides first. The rest follow next sync. */
    private Map<String, List<EventRules.Event>> rideEvents(List<EventRules.Ride> rides, Set<String> done,
            Race race, long since, long now, Prize.Bonus bonus) {
        if (rides.isEmpty()) return Collections.emptyMap();
        Map<String, Long> goals = new HashMap<>();
        for (String rider : Household.own()) goals.put(rider, house.goalMinutes(rider));
        Map<String, List<EventRules.Event>> groups = new LinkedHashMap<>();
        for (EventRules.Ride ride : rides) {
            if (done.contains(ride.id) || !EventRules.notifies(ride, Household.own(), since, now)) continue;
            groups.put(ride.id, EventRules.forRide(rides, ride, Household.own(), race, goals, now, bonus));
            if (groups.size() == 60) break;
        }
        return groups;
    }

    /** Game starts get their own worker: a running sync must not hold the "use your phone" alert back. */
    private final ExecutorService quick=Executors.newSingleThreadExecutor();
    /** At most one game alert per rider in this long (each reopened game is a new controller session). */
    static final long GAME_ALERT_COOLDOWN_MS=20*60*1000L;

    /**
     * A bike game just started for {@code rider} (RideKartHost.register, any game). Writes one
     * "game" Event straight away, not after a sync, so that rider's iPhone offers itself as the controller ("You've
     * started a bike ride" / "Use your phone as a controller?", RideNotifications .game). Nothing about the bike's
     * address or pairing goes in it (Event records are world-readable). Best effort: offline or failing, it's dropped
     * (a late alert for a game that has ended would only mislead). Never in QA builds.
     */
    void postGameStarted(String rider,String controllerSession){
        if(BuildFlags.QA || key==null || !Household.syncs(rider) || controllerSession==null || controllerSession.isEmpty())return;
        long now=System.currentTimeMillis();
        String last="game-alert-at:"+rider;
        synchronized(this){
            if(now-prefs.getLong(last,0)<GAME_ALERT_COOLDOWN_MS)return;
            prefs.edit().putLong(last,now).apply();
        }
        EventRules.Event event=new EventRules.Event("event-game-"+controllerSession+"-"+rider.toLowerCase(Locale.ROOT),"game",rider,
            "You\u2019ve started a bike ride","Use your phone as a controller?",now,"");
        quick.execute(()->{try{createEvents(Collections.singletonList(event));}catch(Exception ignored){}});
    }

    /** Creates the records and returns the names that now exist ("create" of an existing one is treated as done). */
    private Set<String> createEvents(List<EventRules.Event> events) throws Exception {
        HashSet<String> created=new HashSet<>();
        for(int i=0;i<events.size();i+=100){
            List<EventRules.Event> batch=events.subList(i,Math.min(events.size(),i+100));
            JSONArray ops=new JSONArray();
            for(EventRules.Event ev:batch)ops.put(new JSONObject().put("operationType","create").put("record",eventRecord(ev)));
            JSONArray results=post("modify",new JSONObject().put("operations",ops).put("atomic",false)).optJSONArray("records");
            if(results==null)continue;
            for(int j=0;j<results.length();j++){
                JSONObject r=results.optJSONObject(j);if(r==null)continue;
                String name=r.optString("recordName",j<batch.size()?batch.get(j).recordName:"");
                String error=r.optString("serverErrorCode","");
                // EXISTS/CONFLICT: an earlier attempt already created it (and so already notified); other errors retry next sync.
                if(error.isEmpty() || "EXISTS".equals(error) || "CONFLICT".equals(error))created.add(name);
            }
        }
        return created;
    }
    private static JSONObject eventRecord(EventRules.Event ev) throws JSONException {
        JSONObject f=new JSONObject();
        f.put("kind",typed(ev.kind,"STRING"));
        if(!ev.rider.isEmpty())f.put("rider",typed(ev.rider,"STRING"));
        f.put("title",typed(ev.title,"STRING"));f.put("body",typed(ev.body,"STRING"));
        f.put("at",typed(ev.at,"TIMESTAMP"));
        if(!ev.rideId.isEmpty())f.put("rideId",typed(ev.rideId,"STRING"));
        return new JSONObject().put("recordType","Event").put("recordName",ev.recordName).put("fields",f);
    }
    private static EventRules.Ride eventRide(JSONObject r){
        return new EventRules.Ride(r.optString("id"),r.optString("rider"),r.optString("title","Free ride"),r.optLong("duration_ms"),
            r.optDouble("measured_ms",0),r.optDouble("work_joules",0),r.optDouble("distance_m",0),r.optLong("heart_ms",0),
            r.optDouble("average_heart",0),r.optLong("completed_at_ms",0),r.optBoolean("qa_simulated",false))
            .zones(Household.zoneMs(r)).estimate(Household.estimatedPoints(r));
    }

    // ---- Profile photos: RiderPhoto records, set on the iPhones (PhotoRecords has the rules, RiderPhotos the files) ----
    private boolean syncPhotos(){
        long now=System.currentTimeMillis(),after=prefs.getLong("photo-sync-after",0);
        if(now<after){photos="Next try at "+Ui.date(after,"h:mm a")+". The pictures stay on the bike.";return false;}
        try{syncPhotosOnce();photos="Up to date with the iPhones.";prefs.edit().remove("photo-sync-after").apply();return true;}
        catch(Exception e){
            boolean schema=PhotoRecords.missingType(e.getMessage());after=now+(schema?TraceSync.SCHEMA_BACKOFF_MS:TraceSync.ERROR_BACKOFF_MS);
            prefs.edit().putLong("photo-sync-after",after).apply();photos=(schema?"iCloud isn’t set up for pictures yet. ":"Couldn’t update the pictures. ")+"Next try at "+Ui.date(after,"h:mm a")+".";return false;
        }
    }
    private void syncPhotosOnce() throws Exception {
        Map<String,PhotoRecords.Stored> local=RiderPhotos.index(app);
        for(String rider:Household.own()){
            JSONObject res;
            try{res=post("query",new JSONObject(PhotoRecords.queryBody(rider)));}
            catch(CloudError e){
                throw e;
            }
            PhotoRecords.Photo newest=PhotoRecords.newest(res.toString(),rider);
            switch(PhotoRecords.plan(newest,local.get(rider))){
                case DOWNLOAD:
                    byte[] jpeg=download(PhotoRecords.assetUrl(newest.downloadUrl,rider+".jpg"));
                    if(jpeg==null)throw new IOException("Profile photo could not be downloaded");
                    RiderPhotos.store(app,rider,jpeg,newest);
                    break;
                case REMOVE:RiderPhotos.remove(app,rider,newest);break;
                default:break;
            }
        }
    }
    /** The photo at CloudKit's signed asset link (no request signing needed), or null unless it's a plausible JPEG. */
    private static byte[] download(String url) throws IOException {
        if(url==null)return null;
        HttpURLConnection c=(HttpURLConnection)new URL(url).openConnection();
        try{
            c.setConnectTimeout(15000);c.setReadTimeout(30000);c.setInstanceFollowRedirects(true);
            if(c.getResponseCode()!=200)return null;
            ByteArrayOutputStream out=new ByteArrayOutputStream();byte[] buf=new byte[16384];int n;
            try(InputStream in=c.getInputStream()){
                while((n=in.read(buf))>0){out.write(buf,0,n);if(out.size()>PhotoRecords.MAX_BYTES)return null;}
            }
            byte[] bytes=out.toByteArray();
            return PhotoRecords.isJpeg(bytes,bytes.length)?bytes:null;
        }finally{c.disconnect();}
    }

    // ---- Record mapping (field names shared with the iPhone/Watch app) ----
    private static JSONObject typed(Object value,String type) throws JSONException {return new JSONObject().put("value",value).put("type",type);}
    private static JSONObject op(JSONObject record) throws JSONException {return new JSONObject().put("operationType","forceReplace").put("record",record);}
    private JSONObject toCloud(JSONObject r) throws JSONException {
        JSONObject f=new JSONObject();
        f.put("rider",typed(r.optString("rider"),"STRING"));f.put("mode",typed(r.optString("mode","free"),"STRING"));
        f.put("title",typed(r.optString("title","Free ride"),"STRING"));
        if(r.has("class_url"))f.put("classUrl",typed(r.optString("class_url"),"STRING"));
        f.put("completedAt",typed(r.optLong("completed_at_ms",0),"TIMESTAMP"));
        f.put("durationMs",typed(r.optLong("duration_ms"),"INT64"));f.put("measuredMs",typed((long)r.optDouble("measured_ms",0),"INT64"));
        f.put("pedalingMs",typed(r.optLong("pedaling_ms",0),"INT64"));
        for(String[] k:new String[][]{{"work_joules","workJoules"},{"distance_m","distanceMeters"},{"average_cadence","averageCadence"},{"max_watts","maxWatts"}}){
            double v=r.optDouble(k[0],0);f.put(k[1],typed(Double.isFinite(v)?v:0,"DOUBLE"));
        }
        // Heart summary as one JSON field: ms heard, average, peak, the max used for zones, and ms in zones 1–5.
        if(r.optLong("heart_ms",0)>0){
            JSONObject h=new JSONObject().put("ms",r.optLong("heart_ms")).put("avg",r.optLong("average_heart")).put("max",r.optLong("max_heart"));
            if(r.has("zone_ms")){h.put("zoneMax",r.optInt("zone_max_heart"));h.put("zones",r.optJSONArray("zone_ms"));}
            if(ChartZones.SOURCE.equals(r.optString("zone_source")))h.put("zoneSource",ChartZones.SOURCE);
            f.put("heart",typed(h.toString(),"STRING"));
        }else if(Household.estimatedPoints(r)>0){
            f.put("heart",typed(new JSONObject().put(RaceCredit.FIELD,Household.estimatedPoints(r)).toString(),"STRING"));
        }
        f.put("deleted",typed(0,"INT64"));f.put("source",typed("bike","STRING"));
        return new JSONObject().put("recordType","Ride").put("recordName",r.optString("id")).put("fields",f);
    }
    private static JSONObject deletion(String id,JSONObject cloud) throws JSONException {
        JSONObject f=new JSONObject().put("deleted",typed(1,"INT64")).put("rider",typed(stringField(cloud,"rider"),"STRING"));
        return new JSONObject().put("recordType","Ride").put("recordName",id).put("fields",f);
    }
    /** Converts a cloud ride into the bike's saved-ride format; rejects anything that isn't a plausible ride of this home. */
    private static JSONObject fromCloud(String id,JSONObject c) throws JSONException {
        String rider=stringField(c,"rider");long duration=longField(c,"durationMs"),at=longField(c,"completedAt");
        if(!Household.own().contains(rider) || duration<1000 || duration>86400000)return null;
        JSONObject r=new JSONObject();r.put("id",id);r.put("rider",rider);r.put("duration_ms",duration);
        long measured=longField(c,"measuredMs");double work=doubleField(c,"workJoules");
        r.put("measured_ms",measured);r.put("work_joules",work);r.put("pedaling_ms",longField(c,"pedalingMs"));
        r.put("average_watts",measured>0?work*1000/measured:0);r.put("average_cadence",doubleField(c,"averageCadence"));
        r.put("max_watts",doubleField(c,"maxWatts"));r.put("distance_m",doubleField(c,"distanceMeters"));
        r.put("completed_at_ms",at);r.put("mode",stringField(c,"mode").isEmpty()?"free":stringField(c,"mode"));
        r.put("title",stringField(c,"title").isEmpty()?"Free ride":stringField(c,"title"));
        if(!stringField(c,"classUrl").isEmpty())r.put("class_url",stringField(c,"classUrl"));
        if(work>0)r.put("calories_kcal",Math.round(Effort.calories(work)));
        long credit=RaceCredit.fromCloud(stringField(c,"heart"),duration);
        if(credit>0 && "bike".equals(stringField(c,"source")))r.put(RaceCredit.LOCAL,credit);
        try{
            JSONObject h=new JSONObject(stringField(c,"heart").isEmpty()?"{}":stringField(c,"heart"));
            long heard=Math.max(0,Math.min(duration,h.optLong("ms")));
            if(heard>0 && Effort.validHeart(h.optDouble("avg"))){
                r.put("heart_ms",heard);r.put("average_heart",h.optLong("avg"));r.put("max_heart",h.optLong("max"));
                JSONArray z=h.optJSONArray("zones");
                if(z!=null && z.length()==5 && Effort.validMax(h.optInt("zoneMax"))){
                    r.put("zone_ms",z);r.put("zone_max_heart",h.optInt("zoneMax"));
                    if(ChartZones.SOURCE.equals(h.optString("zoneSource")))r.put("zone_source",ChartZones.SOURCE);
                }
            }
        }catch(JSONException ignored){}
        r.put("date",at>0?Ui.date(at,"MMM d, yyyy h:mm a"):"");r.put("restored_from_icloud",true);
        return r;
    }
    private static Object value(JSONObject record,String field){
        JSONObject f=record==null?null:record.optJSONObject("fields");JSONObject v=f==null?null:f.optJSONObject(field);return v==null?null:v.opt("value");
    }
    private static long longField(JSONObject r,String f){Object v=value(r,f);return v instanceof Number?((Number)v).longValue():0;}
    private static double doubleField(JSONObject r,String f){Object v=value(r,f);double d=v instanceof Number?((Number)v).doubleValue():0;return Double.isFinite(d)?d:0;}
    private static String stringField(JSONObject r,String f){Object v=value(r,f);return v instanceof String?(String)v:"";}

    // ---- CloudKit Web Services ----
    private Map<String,JSONObject> queryAll(String type) throws Exception {
        LinkedHashMap<String,JSONObject> out=new LinkedHashMap<>();String marker=null;
        do{
            JSONObject body=new JSONObject().put("query",new JSONObject().put("recordType",type)).put("resultsLimit",200);
            if(marker!=null)body.put("continuationMarker",marker);
            JSONObject res;
            try{res=post("query",body);}
            catch(CloudError e){
                // Before the schema exists, development CloudKit creates record types on first upload.
                if(e.getMessage().contains("Did not find record type"))return out;
                throw e;
            }
            checkRecords(res);
            JSONArray records=res.optJSONArray("records");
            if(records!=null)for(int i=0;i<records.length();i++){JSONObject r=records.getJSONObject(i);out.put(r.getString("recordName"),r);}
            marker=res.has("continuationMarker")?res.optString("continuationMarker",null):null;
        }while(marker!=null && !marker.isEmpty() && out.size()<20000);
        return out;
    }
    private static void checkRecords(JSONObject res) throws CloudError {
        JSONArray records=res.optJSONArray("records");if(records==null)return;
        for(int i=0;i<records.length();i++){
            JSONObject r=records.optJSONObject(i);
            if(r!=null && r.has("serverErrorCode") && !"NOT_FOUND".equals(r.optString("serverErrorCode")))
                throw new CloudError("iCloud refused a record ("+r.optString("serverErrorCode")+"): "+r.optString("reason"));
        }
    }
    private JSONObject post(String operation,JSONObject body) throws Exception {
        byte[] bytes=body.toString().getBytes(StandardCharsets.UTF_8);
        String path=CloudKitAuth.subpath(container,environment,operation),date=CloudKitAuth.isoDate(System.currentTimeMillis());
        HttpURLConnection c=(HttpURLConnection)new URL(HOST+path).openConnection();
        try{
            c.setConnectTimeout(15000);c.setReadTimeout(30000);c.setDoOutput(true);c.setRequestMethod("POST");
            c.setRequestProperty("Content-Type","application/json");
            c.setRequestProperty("X-Apple-CloudKit-Request-KeyID",keyId);
            c.setRequestProperty("X-Apple-CloudKit-Request-ISO8601Date",date);
            c.setRequestProperty("X-Apple-CloudKit-Request-SignatureV1",CloudKitAuth.sign(key,date,bytes,path));
            try(OutputStream out=c.getOutputStream()){out.write(bytes);}
            int code=c.getResponseCode();
            String text;try(InputStream in=code>=400?c.getErrorStream():c.getInputStream()){text=in==null?"":readResponse(in);}
            if(code==401 || code==403)throw new CloudError("iCloud didn’t accept the bike’s key. Check the Key ID and container.");
            if(code>=400){
                String reason="";try{JSONObject e=new JSONObject(text);reason=e.optString("serverErrorCode")+" "+e.optString("reason");}catch(JSONException ignored){}
                if(reason.contains("not marked queryable") || reason.contains("indexable"))throw new CloudError(NOT_READY);
                throw new CloudError("iCloud error "+code+(reason.trim().isEmpty()?"":": "+reason.trim()));
            }
            return new JSONObject(text);
        }finally{c.disconnect();}
    }
    private static String readResponse(InputStream in) throws IOException {
        ByteArrayOutputStream result=new ByteArrayOutputStream();
        byte[] buf=new byte[8192];
        for(int n;(n=in.read(buf))!=-1;){
            if(result.size()+n>4000000)throw new IOException("Response too large");
            result.write(buf,0,n);
        }
        return result.toString("UTF-8");
    }
    /** The container lacks a record type or an index (docs/SETUP-ICLOUD.md, step 2). PhotoRecords.missingType knows this text: the next try is hours away then. */
    static final String NOT_READY="iCloud needs an update on the Mac (SETUP-ICLOUD.md, step 2)";
    static final class CloudError extends Exception {CloudError(String m){super(m);}}
}
