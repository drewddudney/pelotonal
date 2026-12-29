package app.homegym.bike;

import android.app.*;
import android.content.*;
import android.os.*;
import android.util.Log;
import org.json.*;
import java.util.*;

/**
 * Owns one household ride across the library, native player, Watch mode and Scenic rides. Also runs the Apple Watch link
 * (WatchBroadcast) whenever Ride Together runs and the link is on: RideApp starts it with the process (WatchLink), and it
 * keeps this service in the foreground, so it carries on whichever screen is in front.
 */
public final class RideService extends Service implements BikeTelemetry.Listener, HeartMonitor.Listener {
    /** Starts the service just for the watch link (WatchLink: process start, Bluetooth coming on). In-app explicit intents only. */
    static final String ACTION_WATCH="app.homegym.bike.action.WATCH_LINK";
    /** Starts the always-on service after a boot, an update (BootReceiver) or from the watchdog. In-app explicit intents only. */
    static final String ACTION_KEEP="app.homegym.bike.action.KEEP";
    /**
     * Whether Ride Together's process should stay up with nothing recording: the watch link is on (it broadcasts whenever it
     * can, and comes up by itself when Bluetooth does), or waking the bike is meant to bring Ride Together back (the wake
     * setting is on and Android lets it come back). The wake watcher only hears the screen while this process lives.
     */
    static boolean wanted(Context c){
        Household h=new Household(c.getSharedPreferences("household",MODE_PRIVATE));
        return h.watchLink() || (h.wakeOpen() && BikeHome.canComeBack(c));
    }
    /** Starts (or keeps) this service in the foreground when it's wanted: BootReceiver, the watchdog. No screen opens. */
    static void keep(Context c,String why){
        if(!wanted(c)){Log.i("RideKeeper","Not needed ("+why+"): the watch link and the wake return are both off");return;}
        try{c.startForegroundService(new Intent(c,RideService.class).setAction(ACTION_KEEP).putExtra("why",why));}
        catch(RuntimeException e){Log.w("RideKeeper","Couldn't start the ride service ("+why+")",e);}
    }
    /** The running service (main thread), for WatchLink's Bluetooth-off news. */
    static RideService running;
    interface Listener {void rideChanged();}
    interface PlayerControl {void playing(boolean value);}
    private PlayerControl playerControl;
    public final class LocalBinder extends Binder {RideService service(){return RideService.this;}}
    private final LocalBinder binder=new LocalBinder();
    final RideEngine engine=new RideEngine();
    final AutoResistance resistance=new AutoResistance();
    private final ArrayDeque<String> resistanceLog=new ArrayDeque<>();
    private String lastResistanceState="";
    private int resistanceCommands;
    private int reportedResistance=-1,reportedCurrentResistance=-1;
    private Object resistanceOwner;
    private ClassCuePlan classPlan;
    private boolean classPlaybackReady,classOver;
    /** The class of this ride has played to its end. */
    boolean classIsOver(){return classOver;}
    boolean downloadedClass(){return classUrl.startsWith("ridelibrary://class/");}
    boolean classAutoAvailable(){return downloadedClass() && resistanceOwner!=null && classPlan!=null;}
    private AutoSource followed=AutoSource.OWN;
    /** What Auto follows now: a track or a class only while it's there. */
    AutoSource autoSource(){
        return AutoSource.of(rideMode,armedMode,gameHost!=null && gameHost.hasTrack(SystemClock.elapsedRealtime()),downloadedClass() && resistanceOwner!=null && !classOver);
    }
    /** Brings the policy in line with it ({@link AutoSource#handOver}). */
    private AutoSource follow(){AutoSource now=autoSource();followed.handOver(resistance,now);followed=now;return now;}
    private final AutoSource.Sight sight=new AutoSource.Sight();
    private final Runnable resistanceTick=new Runnable(){public void run(){
        resistanceStep();
        clock.postDelayed(this,250);
    }};
    private final Handler clock=new Handler(Looper.getMainLooper());
    private final HashSet<Listener> listeners=new HashSet<>();
    private SharedPreferences prefs;
    /** A max heart rate that changes underneath the ride (iCloud bringing one back after a reset) sets its zones at once. */
    private final SharedPreferences.OnSharedPreferenceChangeListener maxHeartWatch=(p,key)->{
        if(this.house!=null && key!=null && (key.equals("max-heart:"+this.rider) || key.equals("health-max-heart:"+this.rider) || key.equals("typed-max-heart:"+this.rider))
            && this.engine.maxHeartRate!=this.house.zoneMaxHeart(this.rider))heartSettingsChanged();
    };
    private RideCheckpointStore checkpointStore;
    private int bootCount=-1;
    private String recoveryNotice="";
    private BikeTelemetry telemetry;
    GameHost gameHost;
    private PowerManager.WakeLock wake;
    volatile BikeTelemetry.Sample latest;
    String status="Connecting to bike…",rider="",rideMode="free",classTitle="",classUrl="",sessionId="",gameTitle="";
    int classMinutes;
    private boolean foreground;
    private int wakeTicks;
    private WatchBroadcast broadcast;
    String watchStatus="Apple Watch link is off";
    boolean watchProblem;
    /** QA package only: readings come from the instrumentation, never from a bike. */
    boolean simulatedReadings;
    /** The preview app's pictures: simulated readings without the words that say so on every page. */
    static boolean quietQa;
    /** Latest heart rate, for display; the engine does its own freshness accounting. */
    static final class Heart {
        final double bpm;final String source;final long at;
        Heart(double bpm,String source){this.bpm=bpm;this.source=source;at=SystemClock.elapsedRealtime();}
        boolean fresh(){return SystemClock.elapsedRealtime()-at<Effort.HEART_FRESH_MS;}
    }
    volatile Heart heart;
    String heartStatus="";
    private HeartMonitor strap;
    private Household house;
    private final Runnable retryWatch=()->{if(house!=null && house.watchLink() && broadcast==null)enableWatch(true);};
    /** History samples stay in their own files. The journal tracks which handoff owns their heart rate. */
    private RideTraceKeeper traces;
    // ---- Display only: what screens draw. Never saved, never checkpointed, never part of the ride's totals. ----
    int powerAt(int bucket){return traces==null?RideTrace.MISSING:traces.powerAt(sessionId,bucket);}
    int heartAt(int bucket){return traces==null?RideTrace.MISSING:traces.heartAt(sessionId,bucket);}
    /** Highest cadence seen while recording, since {@link #maxCadenceSinceMs} of ride time (0 = since the ride began). */
    double maxCadence;long maxCadenceSinceMs;
    private void resetDisplay(long sinceMs){maxCadence=0;maxCadenceSinceMs=sinceMs;}
    private final Runnable tick=new Runnable(){public void run(){
        engine.advance(SystemClock.elapsedRealtime());
        if(traces!=null)traces.tick(RideService.this);
        if(engine.active && ScreenSleep.idle())leftAlone();
        if(armedMode!=null || engine.active || engine.durationMs>0)lastUsedAt=SystemClock.elapsedRealtime();
        if(engine.active && (!wake.isHeld() || ++wakeTicks%60==0))wake.acquire(120000);
        checkpoint(false);changed();
        if(broadcast!=null){broadcast.publish(latest);nowPlaying();}
        heartLog();
        if(foreground)notification();
        clock.postDelayed(this,1000);
    }};
    @Override public void onCreate(){
        super.onCreate();running=this;prefs=getSharedPreferences("household",MODE_PRIVATE);rider=Household.current(prefs);
        Log.i("RideKeeper","Ride service started in process "+android.os.Process.myPid());
        wake=((PowerManager)getSystemService(POWER_SERVICE)).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"RideTogether:ride");wake.setReferenceCounted(false);
        checkpointStore=new RideCheckpointStore(this);
        try{bootCount=android.provider.Settings.Global.getInt(getContentResolver(),android.provider.Settings.Global.BOOT_COUNT,-1);}catch(RuntimeException ignored){}
        {
            JSONObject s=readCheckpoint(this,prefs);
            String savedRider=s.optString("rider",rider);if(Household.riders().contains(savedRider))rider=savedRider;
            boolean saved=RideRecovery.wasSaved(s.optString("session_id"),prefs.getString("history","[]"));
            if(saved){
                ended=BlePackets.RIDE_SAVED;endedAt=SystemClock.elapsedRealtime();endedRider=rider;
                endedSession=BlePackets.sessionHash(s.optString("session_id"));endedSeconds=s.optLong("duration_ms")/1000;
                endedMode=BlePackets.rideMode(s.optString("mode","free"),!s.optString("class_url").isEmpty());
                recoveryNotice="Your ride was already saved";
                s=new JSONObject(); // History was committed before the interruption; never reopen its old checkpoint.
            }else if(s.optInt("boot_count",-1)==bootCount && bootCount>=0){
                long at=s.optLong("ended_at_elapsed_ms",-1),now=SystemClock.elapsedRealtime();
                if(at>=0 && now>=at && now-at<ENDED_SHOWN_MS){
                    ended=s.optInt("ended_status");endedAt=at;endedRider=s.optString("ended_rider");
                    endedSession=s.optLong("ended_session");endedSeconds=s.optLong("ended_seconds");endedMode=s.optInt("ended_mode");
                }
            }
            engine.restore(s.optLong("duration_ms"),(long)s.optDouble("measured_ms"),s.optLong("pedaling_ms"),s.optDouble("work_joules",0),s.optDouble("cadence_integral",0),s.optDouble("max_watts",0),s.optDouble("distance_m",0));
            JSONArray z=s.optJSONArray("zone_ms");long[] zones=new long[5];for(int i=0;z!=null && i<Math.min(5,z.length());i++)zones[i]=z.optLong(i);
            engine.restoreHeart(s.optLong("heart_ms"),s.optDouble("heart_integral",0),s.optDouble("max_heart",0),zones);
            classTitle=s.optString("class_title");classUrl=s.optString("class_url");classMinutes=s.optInt("class_minutes");rideMode=s.optString("mode","free");sessionId=s.optString("session_id");gameTitle=s.optString("game_title");
            if(engine.durationMs==0 && !s.optBoolean("active") && !classUrl.isEmpty()){forgetClass();rideMode="free";} // it was only looked at: the next ride isn't its
            pausedByUser=s.optBoolean("paused_by_user");simulatedReadings=BuildFlags.QA && s.optBoolean("qa_simulated");
            boolean knownSession=!sessionId.isEmpty();
            if((engine.durationMs>0 || s.optBoolean("active")) && !knownSession)sessionId=UUID.randomUUID().toString();
            traces=new RideTraceKeeper(this,s);
            if(!sessionId.isEmpty() && !rider.equals(savedRider)){
                engine.clearHeartTotals();
                traces.heartStartsOver(sessionId);
            }
            boolean recovered=knownSession && RideRecovery.resumeIfRecent(engine,s.optBoolean("active"),pausedByUser,
                s.optInt("boot_count",-1),s.optLong("at_elapsed_ms",-1),bootCount,SystemClock.elapsedRealtime());
            if(engine.durationMs>0 || recovered)recoveryNotice=recovered?"Ride recovered · still recording":pausedByUser?"Your paused ride was recovered":"Ride recovered · tap Resume when you’re ready";
            prefs.edit().putString("rider",rider).apply();
        }
        resetDisplay(engine.durationMs); // a restored ride's maxima start here, and say so
        NotificationChannel channel=new NotificationChannel("ride","Ride recording",NotificationManager.IMPORTANCE_LOW);
        ((NotificationManager)getSystemService(NOTIFICATION_SERVICE)).createNotificationChannel(channel);
        WatchLinkLog.init(this);WatchLinkLog.line("ride service started in process "+android.os.Process.myPid());
        house=new Household(prefs);strap=new HeartMonitor(this,this);heartSettingsChanged();prefs.registerOnSharedPreferenceChangeListener(maxHeartWatch);
        gameHost=BuildFlags.EXTRAS.host(this);if(gameHost!=null)gameHost.prepare();
        telemetry=new BikeTelemetry(this,this);if(!simulatedReadings)telemetry.start();
        checkpoint(); // Migrate the legacy checkpoint and retire an already-saved session before the first UI callback.
        if(engine.active){startForegroundService(new Intent(this,RideService.class).setAction(ACTION_KEEP));promote();wake.acquire(120000);}
        watchResistancePackage();
        clock.post(tick);clock.post(resistanceTick);
        if(house.watchLink())enableWatch(true); // the watch link runs whenever Ride Together does
        UpdateLink.start(this); // new versions from the Mac, on the home Wi-Fi (installed only with a tap, never mid-ride)
    }
    @Override public IBinder onBind(Intent intent){return binder;}
    @Override public int onStartCommand(Intent intent,int flags,int id){
        lastStartId=id;
        // Started in the foreground for the watch link: foreground first, as Android requires, even if the link can't start.
        if(intent!=null && ACTION_WATCH.equals(intent.getAction())){promote();if(house.watchLink())enableWatch(true);}
        // Kept alive (boot, update, watchdog) or restarted by Android after the process ended (sticky: no intent): the same.
        if(intent==null || ACTION_KEEP.equals(intent.getAction())){
            promote();
            Log.i("RideKeeper","Ride service up ("+(intent==null?"restarted after the process ended":intent.getStringExtra("why"))+", pid "+android.os.Process.myPid()+")");
            if(house.watchLink())enableWatch(true);
        }
        if(intent!=null && "pause".equals(intent.getAction()))userPause();
        else if(intent!=null && "resume".equals(intent.getAction()))userResume(rideMode);
        if(engine.durationMs>0 || engine.active || broadcast!=null || keepAlive())promote();else stopIfIdle();
        // Sticky: if Android ends the process (a crash, memory), it restarts this service, and with it the process and the
        // wake watcher, without anyone opening the app.
        return START_STICKY;
    }
    @Override public boolean onUnbind(Intent intent){stopIfIdle();return true;}
    void addListener(Listener l){listeners.add(l);l.rideChanged();}
    void removeListener(Listener l){listeners.remove(l);}
    void attachPlayer(PlayerControl control){playerControl=control;}
    void detachPlayer(PlayerControl control){if(playerControl==control)playerControl=null;}
    /** A pause the rider chose; pedaling then won't resume the ride until they tap resume. */
    void userPause(){pausedByUser=true;if(playerControl!=null){engine.advance(SystemClock.elapsedRealtime());checkpoint();playerControl.playing(false);}else pause();}
    void userResume(String mode){if(playerControl!=null)playerControl.playing(true);else resume(mode);}

    /**
     * Nobody has pedaled or touched the bike for a while (IdleRules): the ride stops counting. Pedaling picks it up again, but not Auto:
     * whoever gets on now may be somebody else, and the motor turns for nobody who hasn't tapped Auto.
     */
    private void leftAlone(){
        Log.i("RideKeeper","Left alone: ride paused");WatchLinkLog.line("Ride paused: nobody has been on the bike for a while");
        userPause();if(engine.active)pause(); // a player that isn't ready leaves it counting
        pausedByUser=false;manualResistance();
    }

    // ---- Auto-start: rides begin when pedaling starts (or on Start), never just because a screen opened ----
    private final AutoStart autoStart=new AutoStart();
    private String armedMode,armedTitle="";
    boolean pausedByUser;
    /** Main-thread guard while a DS runtime reports its own already-applied pause. */
    boolean gamePauseEcho;
    /** Rides that pedaling started (or picked up after a while) on its own, when the latest did and whether it was a resume: screens show "Riding as" for it. */
    int autoStarts;long autoStartAt;boolean autoResumed;
    private long pausedAt; // 0 until this service pauses a ride, so a ride restored after a restart counts as long paused
    /** Last time a ride was unfinished or one of the app's screens was in front (process-wide, -1 since launch): "Who's riding?" uses it. */
    static long lastUsedAt=-1;
    /** The visible screen says what a ride started now would be: "free", "game", "watch" (with its title) or "class". */
    void arm(String mode,String title){
        if(!Household.riders().contains(rider))return;
        if(!mode.equals(armedMode) || !(title==null?"":title).equals(armedTitle))autoStart.reset();
        armedMode=mode;armedTitle=title==null?"":title;
    }
    /** The screen went away; pedaling with the app in the background never starts a ride. */
    void disarm(String mode){if(mode==null || mode.equals(armedMode)){armedMode=null;autoStart.reset();}}
    String armedMode(){return armedMode;}
    /** Starts or resumes the current cycling session for the armed screen. */
    boolean startArmed(){
        if(!Household.riders().contains(rider))return false;
        if(armedMode==null)return false;
        if(armedMode.equals("watch") || armedMode.equals("game") || armedMode.equals("scenic"))return startLabeled(armedMode,armedTitle);
        if(engine.durationMs>0 || engine.active){userResume(rideMode);return true;}
        userResume(armedMode);return true;
    }
    private void autoStartCheck(BikeTelemetry.Sample s){
        boolean waiting=armedMode!=null && !engine.active && (engine.durationMs==0 || !pausedByUser) && house!=null && house.autoStart();
        if(!waiting){autoStart.watch(SystemClock.elapsedRealtime(),s.fresh(),s.cadence);return;}
        if(autoStart.update(SystemClock.elapsedRealtime(),s.fresh(),s.cadence)){
            autoStart.reset();long now=SystemClock.elapsedRealtime();boolean fresh=engine.durationMs==0;
            if(startArmed() && engine.active && RiderRules.announce(fresh,now-pausedAt)){autoStarts++;autoStartAt=now;autoResumed=!fresh;}
        }
    }
    private void changed(){watchState();for(Listener l:new ArrayList<>(listeners))l.rideChanged();}
    @Override public void sample(BikeTelemetry.Sample s){
        latest=s;long now=SystemClock.elapsedRealtime();
        String hardwareProblem=s.hardware==null?"Bike data unavailable":s.hardware.problem(now);
        if(!hardwareProblem.isEmpty())resistance.fault(hardwareProblem+" · Auto stopped");
        if(!s.fresh()){status=hardwareProblem.isEmpty()?"Waiting for fresh bike packets":hardwareProblem;engine.clearSample(now);changed();return;}
        status="Bike connected";engine.sample(now,s.watts,s.cadence);
        if(IdleRules.pedaling(true,s.cadence))ScreenSleep.used();
        // Encoder and target changes are processed on every packet, before any timer can propose another command.
        resistanceStep();
        if(traces!=null)traces.bike(this,s);
        if(engine.active && s.cadence>=0 && s.cadence<=250)maxCadence=Math.max(maxCadence,s.cadence);
        if(resistance.enabled && (s.resistance!=reportedResistance || s.currentResistance!=reportedCurrentResistance)){
            reportedResistance=s.resistance;reportedCurrentResistance=s.currentResistance;resistanceDiagnostic("readback",s);
        }
        autoStartCheck(s);changed();
    }
    @Override public void status(String s){if(!s.equals("Bike connected"))resistance.fault(s+" · Auto stopped");status=s;if(!s.equals("Bike connected")){latest=null;engine.clearSample(SystemClock.elapsedRealtime());}changed();}
    boolean chooseRider(String name){
        if(engine.active || engine.durationMs>0 || !Household.riders().contains(name))return false;
        resistance.reset();resistanceOwner=null;rider=name;forgetClass();gameTitle="";prefs.edit().putString("rider",name).apply();
        heart=null;heartStatus="";engine.clearHeart(SystemClock.elapsedRealtime());heartSettingsChanged();checkpoint();changed();return true;
    }
    /** Called on the main thread between rides. Never attribute the last wearer's heart rate or end to a new slot. */
    void watchAssignmentChanged(){
        if(engine.active || engine.durationMs>0)return;
        ended=0;endedRider="";endedAt=0;
        heart=null;heartStatus="";engine.clearHeart(SystemClock.elapsedRealtime());heartSettingsChanged();changed();
    }
    /** Hands the unfinished ride (active or paused) to the other rider. Its heart rate came from the first rider's watch or strap, so that starts over. */
    boolean switchRiderOfRide(String name){
        if(!(engine.active || engine.durationMs>0) || name.equals(rider) || !Household.riders().contains(name))return false;
        resistance.reset();resistanceOwner=null;rider=name;prefs.edit().putString("rider",name).apply();
        heart=null;heartStatus="";engine.clearHeartTotals();
        if(traces!=null)traces.heartStartsOver(sessionId);
        heartSettingsChanged();checkpoint();changed();return true;
    }
    /** A class of the library ({@link Extras}) is what's ridden now. */
    boolean selectDownloadedClass(String id,String title,int seconds){
        if(!ClassCuePlan.validId(id))return false;
        String url="ridelibrary://class/"+id;
        if(!url.equals(classUrl)){resistance.stopSource("New class · Auto starts off");resistanceOwner=null;classPlan=null;classPlaybackReady=false;}
        if(classUrl.isEmpty() && (engine.active || engine.durationMs>0)){beforeClass=rideMode;beforeClassTitle=gameTitle;classFrom=engine.durationMs;}
        classOver=false;classTitle=title;classUrl=url;classMinutes=seconds/60;gameTitle="";rideMode="class";resistance.profile="class";checkpoint();changed();return true;
    }
    private void forgetClass(){classTitle="";classUrl="";classMinutes=0;classFrom=-1;}
    /** What the ride was called when a class joined it, and at what time of the ride (-1: none did, or before this process). */
    private String beforeClass="free",beforeClassTitle="";
    private long classFrom=-1;
    /** The player of this class has gone: {@code closed}, or only behind a dark screen or another app ({@link RiderRules#classGoes}). */
    void classLeft(String url,boolean closed){
        boolean ride=engine.active || engine.durationMs>0;
        if(!RiderRules.classGoes(url,classUrl,resistanceOwner!=null,ride,closed,classFrom,engine.durationMs))return;
        forgetClass();rideMode=ride?beforeClass:"free";gameTitle=ride?beforeClassTitle:"";checkpoint();changed();
    }
    void classResistanceAttach(Object owner,ClassCuePlan plan){
        if(owner==null || !downloadedClass() || plan!=null && !classUrl.equals("ridelibrary://class/"+plan.id))return;
        if(resistanceOwner!=owner){resistance.stopSource("Class Auto starts off");classPlaybackReady=false;}
        resistanceOwner=owner;classPlan=plan;follow();
    }
    /** {@code position} in the video, {@link Long#MAX_VALUE} once it has played to its end. After the last cue Auto is the rider's own. */
    void classResistancePosition(Object owner,long position,boolean ready){
        if(owner!=resistanceOwner || !downloadedClass())return;
        ClassCuePlan.Band band=classPlan==null?null:classPlan.at(position);
        classOver=position>=(classPlan==null?Long.MAX_VALUE:classPlan.end);classPlaybackReady=ready && band!=null;
        if(follow()==AutoSource.LESSON){
            if(classPlaybackReady)resistance.request(band.resistanceLow,band.resistanceHigh,"instructor cues",SystemClock.elapsedRealtime());else resistance.withdraw();
        }
        resistanceStep();
    }
    void classResistanceGone(Object owner){
        if(owner!=resistanceOwner)return;
        classPlaybackReady=false;classPlan=null;resistanceOwner=null;resistance.stopSource("Class closed · Auto stopped");resistanceStep();changed();
    }
    /**
     * Starts (or resumes) a recorded ride labelled by an activity, such as "Watching Hulu" (mode "watch") or a game.
     * Activity changes keep the same session ID, elapsed time and accumulated workout metrics.
     */
    boolean startLabeled(String mode,String title){
        if(!Household.riders().contains(rider))return false;
        if(engine.active || engine.durationMs>0){
            if(!mode.equals("class"))forgetClass();
            rideMode=mode;gameTitle=title;checkpoint();changed();resume(mode);return true;
        }
        forgetClass();gameTitle=title;resume(mode);return true;
    }
    void resume(String mode){
        if(!Household.riders().contains(rider))return;
        if(!engine.active && engine.durationMs==0){
            if(mode.equals("class")){beforeClass="free";beforeClassTitle="";classFrom=0;}else forgetClass(); // one that was only opened, or belonged to the last ride
            if(mode.equals("free") || mode.equals("class"))gameTitle="";
            sessionId=UUID.randomUUID().toString();rideMode=classUrl.isEmpty()?mode:"class";resetDisplay(0);
        }
        pausedByUser=false;
        if(!engine.active){
            ScreenSleep.used();
            startForegroundService(new Intent(this,RideService.class));promote();engine.resume(SystemClock.elapsedRealtime());
            if(!wake.isHeld())wake.acquire(120000);checkpoint();changed();
        }
    }
    void pause(){resistance.suspend("Ride paused · no commands");if(engine.active)pausedAt=SystemClock.elapsedRealtime();engine.pause(SystemClock.elapsedRealtime());if(wake.isHeld())wake.release();checkpoint();changed();if(foreground)notification();}
    boolean discard(){return finishRide(BlePackets.RIDE_DISCARDED);}
    /** Ends the unfinished ride, saved (saveRide, once written) or discarded; the watch link reports which, for that session. */
    private boolean finishRide(int how){
        if(!engine.active && engine.durationMs==0 && sessionId.isEmpty())return true;
        pause();
        long now=SystemClock.elapsedRealtime(),session=BlePackets.sessionHash(sessionId),seconds=engine.durationMs/1000;
        int mode=BlePackets.rideMode(rideMode,!classUrl.isEmpty());
        try{
            JSONObject terminal=checkpointState();
            terminal.remove(RideTraceKeeper.HANDOFF_ID);
            for(String key:new String[]{"duration_ms","measured_ms","pedaling_ms","work_joules","cadence_integral","max_watts","distance_m","heart_ms","heart_integral","max_heart"})terminal.put(key,0);
            terminal.remove("zone_ms");terminal.remove("class_title");terminal.remove("class_url");terminal.remove("class_minutes");terminal.remove("game_title");
            terminal.put("active",false);terminal.put("paused_by_user",false);terminal.put("session_id","");terminal.put("mode","free");
            terminal.put("ended_status",how);terminal.put("ended_at_elapsed_ms",now);terminal.put("ended_rider",rider);
            terminal.put("ended_session",session);terminal.put("ended_seconds",seconds);terminal.put("ended_mode",mode);
            String json=terminal.toString();boolean persisted=checkpointStore.commit(json);
            // A saved ride is already durable in history. A discard has no history row, so its terminal journal must succeed.
            if(!persisted && how==BlePackets.RIDE_DISCARDED){changed();return false;}
            prefs.edit().putString("checkpoint",json).apply();
        }catch(JSONException failure){return false;}
        ended=how;endedAt=now;endedRider=rider;endedSession=session;endedSeconds=seconds;endedMode=mode;
        autoStart.rideEnded(); // the pedals are still turning: the next ride waits until they stop
        if(listeners.isEmpty())disarm(null); // ended from the watch behind another app: no screen of ours would show the next one
        MusicPlayer.workoutEnded(); // every way a workout ends meets here: the music pauses, and nothing plays it again by itself
        resistance.reset();resistanceLog.clear();resistanceCommands=0;resistanceOwner=null;pausedByUser=false;engine.reset();resetDisplay(0);
        forgetClass();sessionId="";rideMode="free";gameTitle="";changed();stopIfIdle();return true;
    }
    boolean saveRide(){
        pause();if(engine.durationMs==0)return false;
        synchronized(Household.LOCK){try{
            JSONArray all=house.forAppend(sessionId);
            if(all==null)return finishRide(BlePackets.RIDE_SAVED);
            JSONObject r=new JSONObject();r.put("id",sessionId);r.put("rider",rider);r.put("duration_ms",engine.durationMs);r.put("work_joules",engine.workJoules);
            r.put("measured_ms",engine.measuredMs);r.put("pedaling_ms",engine.pedalingMs);r.put("average_watts",engine.averageWatts());r.put("average_cadence",engine.averageCadence());r.put("max_watts",engine.maxWatts);r.put("distance_m",engine.distanceMeters);
            r.put("calories_kcal",Math.round(engine.calories()));
            if(engine.heartMs>0){
                r.put("heart_ms",engine.heartMs);r.put("average_heart",Math.round(engine.averageHeart()));r.put("max_heart",Math.round(engine.maxHeart));
                if(engine.maxHeartRate>0){JSONArray z=new JSONArray();for(long ms:engine.zoneMs)z.put(ms);r.put("zone_ms",z);r.put("zone_max_heart",engine.maxHeartRate);}
            }
            r.put("auto_resistance_commands",resistanceCommands);r.put("resistance_diagnostics_file",sessionId+".log");r.put("resistance_diagnostics",new JSONArray(resistanceLog));
            r.put("completed_at_ms",System.currentTimeMillis());r.put("mode",rideMode);r.put("title",(simulatedReadings?"QA simulated · ":"")+(!classTitle.isEmpty()?classTitle:!gameTitle.isEmpty()?gameTitle:"Free ride"));
            if(simulatedReadings)r.put("qa_simulated",true);
            String traceFile=traces==null?null:traces.save(this,this);if(traceFile!=null)r.put("trace_file",traceFile);
            if(!classUrl.isEmpty())r.put("class_url",classUrl);
            r.put("date",java.text.DateFormat.getDateTimeInstance(java.text.DateFormat.MEDIUM,java.text.DateFormat.SHORT).format(new Date()));all.put(r);
            if(!prefs.edit().putString("history",all.toString()).commit())return false;
        }catch(JSONException e){return false;}}
        boolean finished=finishRide(BlePackets.RIDE_SAVED);CloudSync.get(this).requestSync();return finished;
    }
    // ---- Auto resistance: the only motor-command transport, restricted to the tested Bike+ service. ----
    // Asked per packet, per resistance tick and per phone-state push (10-15 times a second), so the answer is kept for a few
    // seconds. A change to the Peloton service package clears it at once (packageWatch), so Auto never commands a new version.
    private static final String RESISTANCE_PACKAGE="com.onepeloton.affernetservice";
    private long resistanceVersionValue=-1,resistanceVersionAt=-1;
    private android.content.BroadcastReceiver packageWatch;
    long resistanceVersion(){
        if(BuildFlags.QA && simulatedReadings)return AutoResistance.CHECKED_VERSION;
        long now=SystemClock.elapsedRealtime();
        if(resistanceVersionAt<0 || now-resistanceVersionAt>=5000 || now<resistanceVersionAt){resistanceVersionValue=queryResistanceVersion();resistanceVersionAt=now;}
        return resistanceVersionValue;
    }
    private long queryResistanceVersion(){
        if(!"titan".equals(android.provider.Settings.Global.getString(getContentResolver(),"peloton_platform")))return -1;
        try{return getPackageManager().getPackageInfo(RESISTANCE_PACKAGE,0).getLongVersionCode();}
        catch(android.content.pm.PackageManager.NameNotFoundException e){return -1;}
    }
    private void watchResistancePackage(){
        android.content.IntentFilter filter=new android.content.IntentFilter();
        for(String action:new String[]{Intent.ACTION_PACKAGE_ADDED,Intent.ACTION_PACKAGE_REPLACED,Intent.ACTION_PACKAGE_REMOVED,Intent.ACTION_PACKAGE_CHANGED,Intent.ACTION_PACKAGE_FULLY_REMOVED})filter.addAction(action);
        filter.addDataScheme("package");filter.addDataSchemeSpecificPart(RESISTANCE_PACKAGE,android.os.PatternMatcher.PATTERN_LITERAL);
        packageWatch=new android.content.BroadcastReceiver(){@Override public void onReceive(Context c,Intent i){resistanceVersionAt=-1;resistanceStep();}};
        registerReceiver(packageWatch,filter,null,clock);
    }
    boolean enableResistance(){
        if(!WakeWatcher.manualVisible())return false;
        AutoSource source=follow();if(source==AutoSource.NONE)return false;
        if(source==AutoSource.LESSON && !classAutoAvailable()){resistance.suspend("Verified class cues are not available · use Manual");return false;}
        if(resistanceVersion()!=AutoResistance.CHECKED_VERSION){resistance.enabled=false;resistanceStep();return false;}
        if(latest==null || latest.hardware==null || !latest.hardware.problem(SystemClock.elapsedRealtime()).isEmpty())return false;
        resistance.ceiling=house.resistanceCeiling(rider);
        resistance.choosePosition(latest.resistance,engine.durationMs);
        if(!resistance.enable())return false;
        resistanceStep();changed();return true;
    }
    void manualResistance(){resistance.manual();resistanceStep();changed();}
    /** Another app is in front, or the screen is dark ({@link AutoSource.Sight}). The resistance stays where it is: a note says so there, and the page once they're back. */
    private void autoOutOfSight(){
        if(resistance.enabled){resistance.fault(AutoWords.AWAY);android.widget.Toast.makeText(this,AutoWords.AWAY_NOW,android.widget.Toast.LENGTH_LONG).show();}
        else resistance.manual();
        changed();
    }
    void resistanceSettings(String profile,int hold,int work,int ceiling){
        resistance.profile=profile;follow();
        resistance.hold=Math.max(0,Math.min(100,hold));resistance.work=Math.max(0,Math.min(100,work));
        house.setResistanceCeiling(rider,ceiling);resistance.ceiling=house.resistanceCeiling(rider);
        resistance.suspend("Targets changed");resistanceStep();changed();
    }
    void gameResistance(Object owner,int lo,int hi,String reason){
        if(!"game".equals(rideMode) && !"game".equals(armedMode))return;
        if(resistanceOwner!=null && resistanceOwner!=owner)return;
        resistanceOwner=owner;resistance.profile="game";
        resistance.request(lo,hi,reason,SystemClock.elapsedRealtime());resistanceStep();changed();
    }
    void gameResistanceGone(Object owner){
        if(owner!=null && owner!=resistanceOwner)return;
        resistanceOwner=null;resistance.withdraw();resistanceStep();changed();
    }
    /**
     * The resistance state as the ride's diagnostics log it: the same JSON, byte for byte, that BridgeProtocol.resistanceState
     * wrote before the game bridge went ({"v":1,"t":"resistanceState","mode","target","ceiling","why"}).
     */
    String resistanceJson(){
        java.util.LinkedHashMap<String,Object> m=new java.util.LinkedHashMap<>();
        m.put("v",1);m.put("t","resistanceState");m.put("mode",resistance.mode);m.put("target",resistance.target<0?null:resistance.target);
        m.put("ceiling",house.resistanceCeiling(rider));m.put("why",resistance.why);return Json.stringify(m);
    }
    /** Whether Auto has only just taken over again after a turn of the knob: the screens say so while the chime is still in the ear. */
    boolean autoJustResumed(){return resistance.enabled && autoResumedAt>=0 && SystemClock.elapsedRealtime()-autoResumedAt<RESUME_NOTE_MS;}
    /** Auto following again after a knob turn is announced: the chime once, and the screens say so for a few seconds. */
    private static final long RESUME_NOTE_MS=5000;
    private int announcedResumes;
    private long autoResumedAt=-1;
    private void announceResume(){
        if(resistance.resumes==announcedResumes)return;
        announcedResumes=resistance.resumes;autoResumedAt=SystemClock.elapsedRealtime();
        Mixer.chime(this);
        Log.i("AutoResistance","Auto resumed after the knob returned to the range; announced");
    }
    private void resistanceStep(){
        // A reading or a game or class update can arrive before the next timer tick.
        if(sight.lost(WakeWatcher.manualVisible(),AutoWords.who(resistance),SystemClock.elapsedRealtime())){
            autoOutOfSight();
            return;
        }
        if(house==null || telemetry==null)return;
        AutoSource source=follow();
        resistance.ceiling=house.resistanceCeiling(rider);
        BikeTelemetry.Sample s=latest;long now=SystemClock.elapsedRealtime();
        int command=resistance.step(now,resistanceVersion(),engine.active,engine.durationMs,s==null?null:s.hardware,
            source==AutoSource.LESSON?classPlaybackReady:source!=AutoSource.TRACK || gameHost!=null && gameHost.resistanceReady());
        announceResume();
        if(command>=0){
            boolean sent=BuildFlags.QA && simulatedReadings; // QA commands are recorded, never sent to hardware.
            boolean superseded=false;
            if(!BuildFlags.QA && !simulatedReadings && s!=null && s.fresh() && engine.active
                    && resistance.enabled && resistanceVersion()==AutoResistance.CHECKED_VERSION){
                IBinder bike=telemetry.motorConnection(s);Parcel p=Parcel.obtain();
                try{
                    if(bike!=null){p.writeInterfaceToken(BikeTelemetry.ACTION);p.writeInt(command);
                        sent=bike.transact(7,p,null,IBinder.FLAG_ONEWAY);}
                    else superseded=telemetry.superseded(s);
                }catch(RemoteException | RuntimeException e){Log.w("AutoResistance","Resistance command failed",e);}
                finally{p.recycle();}
            }
            if(sent){resistanceCommands++;resistance.commandSent(command,now);}else if(superseded)resistance.commandSuperseded(now);else resistance.commandFailed();
            resistanceDiagnostic("command="+command+" sent="+sent,s);
        }
        String state=resistanceJson();
        if(!state.equals(lastResistanceState)){lastResistanceState=state;resistanceDiagnostic(state,s);changed();}
    }
    private void resistanceDiagnostic(String event,BikeTelemetry.Sample s){
        String line="rideMs="+engine.durationMs+" "+event+" requested="+resistance.lo+"-"+resistance.hi
            +" reportedTarget="+(s==null?"missing":s.resistance)+" current="+(s==null?"missing":s.currentResistance)
            +" packetAgeMs="+(s==null || s.receivedAt<0?-1:SystemClock.elapsedRealtime()-s.receivedAt)
            +" boardState="+(s==null || s.hardware==null?-1:s.hardware.frame.state);
        Log.i("AutoResistance",line);
        if(!sessionId.isEmpty()){
            java.io.File directory=new java.io.File(getFilesDir(),"resistance-diagnostics");
            if(directory.isDirectory() || directory.mkdirs()){
                try(java.io.FileOutputStream out=new java.io.FileOutputStream(new java.io.File(directory,sessionId+".log"),true)){
                    out.write((line+"\n").getBytes(java.nio.charset.StandardCharsets.UTF_8));
                }catch(java.io.IOException e){Log.w("AutoResistance","Could not save resistance diagnostics",e);}
            }
        }
        resistanceLog.addLast(line);while(resistanceLog.size()>240)resistanceLog.removeFirst();
    }
    private static JSONObject readCheckpoint(Context context,SharedPreferences prefs){
        String current=RideCheckpointStore.read(context);
        if(current!=null)try{return new JSONObject(current);}catch(JSONException failure){Log.w("RideKeeper","Workout journal is unreadable; trying the previous checkpoint",failure);}
        try{return new JSONObject(prefs.getString("checkpoint","{}"));}catch(JSONException failure){return new JSONObject();}
    }
    static boolean unfinishedCheckpoint(Context context){
        SharedPreferences prefs=context.getSharedPreferences("household",MODE_PRIVATE);JSONObject s=readCheckpoint(context,prefs);
        return (s.optLong("duration_ms")>0 || s.optBoolean("active")) && !RideRecovery.wasSaved(s.optString("session_id"),prefs.getString("history","[]"));
    }
    String takeRecoveryNotice(){String notice=recoveryNotice;recoveryNotice="";return notice;}
    String workoutStorageNotice(){return checkpointStore!=null && !checkpointStore.healthy?"A restart would lose this ride":"";}
    private void checkpoint(){checkpoint(true);}
    private boolean checkpoint(boolean critical){
        if(checkpointStore==null)return false;
        if(!critical && !engine.active)return true;
        try{
            String json=checkpointState().toString();
            boolean success=true;if(critical)success=checkpointStore.commit(json);else checkpointStore.write(json);
            // The atomic file is authoritative. The prefs copy is only a fallback for an unreadable file, so it's refreshed at
            // state transitions only: rewriting the whole household prefs file (history included) every second cost a
            // serialize-and-fsync of ~1.5 MB per tick during rides.
            if(critical)prefs.edit().putString("checkpoint",json).apply();return success;
        }catch(JSONException failure){Log.w("RideKeeper","Couldn't encode workout checkpoint",failure);return false;}
    }
    private JSONObject checkpointState()throws JSONException{
            long at=SystemClock.elapsedRealtime();engine.advance(at);
            JSONObject s=new JSONObject();s.put("duration_ms",engine.durationMs);s.put("measured_ms",engine.measuredMs);s.put("pedaling_ms",engine.pedalingMs);
            s.put("work_joules",engine.workJoules);s.put("cadence_integral",engine.cadenceIntegral);s.put("max_watts",engine.maxWatts);s.put("distance_m",engine.distanceMeters);
            if(engine.heartMs>0){s.put("heart_ms",engine.heartMs);s.put("heart_integral",engine.heartIntegral);s.put("max_heart",engine.maxHeart);JSONArray z=new JSONArray();for(long ms:engine.zoneMs)z.put(ms);s.put("zone_ms",z);}
            s.put("mode",rideMode);s.put("session_id",sessionId);if(!gameTitle.isEmpty())s.put("game_title",gameTitle);
            if(traces!=null)traces.checkpoint(s);
            if(!classUrl.isEmpty()){s.put("class_title",classTitle);s.put("class_url",classUrl);s.put("class_minutes",classMinutes);}
            s.put("schema",1);s.put("rider",rider);s.put("active",engine.active);s.put("paused_by_user",pausedByUser);
            s.put("boot_count",bootCount);s.put("at_elapsed_ms",at);if(BuildFlags.QA && simulatedReadings)s.put("qa_simulated",true);
            if(ended!=0){s.put("ended_status",ended);s.put("ended_at_elapsed_ms",endedAt);s.put("ended_rider",endedRider);s.put("ended_session",endedSession);s.put("ended_seconds",endedSeconds);s.put("ended_mode",endedMode);}
            return s;
    }
    /** The Control Center's switch: remembered, and the link starts or stops now. */
    void setWatchLink(boolean on){house.setWatchLink(on);enableWatch(on);}
    /** Starts or stops the watch link now. Where it can't start, watchStatus says why in plain words and watchProblem is set. */
    void enableWatch(boolean enabled){
        if(!enabled){clock.removeCallbacks(retryWatch);if(broadcast!=null)broadcast.stop();broadcast=null;watchStatus="Apple Watch link is off";watchProblem=false;changed();stopIfIdle();return;}
        if(broadcast!=null)return;
        if(!WatchLink.bluetoothOn(this)){watchStatus="Bluetooth is off";watchProblem=true;WatchLinkLog.line("watch link not started: "+watchStatus);changed();return;}
        watchStatus="Starting the watch link…";watchProblem=false;
        broadcast=new WatchBroadcast(this,new WatchBroadcast.Status(){
            public void update(String value){watchStatus=value;watchProblem=false;changed();}
            public void failed(String value){WatchLinkLog.line("watch link failed: "+value);if(broadcast!=null)broadcast.stop();broadcast=null;watchStatus=value;watchProblem=true;changed();stopIfIdle();}
            public void interrupted(String value){failed(value);clock.removeCallbacks(retryWatch);clock.postDelayed(retryWatch,3000);}
            public void heart(String device,int riderByte,int bpm){watchHeart(device,riderByte,bpm);}
            public void command(int cmd,int wearer,String device){watchCommand(cmd,wearer,device);}
            public void profile(String device,int wearer,int maxHeart){watchProfile(device,wearer,maxHeart);}
        });broadcast.start();if(broadcast==null)return;
        lastRideState=null;musicUpdates=new BlePackets.NowPlayingUpdates();nowPlaying();
        startForegroundService(new Intent(this,RideService.class));promote();changed();
    }
    /** Bluetooth went off under the link (WatchLink): it stops, says so, and comes back by itself when Bluetooth does. */
    void bluetoothOff(){
        clock.removeCallbacks(retryWatch);
        if(broadcast!=null)broadcast.stop();broadcast=null;
        if(house.watchLink()){watchStatus="Bluetooth is off";watchProblem=true;}
        changed();stopIfIdle();
    }
    // ---- Watch link v2 (WATCH-LINK.md): ride state and now playing to the watch, ride and music commands from it ----
    /** How long a finished ride stays "saved"/"discarded" on the link, so a watch that was away still ends that workout. */
    static final long ENDED_SHOWN_MS=10*60000L;
    private int ended,endedMode;private long endedAt,endedSession,endedSeconds;private String endedRider="";
    private byte[] lastRideState;private long lastRideStateAt;
    private BlePackets.NowPlayingUpdates musicUpdates;
    private String watchLabel(int slot){
        String wearer=Household.profiles().wearer(slot);
        return wearer.isEmpty()?"an unassigned watch":Ui.riderName(wearer)+"’s watch";
    }
    /** The ride state packet (C0DE0003) right now: the unfinished ride, the one just finished, or armed / none. */
    byte[] rideStatePacket(){
        long now=SystemClock.elapsedRealtime();
        int rider=Household.profiles().slot(this.rider);
        // The v2 packet has only two legal slots. Publish an idle state with no session for an unassigned rider.
        if(rider<0)return BlePackets.rideStatePacket(BlePackets.RIDE_NONE,0,BlePackets.MODE_FREE,0,0);
        int justEnded=ended!=0 && now-endedAt<ENDED_SHOWN_MS && endedRider.equals(this.rider)?ended:BlePackets.RIDE_NONE;
        int state=BlePackets.rideState(engine.active,engine.durationMs,justEnded,armedMode!=null);
        if(engine.active || engine.durationMs>0)return BlePackets.rideStatePacket(state,rider,BlePackets.rideMode(rideMode,!classUrl.isEmpty()),engine.durationMs/1000,BlePackets.sessionHash(sessionId));
        if(state==BlePackets.RIDE_SAVED || state==BlePackets.RIDE_DISCARDED)return BlePackets.rideStatePacket(state,rider,endedMode,endedSeconds,endedSession);
        return BlePackets.rideStatePacket(state,rider,armedMode==null?BlePackets.MODE_FREE:BlePackets.rideMode(armedMode,false),0,0);
    }
    /** Every change (armed, recording, paused, saved, discarded, rider) goes to the watch at once; the time every 5 s while recording. */
    private void watchState(){
        if(broadcast==null)return;
        byte[] now=rideStatePacket();long t=SystemClock.elapsedRealtime();
        boolean change=BlePackets.rideStateChanged(lastRideState,now);
        if(change || (engine.active && t-lastRideStateAt>=5000)){
            if(change)Log.i("WatchLink","Ride state for the watch: "+(now[1]&0xff)+" ("+rider+", mode "+(now[3]&0xff)+")");
            broadcast.publishRideState(now,true);lastRideState=now;lastRideStateAt=t;
        }else broadcast.publishRideState(now,false); // a read gets the current time
    }
    /** Now playing (C0DE0004) from Ride Together's music player, sent when it changes. */
    private void nowPlaying(){
        if(broadcast==null)return;
        MusicPlayer m=MusicPlayer.current();
        byte[] change=m==null?musicUpdates.change(false,false,null,null,null):
            musicUpdates.change(m.loaded(),m.playing,m.title,m.artist,m.service==null?"":m.service.name);
        if(change!=null)broadcast.publishNowPlaying(change);
    }
    /**
     * A watch command (C0DE0005), applied exactly as Ride Together's own controls would: Pause and Resume as the Ride bar's
     * button (userPause / userResume, which also pause or play the class video in step), End as the end-workout sheet's Save
     * (saveRide), Discard as its Discard (the watch has already asked twice). Music goes through the music player. Commands that don't fit the moment, and unknown ones, are ignored, and
     * so is everything from a watch that isn't the rider's own (a different wearer cannot end this ride).
     */
    void watchCommand(int cmd,int wearer,String device){
        int current=Household.profiles().slot(rider);
        if(!BlePackets.watchBelongsToRider(wearer,current)){
            String whose=watchLabel(wearer);
            String text="Ignored "+commandName(cmd)+" from "+whose+": the bike is set to "+Ui.riderName(rider);
            Log.i("WatchLink",text);WatchLinkLog.line(text+" ("+device+")");return;
        }
        boolean unfinished=engine.active || engine.durationMs>0;String did;
        MusicPlayer m=MusicPlayer.current();
        switch(cmd){
            case BlePackets.CMD_PAUSE:did=engine.active?"paused the ride":null;if(did!=null)userPause();break;
            case BlePackets.CMD_RESUME:did=unfinished && !engine.active?"resumed the ride":null;if(did!=null)userResume(rideMode);break;
            case BlePackets.CMD_END_SAVE:
                if(!unfinished){did=null;break;}
                if(saveRide()){did="ended and saved the ride";savedFromWatch++;}else{did="couldn’t save the ride (it stays paused)";notEnded();}
                break;
            case BlePackets.CMD_END_DISCARD:
                if(!unfinished){did=null;break;}
                if(discard()){did="ended and discarded the ride";discardedFromWatch++;}else{did="couldn’t discard the ride (it stays paused)";notEnded();}
                break;
            case BlePackets.CMD_MUSIC_TOGGLE:did=m!=null && m.loaded()?"toggled the music":null;if(did!=null)m.toggle();break;
            case BlePackets.CMD_MUSIC_NEXT:did=m!=null && m.canSkip()?"skipped to the next track":null;if(did!=null)m.next();break;
            case BlePackets.CMD_MUSIC_PREVIOUS:did=m!=null && m.canSkip()?"went back a track":null;if(did!=null)m.previous();break;
            default:did=null;
        }
        Log.i("WatchLink","Watch command "+cmd+": "+(did!=null?did:BlePackets.knownCommand(cmd)?"nothing to do right now":"unknown, ignored"));
        changed();
    }
    private static String commandName(int cmd){
        switch(cmd){
            case BlePackets.CMD_PAUSE:return "Pause";
            case BlePackets.CMD_RESUME:return "Resume";
            case BlePackets.CMD_END_SAVE:return "End";
            case BlePackets.CMD_END_DISCARD:return "Discard";
            case BlePackets.CMD_MUSIC_TOGGLE:return "Play/Pause";
            case BlePackets.CMD_MUSIC_NEXT:return "Next track";
            case BlePackets.CMD_MUSIC_PREVIOUS:return "Previous track";
            default:return "command "+cmd;
        }
    }
    /** Rides the watch's End saved (MainActivity shows them as its own Save would). */
    int savedFromWatch;
    /** Rides thrown away from the watch, after it asked twice. */
    int discardedFromWatch;
    /** Rides the watch wanted to end that couldn't be written: they stay paused, and what plays with them too. */
    int failedFromWatch;
    private void notEnded(){userPause();failedFromWatch++;}

    // ---- Heart rate: the rider's own Apple Watch (via the broadcast) or their Bluetooth strap ----
    private String mismatchLogged="";
    /**
     * Heart rate from a watch (C0DE0002): the rider's, but only from the rider's own watch. Another rider's watch in the room
     * is ignored (and logged once), so it never stands in for the rider's.
     */
    void watchHeart(String device,int riderByte,int bpm){
        int current=Household.profiles().slot(rider);
        if(!BlePackets.watchBelongsToRider(riderByte,current)){
            String label=watchLabel(riderByte);
            logMismatch(device+label+rider,"Ignoring heart rate from "+label+": the bike is set to "+Ui.riderName(rider));
            WatchLinkLog.dropped(bpm+" bpm from "+device+", "+label+": the bike is set to "+Ui.riderName(rider));return;
        }
        heartReading(Ui.riderName(rider)+"’s Apple Watch",bpm);
    }
    /**
     * A watch's wearer and their max heart rate from Apple Health (220 minus age; C0DE0006). Kept for that wearer, since
     * it's theirs whoever rides. It is the only max the zones use (they score the monthly race).
     */
    void watchProfile(String device,int wearer,int maxHeart){
        String who=Household.profiles().wearer(wearer);
        if(who.isEmpty() || !Effort.validMax(maxHeart))return;
        if(house.healthMaxHeart(who)==maxHeart)return;
        WatchLinkLog.line(Ui.riderName(who)+"’s Apple Watch ("+device+") says their max heart rate is "+maxHeart+" (Apple Health: 220 minus age)");
        house.setHealthMaxHeart(who,maxHeart);
        if(who.equals(rider))heartSettingsChanged();
    }
    private void logMismatch(String key,String text){if(!key.equals(mismatchLogged)){mismatchLogged=key;Log.i("WatchLink",text);}}
    private boolean heartWasFresh;
    /** Heart rate stopping and coming back, once each (RideHeart in the log). */
    private void heartLog(){
        boolean fresh=heartFresh();if(fresh==heartWasFresh)return;heartWasFresh=fresh;Heart h=heart;
        if(h==null)return;
        String text=fresh?"Heart rate back: "+Math.round(h.bpm)+" bpm from "+h.source:"Heart rate stopped: last "+Math.round(h.bpm)+" bpm from "+h.source+", "+(SystemClock.elapsedRealtime()-h.at)/1000+" s ago";
        Log.i("RideHeart",text);WatchLinkLog.line(text);
    }
    @Override public void heart(double bpm){heartReading(house.strapName(rider),bpm);}
    @Override public void strapStatus(String text){heartStatus=text;changed();}
    void heartReading(String source,double bpm){
        if(!Effort.validHeart(bpm)){WatchLinkLog.dropped(Math.round(bpm)+" bpm from "+source+" is outside 30–230");return;}
        WatchLinkLog.source(source);heart=new Heart(bpm,source);heartStatus="";engine.heart(SystemClock.elapsedRealtime(),bpm);changed();
    }
    boolean heartFresh(){Heart h=heart;return h!=null && h.fresh();}
    String workoutWatchNotice(){
        if(!engine.active || Household.profiles().slot(rider)<0)return "";
        if(!house.watchLink())return "Apple Watch link is off";
        if(broadcast==null || !broadcast.rideConnected())return "Apple Watch not connected";
        return "";
    }
    /** Re-reads the current rider's max heart rate and strap after a settings change. */
    void heartSettingsChanged(){
        engine.maxHeartRate=house.zoneMaxHeart(rider);
        String address=house.strapAddress(rider);if(address.isEmpty())heartStatus="";
        WatchLinkLog.line("heart settings for "+Ui.riderName(rider)+": "+(address.isEmpty()?"no strap, the Apple Watch only":"strap "+house.strapName(rider)+" ("+address+") and the Apple Watch, latest reading wins")+", max "+(engine.maxHeartRate<=0?"not set":engine.maxHeartRate+" (Apple Health)"));
        if(!simulatedReadings)strap.use(address);
        changed();
    }
    /** Emulator QA: a labelled synthetic heart rate through the normal path. Inert in household builds. */
    void qaHeart(double bpm){if(BuildFlags.QA){simulatedReadings=true;heartReading("QA simulated heart rate",bpm);}}
    /** Emulator QA: a watch's heart packet, through the same handler the Bluetooth callback uses. Inert in household builds. */
    void qaWatchHeart(String device,byte[] packet){if(!BuildFlags.QA)return;int[] h=BlePackets.watchHeart(packet);if(h!=null){simulatedReadings=true;watchHeart(device,h[0],h[1]);}}
    /** Emulator QA: a watch's command packet, parsed and applied as the Bluetooth callback does. Inert in household builds. */
    void qaWatchCommand(byte[] packet){if(!BuildFlags.QA)return;int[] cmd=BlePackets.watchCommand(packet);if(cmd!=null)watchCommand(cmd[0],cmd[1],"QA");}
    boolean watchEnabled(){return broadcast!=null;}
    /** Emulator QA: feeds a labelled synthetic reading through the normal sample path. Inert in household builds. */
    void qaSample(double watts,long cadence,int resistance){
        if(!BuildFlags.QA)return;
        simulatedReadings=true;telemetry.stop();
        BikeHardware.Frame frame=new BikeHardware.Frame(cadence,Math.round(watts*100),resistance,resistance,"26:10:16:0:0:0:1",0,0,0,0,0,false,false,true);
        sample(new BikeTelemetry.Sample(new BikeHardware.Snapshot(frame,SystemClock.elapsedRealtime(),0,true)));status="Simulated QA readings";changed();
    }
    private void promote(){foreground=true;notificationKey=null;startForeground(500,makeNotification());}
    /** What the posted notification shows, so the per-second tick reposts only when that changes. */
    private String notificationKey;private long notificationBase;
    private String notificationText(){
        if(engine.durationMs==0 && !engine.active)return broadcast!=null?"Bike metrics available to your watch":"Ready for your next ride";
        // While riding, the notification's chronometer counts the time, so the text itself stays put.
        return Ui.riderName(rider)+" · "+(engine.active?"Riding":"Paused · "+Ui.clock(engine.durationMs));
    }
    private Notification makeNotification(){
        PendingIntent open=PendingIntent.getActivity(this,0,new Intent(this,MainActivity.class),PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
        PendingIntent toggle=PendingIntent.getService(this,1,new Intent(this,RideService.class).setAction(engine.active?"pause":"resume"),PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
        String text=notificationText();long base=System.currentTimeMillis()-engine.durationMs;
        Notification.Builder b=new Notification.Builder(this,"ride").setSmallIcon(R.drawable.ic_notify).setContentTitle("Pelotonal")
            .setContentText(text).setContentIntent(open).setOngoing(true).setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PRIVATE);
        if(engine.active)b.setWhen(base).setShowWhen(true).setUsesChronometer(true);else b.setShowWhen(false);
        if(engine.durationMs>0 || engine.active)b.addAction(new Notification.Action.Builder(null,engine.active?"Pause":"Resume",toggle).build());
        notificationKey=text+"|"+engine.active;notificationBase=base;
        return b.build();
    }
    private void notification(){
        // A running chronometer drifts from the ride's own clock only when time isn't counted (a stall); re-anchor past 2 s.
        if((notificationText()+"|"+engine.active).equals(notificationKey) && (!engine.active || Math.abs(System.currentTimeMillis()-engine.durationMs-notificationBase)<2000))return;
        ((NotificationManager)getSystemService(NOTIFICATION_SERVICE)).notify(500,makeNotification());
    }
    /** The latest start delivered to onStartCommand (0 before any). */
    private int lastStartId;
    /**
     * Stops when there's nothing to record or broadcast. Only for the latest start delivered: a start still on its way (WatchLink's
     * foreground start while this service is being created, say) keeps it, and its onStartCommand decides again. Stopping under
     * an unanswered foreground start is something Android punishes by ending the process.
     */
    void gameForeground(){startForegroundService(new Intent(this,RideService.class).setAction(ACTION_KEEP));promote();}
    private boolean keepAlive(){return wanted(this) || (gameHost!=null && gameHost.hasSession());}
    private void stopIfIdle(){
        if(engine.active || engine.durationMs>0 || broadcast!=null || keepAlive())return;
        if(!stopSelfResult(lastStartId))return;
        if(foreground){stopForeground(true);foreground=false;}
    }
    @Override public void onDestroy(){
        prefs.unregisterOnSharedPreferenceChangeListener(maxHeartWatch);
        resistance.suspend("Ride service stopped");
        if(packageWatch!=null){try{unregisterReceiver(packageWatch);}catch(IllegalArgumentException ignored){}packageWatch=null;}
        if(running==this)running=null;
        if(gameHost!=null){gameHost.stop();gameHost=null;}
        UpdateLink.stop();
        engine.advance(SystemClock.elapsedRealtime());checkpoint(); // Keep recording intent across a service/process restart.
        engine.pause(SystemClock.elapsedRealtime());clock.removeCallbacksAndMessages(null);telemetry.stop();checkpointStore.close();
        if(broadcast!=null)broadcast.stop();strap.stop();if(wake.isHeld())wake.release();super.onDestroy();
    }
}
