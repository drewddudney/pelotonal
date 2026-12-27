package app.homegym;

import android.bluetooth.BluetoothAdapter;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.os.SystemClock;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * Remembered Bluetooth heart-rate straps, one per household member, with up to two live connections for solo or
 * partner workouts. Feeds BPM into {@link LiftFlow} while a workout is active. Main thread only.
 *
 * A strap is linked during the workout of its owner and while its page is open, at no other time. The trainer bears three
 * links, watches included (WatchHub), and the watches go first: a lifter's strap is let go while their watch sends a
 * heart rate, somebody whose watch was here before waits for it in the first seconds of a workout, and as long as such
 * a watch is missing a strap nobody wears is called only half of the time.
 */
final class HeartStraps {
    static final int SLOTS=2,ROOM=WatchHub.ROOM;
    static final int WAIT_MS=20000,                // so long a known watch may take to come before the strap is called
            WATCH_MS=15000,                        // a watch that said nothing for so long leaves its place to the strap
            CALL_MS=60000,AGAIN_MS=30000,REST_MS=30000;    // while a watch is missing: call, let the air rest, call again
    private static final String PREFS="homegym_straps",ADDR="addr.",NAME="name.",WATCH="watch.";

    interface Owner {
        void strapHeart(int lifter,long wallMs,int bpm);
    }

    /** Seam for unit tests; production wraps {@link HeartMonitor}. */
    interface Link {
        void use(String address);
        void stop();
    }
    interface Factory {
        Link create(HeartMonitor.Listener listener);
    }
    interface Store {
        String get(String key);
        void put(String key,String value);
        void remove(String key);
    }
    interface Clock {
        long elapsed();
        long wall();
    }
    /** What it has to know of the watch link. */
    interface Watches {
        int linked();                              // its links, the phones among them
        void journal(String line);
    }

    static final class Saved {
        final String address,name;
        Saved(String address,String name) {
            this.address=address==null?"":address.trim();
            this.name=name==null || name.trim().isEmpty()?"Heart rate strap":name.trim();
        }
    }

    static final class Status {
        final String address,name,status;
        final int bpm;
        final boolean connected;
        Status(String address,String name,String status,int bpm,boolean connected) {
            this.address=address;this.name=name;this.status=status;this.bpm=bpm;this.connected=connected;
        }
        boolean paired(){return !address.isEmpty();}
    }

    private static final class Desired {
        final String memberId,address,name;
        final int lifter;
        Desired(String memberId,int lifter,String address,String name) {
            this.memberId=memberId;this.lifter=lifter;this.address=address;this.name=name;
        }
    }

    private final class Slot implements HeartMonitor.Listener {
        final Link link;
        String memberId="",address="",name="",status="";
        int lifter=-1,bpm;
        long beatAt,turnAt;                        // turnAt: since when it is called, or rests
        boolean connected,calling,again;

        Slot(Factory factory){link=factory.create(this);}

        void clear() {
            link.stop();
            if(connected)journal("let go");
            memberId="";address="";name="";status="";
            lifter=-1;bpm=0;beatAt=0;turnAt=0;connected=false;calling=false;again=false;
            tally();
        }
        void call(long now) {
            calling=true;turnAt=now;
            OURS.add(address);                     // first: Android may tell the watch link of it at once
            link.use(address);
        }
        void rest(long now,String text) {
            link.stop();
            connected=false;calling=false;again=true;turnAt=now;bpm=0;status=text;
            tally();
        }
        private void journal(String what){watches.journal("HR_STRAP "+what+" lifter="+lifter+" straps="+links+" watches="+watches.linked());}
        @Override public void heart(int value) {
            if(address.isEmpty() || !calling || value<HeartMonitor.MIN_BPM || value>HeartMonitor.MAX_BPM)return;
            long now=clock.elapsed();
            if(!connected)strapStatus(HeartMonitor.CONNECTED);
            bpm=value;
            beatAt=now;
            if(workoutActive && lifter>=0 && lifter<watchBeatAt.length && owner!=null
                    && !watchFresh(now,watchBeatAt[lifter],LiftFlow.PULSE_MS)) {
                owner.strapHeart(lifter,clock.wall(),value);
            }
            notifyListeners();
        }
        @Override public void strapStatus(String text) {
            if(address.isEmpty())return;
            boolean before=connected;
            status=text==null?"":text;
            connected=HeartMonitor.CONNECTED.equals(status);
            if(!connected)bpm=0;
            tally();
            if(connected!=before) {
                again=false;turnAt=clock.elapsed();    // lost: called for the full time once more
                journal(connected?"linked":"lost");
            }
            notifyListeners();
        }
    }

