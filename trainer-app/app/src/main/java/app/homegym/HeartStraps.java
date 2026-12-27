package app.homegym;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.SystemClock;
import java.util.Arrays;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * Remembered Bluetooth heart-rate straps, one per household member, with up to two live connections for solo or
 * partner workouts. Feeds BPM into {@link LiftFlow} while a workout is active, deferring to a fresh Apple Watch
 * reading for the same lifter. Main thread only.
 */
final class HeartStraps {
    static final int SLOTS=2;
    private static final String PREFS="homegym_straps",ADDR="addr.",NAME="name.";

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
        long beatAt;
        boolean connected;

        Slot(Factory factory){link=factory.create(this);}

        void clear() {
            link.stop();
            memberId="";address="";name="";status="";
            lifter=-1;bpm=0;beatAt=0;connected=false;
        }
        @Override public void heart(int value) {
            if(address.isEmpty() || value<HeartMonitor.MIN_BPM || value>HeartMonitor.MAX_BPM)return;
            long now=clock.elapsed();
            bpm=value;
            beatAt=now;
            connected=true;
            if(status.isEmpty() || "Waiting for the strap".equals(status) || "Strap not in range".equals(status))
                status="Strap connected";
            if(workoutActive && lifter>=0 && lifter<watchBeatAt.length && owner!=null
                    && !watchFresh(now,watchBeatAt[lifter],LiftFlow.PULSE_MS)) {
                owner.strapHeart(lifter,clock.wall(),value);
            }
            notifyListeners();
        }
        @Override public void strapStatus(String text) {
            if(address.isEmpty())return;
            status=text==null?"":text;
            connected="Strap connected".equals(status);
            if(!connected)bpm=0;
            notifyListeners();
        }
    }

    private static HeartStraps one;
    static synchronized HeartStraps get(Context c) {
        if(one==null)one=new HeartStraps(c.getApplicationContext());
        return one;
    }

    private final Store store;
    private final Clock clock;
    private final Slot[] slots=new Slot[SLOTS];
    private final List<Runnable> listeners=new CopyOnWriteArrayList<>();
    private final long[] watchBeatAt=new long[4];
    private final String[] activeUids=new String[SLOTS];
    private final int[] activeLifters=new int[SLOTS];
    private int activeCount;
    private boolean opened,workoutActive;
    private String signedIn="",sessionId="";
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
            });
    }

    HeartStraps(Store store,Factory factory,Clock clock) {
        this.store=store;
        this.clock=clock;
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

    /** The signed-in person when no workout is open; "" at the profile picker. */
    void person(String memberId) {
        String next=clean(memberId);
        if(next.equals(signedIn))return;
        signedIn=next;
        if(!workoutActive)sync();
        notifyListeners();
    }

    /** Called when an Apple Watch reports a fresh BPM for {@code lifter}. */
    void watchHeart(int lifter,long nowMs) {
        if(lifter>=0 && lifter<watchBeatAt.length)watchBeatAt[lifter]=nowMs;
    }

    /** Tracks the active workout's lifters (1 or 2). Safe to call at 50 Hz; no-op when unchanged. */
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
        workoutActive=true;
        activeCount=count;
        for(int i=0;i<count;i++) {
            activeUids[i]=nextUids[i];
            activeLifters[i]=nextLifters[i];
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
        return s==null?new Status("","","",0,false):new Status(s.address,s.name,"",0,false);
    }

    void watch(Runnable listener){if(listener!=null)listeners.add(listener);}
    void unwatch(Runnable listener){if(listener!=null)listeners.remove(listener);}
    private void notifyListeners(){for(Runnable r:listeners)r.run();}

    /** Reconciles the 2 HeartMonitor slots with the desired member(s) without disrupting unchanged links. */
    private void sync() {
        if(!opened)return;
        Desired[] want=new Desired[SLOTS];
        int wantCount=0;
        if(workoutActive) {
            for(int i=0;i<activeCount && wantCount<SLOTS;i++) {
                Saved s=saved(activeUids[i]);
                if(s==null || hasAddress(want,wantCount,s.address))continue;
                want[wantCount++]=new Desired(activeUids[i],activeLifters[i],s.address,s.name);
            }
        } else if(!signedIn.isEmpty()) {
            Saved s=saved(signedIn);
            if(s!=null)want[wantCount++]=new Desired(signedIn,-1,s.address,s.name);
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
                    slot.link.use(want[j].address);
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