    /** Every address called as a strap since the app was started. Android tells the watch link of these links too. */
    private static final Set<String> OURS=Collections.newSetFromMap(new ConcurrentHashMap<>());
    private static volatile int links;
    /** Any thread. */
    static boolean owns(String address){return OURS.contains(address);}
    /** Any thread: how many of the trainer's links are straps now. */
    static int links(){return links;}

    private static HeartStraps one;
    static synchronized HeartStraps get(Context c) {
        if(one==null)one=new HeartStraps(c.getApplicationContext());
        return one;
    }

    private final Store store;
    private final Clock clock;
    private final Watches watches;
    private final Slot[] slots=new Slot[SLOTS];
    private final List<Runnable> listeners=new CopyOnWriteArrayList<>();
    private final long[] watchBeatAt=new long[4];
    private final String[] activeUids=new String[SLOTS];
    private final int[] activeLifters=new int[SLOTS];
    private final long[] activeSince=new long[SLOTS];
    private final boolean[] activeWatch=new boolean[SLOTS],turns=new boolean[SLOTS];
    private int activeCount,room=ROOM;
    private long tickAt;
    private boolean opened,workoutActive;
    private String looking="",sessionId="";
    private Owner owner;

    private HeartStraps(Context app) {
        this(prefsStore(app.getSharedPreferences(PREFS,Context.MODE_PRIVATE)),
            listener->{
                HeartMonitor m=new HeartMonitor(app,listener);
                return new Link() {
                    @Override public void use(String address){m.use(address);}
                    @Override public void stop(){m.stop();}
                };
            },
            new Clock() {
                @Override public long elapsed(){return SystemClock.elapsedRealtime();}
                @Override public long wall(){return WorkoutClock.now();}
            },
            new Watches() {
                @Override public int linked(){WatchCount c=WatchLink.get(app).count();return c.watches()+c.others;}
                @Override public void journal(String line){WatchLink.get(app).journal(line);}
            });
        app.registerReceiver(new BroadcastReceiver(){@Override public void onReceive(Context c,Intent i) {
            int to=i.getIntExtra(BluetoothAdapter.EXTRA_STATE,BluetoothAdapter.ERROR);
            if(to==BluetoothAdapter.STATE_ON)radio(true);
            else if(to==BluetoothAdapter.STATE_TURNING_OFF)radio(false);
        }},new IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED));
    }

    HeartStraps(Store store,Factory factory,Clock clock,Watches watches) {
        this.store=store;
        this.clock=clock;
        this.watches=watches;
        for(int i=0;i<SLOTS;i++)slots[i]=new Slot(factory);
    }

    private static Store prefsStore(SharedPreferences p) {
        return new Store() {
            @Override public String get(String key){return p.getString(key,"");}
            @Override public void put(String key,String value){p.edit().putString(key,value).apply();}
            @Override public void remove(String key){p.edit().remove(key).apply();}
        };
    }

    private static String clean(String memberId){return memberId==null?"":memberId.trim();}

    /** True when a watch reported BPM for this lifter within {@code pulseMs}. */
    static boolean watchFresh(long nowMs,long lastWatchMs,long pulseMs) {
        return lastWatchMs>0 && nowMs-lastWatchMs<pulseMs;
    }

    Saved saved(String memberId) {
        String key=clean(memberId);
        if(key.isEmpty())return null;
        String address=store.get(ADDR+key);
        if(address==null || address.trim().isEmpty())return null;
        return new Saved(address,store.get(NAME+key));
    }

    void remember(String memberId,String address,String name) {
        String key=clean(memberId);
        String mac=address==null?"":address.trim();
        if(key.isEmpty() || mac.isEmpty())return;
        String label=name==null || name.trim().isEmpty()?"Heart rate strap":name.trim();
        store.put(ADDR+key,mac);
        store.put(NAME+key,label);
        sync();
        notifyListeners();
    }

    void forget(String memberId) {
        String key=clean(memberId);
        if(key.isEmpty())return;
        store.remove(ADDR+key);
        store.remove(NAME+key);
        sync();
        notifyListeners();
    }

    void owner(Owner o){owner=o;}
    void leave(Owner o){if(owner==o){owner=null;show(null);}}

    /** Whose strap page is open: their strap is linked meanwhile, to try it. "" = the page is closed. */
    void look(String memberId) {
        String next=clean(memberId);
        if(next.equals(looking))return;
        looking=next;
        sync();
        notifyListeners();
    }

    /** Bluetooth went on or off. Every link is over then, and Android does not take them up again by itself. */
    void radio(boolean on) {
        long now=clock.elapsed();
        for(Slot s:slots) {
            if(s.address.isEmpty())continue;
            s.rest(now,"Bluetooth is off");
            s.again=false;
            if(on)s.call(now);
        }
        notifyListeners();
    }

    /** While a workout is open, ten times a second; looks once a second. */
    void tick() {
        long now=clock.elapsed();
        if(!opened || !workoutActive || now-tickAt<1000)return;
        tickAt=now;
        boolean changed=room()!=room;
        for(int i=0;i<activeCount;i++)changed|=turn(i,now)!=turns[i];
        if(changed){sync();notifyListeners();}
        boolean missing=false;
        for(int i=0;i<activeCount;i++)missing|=activeWatch[i] && !beating(activeLifters[i],now);
        for(Slot s:slots) {
            if(s.address.isEmpty() || s.connected)continue;
            long since=now-s.turnAt;
            if(!s.calling){if(!missing || since>=REST_MS)s.call(now);}
            else if(missing && !s.memberId.equals(looking) && since>=(s.again?AGAIN_MS:CALL_MS)){s.rest(now,"Strap not in range");notifyListeners();}
        }
    }
    private boolean beating(int lifter,long now){return watchFresh(now,watchBeatAt[lifter],WATCH_MS);}
    /** The strap's turn: their watch is silent, and it had its time to come. */
    private boolean turn(int i,long now) {
        int lifter=activeLifters[i];
        return !beating(lifter,now) && (watchBeatAt[lifter]>0 || !activeWatch[i] || now-activeSince[i]>=WAIT_MS);
    }
    private int room(){return Math.max(0,ROOM-watches.linked());}
    private void tally(){int n=0;for(Slot s:slots)if(s!=null && s.connected)n++;links=n;}

    /** Called when an Apple Watch reports a fresh BPM for {@code lifter}. */
    void watchHeart(int lifter,long nowMs) {
        if(lifter<0 || lifter>=watchBeatAt.length)return;
        watchBeatAt[lifter]=nowMs;
        for(int i=0;workoutActive && i<activeCount;i++)if(activeLifters[i]==lifter && !activeWatch[i]) {
            activeWatch[i]=true;
            store.put(WATCH+activeUids[i],"1");
        }
    }

    /** Tracks the active workout's lifters (1 or 2), those at the arms and those who rest. Safe to call at 50 Hz; no-op when unchanged. */
    void show(LiftView v) {
        if(v==null || v.workout==null || v.stage==LiftView.Stage.FINISHED) {
            if(!workoutActive && activeCount==0 && sessionId.isEmpty())return;
            workoutActive=false;
            activeCount=0;
            sessionId="";
            Arrays.fill(watchBeatAt,0);
            sync();
            notifyListeners();
            return;
        }
        String sid=v.workout.sessionId==null?"":v.workout.sessionId;
        if(!sid.equals(sessionId)) {
            sessionId=sid;
            Arrays.fill(watchBeatAt,0);
            activeCount=0;                         // their watches get the first seconds of this one too
        }
        setActiveLifters(v.workout.uids,v.gone);
    }

    /** Package-private seam so unit tests can set active lifters without building a full LiftView. */
    void setActiveLifters(String[] uids,boolean[] gone) {
        int count=0;
        String[] nextUids=new String[SLOTS];
        int[] nextLifters=new int[SLOTS];
        if(uids!=null) {
            for(int i=0;i<uids.length && count<SLOTS;i++) {
                if(gone!=null && i<gone.length && gone[i])continue;
                String uid=clean(uids[i]);
                if(uid.isEmpty() || Guest.is(uid))continue;
                nextUids[count]=uid;
                nextLifters[count]=i;
                count++;
            }
        }
        boolean same=workoutActive && count==activeCount;
        for(int i=0;same && i<count;i++) {
            if(!nextUids[i].equals(activeUids[i]) || nextLifters[i]!=activeLifters[i])same=false;
        }
        if(same)return;
        long[] since=new long[SLOTS];
        for(int i=0;i<count;i++) {
            since[i]=clock.elapsed();
            for(int j=0;workoutActive && j<activeCount;j++)if(nextUids[i].equals(activeUids[j]))since[i]=activeSince[j];
        }
        workoutActive=true;
        activeCount=count;
        for(int i=0;i<count;i++) {
            activeUids[i]=nextUids[i];
            activeLifters[i]=nextLifters[i];
            activeSince[i]=since[i];
            activeWatch[i]=!store.get(WATCH+nextUids[i]).isEmpty();
        }
        sync();
        notifyListeners();
    }

    void open() {
        if(opened)return;
        opened=true;
        sync();
    }

    void close() {
        opened=false;
        for(Slot s:slots)s.clear();
        notifyListeners();
    }

    int connected() {
        int n=0;
        long now=clock.elapsed();
        for(Slot s:slots) {
            if(!s.address.isEmpty() && (s.connected || (s.beatAt>0 && now-s.beatAt<LiftFlow.PULSE_MS)))n++;
        }
        return n;
    }

    Status status(String memberId) {
        String key=clean(memberId);
        if(key.isEmpty())return new Status("","","",0,false);
        long now=clock.elapsed();
        for(Slot s:slots) {
            if(key.equals(s.memberId) && !s.address.isEmpty()) {
                int live=s.beatAt>0 && now-s.beatAt<LiftFlow.PULSE_MS?s.bpm:0;
                return new Status(s.address,s.name,s.status,live,s.connected || live>0);
            }
        }
        Saved s=saved(key);
        if(s==null)return new Status("","","",0,false);
        String why="";
        for(int i=0;workoutActive && i<activeCount;i++)
            if(key.equals(activeUids[i]))why=beating(activeLifters[i],now)?"Your watch is measuring":
                    turn(i,now)?"No free Bluetooth link":"Waiting for your watch first";
        return new Status(s.address,s.name,why,0,false);
    }

    void watch(Runnable listener){if(listener!=null)listeners.add(listener);}
    void unwatch(Runnable listener){if(listener!=null)listeners.remove(listener);}
    private void notifyListeners(){for(Runnable r:listeners)r.run();}

    /** Reconciles the 2 HeartMonitor slots with the desired member(s) without disrupting unchanged links. */
    private void sync() {
        if(!opened)return;
        long now=clock.elapsed();
        room=room();
        Desired[] want=new Desired[SLOTS];
        int wantCount=0,most=Math.min(SLOTS,room);
        for(int i=0;i<activeCount;i++)turns[i]=turn(i,now);
        // Somebody looks at it: first of all, also beside their watch.
        Saved tried=looking.isEmpty()?null:saved(looking);
        if(tried!=null && most>0) {
            int lifter=-1;
            for(int i=0;workoutActive && i<activeCount;i++)if(activeUids[i].equals(looking))lifter=activeLifters[i];
            want[wantCount++]=new Desired(looking,lifter,tried.address,tried.name);
        }
        for(int i=0;workoutActive && i<activeCount && wantCount<most;i++) {
            Saved s=turns[i]?saved(activeUids[i]):null;
            if(s==null || hasAddress(want,wantCount,s.address))continue;
            want[wantCount++]=new Desired(activeUids[i],activeLifters[i],s.address,s.name);
        }

        boolean[] matchedSlot=new boolean[SLOTS];
        boolean[] matchedWant=new boolean[wantCount];
        // First pass: keep already-connected slots for the same member + address undisturbed.
        for(int i=0;i<SLOTS;i++) {
            Slot slot=slots[i];
            if(slot.address.isEmpty())continue;
            for(int j=0;j<wantCount;j++) {
                if(!matchedWant[j] && slot.memberId.equals(want[j].memberId) && slot.address.equals(want[j].address)) {
                    slot.lifter=want[j].lifter;
                    slot.name=want[j].name;
                    matchedSlot[i]=true;
                    matchedWant[j]=true;
                    break;
                }
            }
        }
        // Second pass: clear slots no longer needed.
        for(int i=0;i<SLOTS;i++) {
            if(!matchedSlot[i] && !slots[i].address.isEmpty())slots[i].clear();
        }
        // Third pass: assign remaining desired straps into free slots.
        for(int j=0;j<wantCount;j++) {
            if(matchedWant[j])continue;
            for(int i=0;i<SLOTS;i++) {
                if(!matchedSlot[i]) {
                    Slot slot=slots[i];
                    slot.memberId=want[j].memberId;
                    slot.lifter=want[j].lifter;
                    slot.address=want[j].address;
                    slot.name=want[j].name;
                    slot.bpm=0;
                    slot.beatAt=0;
                    slot.status="";
                    slot.connected=false;
                    slot.again=false;
                    slot.call(now);
                    matchedSlot[i]=true;
                    break;
                }
            }
        }
    }

    private static boolean hasAddress(Desired[] list,int count,String address) {
        for(int i=0;i<count;i++)if(list[i].address.equals(address))return true;
        return false;
    }
}
