package app.homegym.bike;

/**
 * The knob wins immediately. A deliberate return to the target range can resume following, and every such resume is
 * counted ({@link #resumes}) so RideService announces it (a chime and "Auto resumed"): never a silent takeover. Faults stay
 * latched.
 *
 * A race on a track ("game") follows the track the way Peloton's own Auto-Follow follows a class: one command straight to the rider's
 * spot in each band (no stepping, warmup or steady-cadence wait; the motor moves at its own speed), the spot carried from band to
 * band, and a knob turn only pauses it. Once the knob has been still for a moment Auto picks up from where it was set: at once
 * if that's inside the band, else at the next band (below the band it was set in → the new bottom, above → the new top).
 */
final class AutoResistance {
    /** How many times following resumed after the knob was turned back into the range, for RideService to announce. */
    int resumes;
    static final long CHECKED_VERSION=3002001,FRESH_MS=BikeHardware.FRESH_MS,REQUEST_MS=15000,ACK_MS=1500;
    /** On a track: the gap between commands, and how long the knob must be still before Auto picks up after it. */
    static final long FOLLOW_MS=300,KNOB_STILL_MS=900;
    boolean enabled,manualForRide;
    String profile="hold",mode="unavailable",why="Turn on Auto resistance for this ride";
    int hold=40,work=48,ceiling=65,lo=-1,hi=-1,target=-1;
    private long requestAt=-1,lastCommandAt=-1,steadyAt=-1,lastSampleAt=-1,pendingAt=-1;
    private int expected=-1,pending=-1,proposed=-1,encoder=Integer.MIN_VALUE;
    private long previousRpm;
    private long connectionEpoch=Long.MIN_VALUE;
    private long knobRevision=Long.MIN_VALUE,safetyRevision=Long.MIN_VALUE;
    private String lockMode="",lockReason="";
    private String targetReason="";
    private double rangePosition=.5;
    private long manualAt=-1,manualMovementAt=-1,manualEpoch,manualSafety,manualKnob;
    private int manualEncoder,manualTarget,manualLo=-1,manualHi=-1;
    private boolean manualInside;

    void reset(){
        enabled=manualForRide=false;lo=hi=target=-1;requestAt=-1;clearTracking();lockMode=lockReason="";
        rangePosition=.5;manualAt=-1;manualInside=false;targetReason="";
        mode="unavailable";why="Turn on Auto resistance for this ride";profile="hold"; // the next rider's Auto holds; it doesn't begin with these intervals
    }
    /** An input still waiting on the screen belongs to just one uninterrupted turn of control. */
    private long controlRevision;
    long controlRevision(){return controlRevision;}
    private void clearTracking(){
        controlRevision++;
        expected=pending=proposed=-1;encoder=Integer.MIN_VALUE;connectionEpoch=knobRevision=safetyRevision=Long.MIN_VALUE;pendingAt=lastCommandAt=steadyAt=lastSampleAt=-1;
    }
    /** An explicit Auto tap may clear a fault after the service has checked fresh, healthy hardware. */
    boolean enable(){manualForRide=false;lockMode=lockReason="";manualAt=-1;manualInside=false;clearTracking();enabled=true;return true;}
    boolean locked(){return !lockMode.isEmpty();}
    void manual(){enabled=false;manualForRide=true;manualAt=-1;manualInside=false;clearTracking();lockMode=lockReason="";hold("unavailable","Manual resistance · tap Auto to resume");}
    void fault(String reason){if(enabled || locked()){enabled=false;lockMode="fault";lockReason=reason;clearTracking();hold(lockMode,lockReason);}}
    private void knob(BikeHardware.Snapshot bike,long now,long rideMs,boolean gameConnected,boolean encoderMoved){
        enabled=false;lockMode="manual_override";lockReason=game()?"Knob · Auto picks up from here":"Manual · turn into the range or tap Auto";
        clearTracking();manualAt=now;manualMovementAt=encoderMoved?now:-1;manualEpoch=bike.epoch;manualSafety=bike.safetyRevision;
        manualEncoder=bike.frame.encoder;manualKnob=bike.knobRevision;manualTarget=bike.frame.target;manualLo=lo;manualHi=hi;
        manualInside=encoderMoved&&inRange(manualTarget,now,rideMs,gameConnected);hold(lockMode,lockReason);
    }
    private boolean ranged(){return "game".equals(profile)||"class".equals(profile);}
    private boolean game(){return "game".equals(profile);}
    private int low(long rideMs){return ranged()?lo:planned(rideMs);}
    private int high(long rideMs){return ranged()?hi:planned(rideMs);}
    /** For the screen only: in the harder half of the intervals at this moment of the ride. */
    boolean pushing(long rideMs){return "intervals".equals(profile)&&rideMs>=120000&&((rideMs-120000)/120000)%2==0;}
    /** For the screen only: the knob itself is back in the range, and Auto takes over again in a moment. */
    boolean comingBack(){return "manual_override".equals(lockMode)&&manualInside;}
    /** For the screen only: where Auto is heading at this moment, within the rider's limit (as {@link #step} works it out); -1 while a class or a game hasn't named a range. */
    int goal(long rideMs){
        if(ranged()&&lo<0)return -1;
        return Math.min(ceiling,Math.max(0,ranged()?(int)Math.round(lo+rangePosition*(hi-lo)):planned(rideMs)));
    }
    private int planned(long rideMs){long block=rideMs<120000?-1:(rideMs-120000)/120000;return "intervals".equals(profile)&&block>=0&&block%2==0?work:hold;}
    private boolean rangeFresh(long now,boolean gameConnected){return !ranged()||(gameConnected&&lo>=0&&requestAt>=0&&now>=requestAt&&now-requestAt<("class".equals(profile)?1500:REQUEST_MS));}
    private boolean inRange(int value,long now,long rideMs,boolean gameConnected){return rangeFresh(now,gameConnected)&&value>=low(rideMs)&&value<=Math.min(ceiling,high(rideMs));}
    /** Where Auto starts: the rider's spot in the range. On a track a resistance outside the band starts in its middle, as Peloton's does. */
    void choosePosition(int value,long rideMs){
        int low=low(rideMs),high=high(rideMs);
        rangePosition=game() && low>=0 && (value<low || value>high)?.5:position(value,low,high);
    }
    /** Peloton's spot in a range: below it the bottom, above it the top, on its rounded middle the middle, else in proportion. */
    static double position(int value,int low,int high){
        if(high<=low)return .5;
        if(value<=low)return 0;if(value>=high)return 1;
        return value==Math.round((low+high)/2f)?.5:(value-low)/(double)(high-low);
    }
    private void manualStep(long now,boolean active,long rideMs,BikeHardware.Snapshot bike,boolean gameConnected){
        if(bike.epoch!=manualEpoch||bike.safetyRevision!=manualSafety){fault("Bike hardware state changed · Auto stopped");return;}
        BikeHardware.Frame f=bike.frame;
        boolean encoderMoved=f.encoder!=manualEncoder||bike.knobRevision!=manualKnob;
        boolean moved=encoderMoved||f.target!=manualTarget;
        if(encoderMoved){manualMovementAt=now;manualLo=lo;manualHi=hi;}
        if(moved){manualAt=now;manualEncoder=f.encoder;manualKnob=bike.knobRevision;manualTarget=f.target;manualInside=inRange(f.target,now,rideMs,gameConnected)&&(manualInside||manualMovementAt>=0&&now>=manualMovementAt&&now-manualMovementAt<=1000);}
        if(game()){
            // Only a real knob turn, still for a moment, hands back to Auto: inside the band now, or once the band has moved on.
            boolean still=manualMovementAt>=0 && now>=manualAt && now-manualAt>=KNOB_STILL_MS;
            boolean moveOn=lo!=manualLo || hi!=manualHi;
            if(active && f.cadence>=30 && still && lo>=0 && rangeFresh(now,gameConnected) && (moveOn || inRange(f.target,now,rideMs,gameConnected))){
                rangePosition=position(f.target,manualLo,manualHi);resumeFrom(bike);lastCommandAt=now;resumes++;
                hold("auto","Auto resumed · following from where you set the knob");
            }else hold(lockMode,lockReason);
            return;
        }
        // A changing track/class range cannot sweep over a manual setting and re-enable the motor.
        if(!inRange(f.target,now,rideMs,gameConnected))manualInside=false;
        if(active&&f.cadence>=30&&manualInside&&manualAt>=0&&now>=manualAt&&now-manualAt>=900){
            choosePosition(f.target,rideMs);resumeFrom(bike);lastCommandAt=now;resumes++;
            hold("auto","Auto resumed · back in range, following your chosen position");
        }else hold(lockMode,lockReason);
    }
    /**
     * A resume follows from the very packet it decided on: its connection, safety and knob state become the baselines, so a turn,
     * reconnect or fault in the next packet still stops Auto instead of being taken as the new normal.
     */
    private void resumeFrom(BikeHardware.Snapshot bike){
        enable();
        connectionEpoch=bike.epoch;safetyRevision=bike.safetyRevision;encoder=bike.frame.encoder;knobRevision=bike.knobRevision;expected=bike.frame.target;
    }
    void suspend(String reason){hold(locked()?lockMode:"off",locked()?lockReason:reason);steadyAt=-1;}
    void withdraw(){lo=hi=-1;requestAt=-1;suspend("Waiting for playback target");}
    /** Leaving a source must never silently revert to a generic hold target, or clear a hardware/knob latch. */
    void stopSource(String reason){enabled=false;lo=hi=-1;requestAt=-1;manualAt=manualMovementAt=-1;manualInside=false;clearTracking();suspend(reason);}
    void request(int low,int high,String reason,long now){
        if(low<0){withdraw();return;}if(low>100 || high<low || high>100)return;
        lo=low;hi=high;requestAt=now;targetReason=reason; // New cues never clear manual/fault state or in-flight writes.
    }
    void commandSent(int value,long now){
        if(!enabled || proposed!=value){fault("Unexpected motor command · Auto stopped");return;}
        pending=value;pendingAt=now;lastCommandAt=now;proposed=-1;target=value;
    }
    void commandFailed(){fault("Motor connection unavailable · Auto stopped");}
    void commandSuperseded(long now){if(enabled){proposed=-1;lastCommandAt=now;hold("waiting_data","Waiting for latest bike data");}}

    int step(long now,long version,boolean active,long rideMs,BikeHardware.Snapshot bike,boolean gameConnected){
        if(version!=CHECKED_VERSION){fault("Peloton update needs a resistance re-check");enabled=false;hold("unavailable","Peloton update needs a resistance re-check");return -1;}
        if(!enabled&&!"manual_override".equals(lockMode)){hold(locked()?lockMode:"unavailable",locked()?lockReason:manualForRide?"Manual resistance · tap Auto to resume":"Turn on Auto resistance for this ride");return -1;}
        String problem=bike==null?"Waiting for fresh bike packets":bike.problem(now);
        if(!problem.isEmpty()){fault(problem+" · Auto stopped");return -1;}
        if(!enabled){manualStep(now,active,rideMs,bike,gameConnected);return -1;}
        BikeHardware.Frame f=bike.frame;
        if(connectionEpoch!=Long.MIN_VALUE && connectionEpoch!=bike.epoch){fault("Bike connection changed · Auto stopped");return -1;}
        connectionEpoch=bike.epoch;
        if(safetyRevision!=Long.MIN_VALUE && safetyRevision!=bike.safetyRevision){fault((bike.lastProblem.isEmpty()?"Bike hardware state changed":bike.lastProblem)+" · Auto stopped");return -1;}
        safetyRevision=bike.safetyRevision;
        // Compare the independent knob encoder, including sub-resistance-point turns and movement while paused.
        if(encoder!=Integer.MIN_VALUE && (encoder!=f.encoder || knobRevision!=bike.knobRevision)){knob(bike,now,rideMs,gameConnected,true);return -1;}
        encoder=f.encoder;knobRevision=bike.knobRevision;
        if(expected<0)expected=f.target;
        if(pending>=0){
            if(f.target==pending){expected=pending;pending=-1;pendingAt=-1;}
            else if(f.target!=expected){knob(bike,now,rideMs,gameConnected,false);return -1;}
            else if(now<pendingAt || now-pendingAt>=ACK_MS){fault("Motor target was not confirmed · Auto stopped");return -1;}
            else{hold("waiting_ack","Waiting for bike to confirm target");return -1;}
        }else if(f.target!=expected){knob(bike,now,rideMs,gameConnected,false);return -1;}
        if(!active){suspend("Ride paused · no commands");return -1;}
        if(f.cadence<30){suspend("Pedal to resume Auto resistance");return -1;}
        if(bike.at!=lastSampleAt){
            if(f.cadence<50 || lastSampleAt>=0 && (bike.at-lastSampleAt>=FRESH_MS || Math.abs(f.cadence-previousRpm)>15))steadyAt=-1;
            else if(steadyAt<0)steadyAt=bike.at;
            previousRpm=f.cadence;lastSampleAt=bike.at;
        }
        int goal;
        if(ranged()){
            if(!rangeFresh(now,gameConnected)){suspend("class".equals(profile)?"Waiting for advancing class video":"Waiting for game target");return -1;}
            goal=(int)Math.round(lo+rangePosition*(hi-lo));
        }else if("intervals".equals(profile)){
            long block=rideMs<120000?-1:(rideMs-120000)/120000;
            goal=block>=0 && block%2==0?work:hold;
        }else goal=hold;
        goal=Math.min(ceiling,Math.max(0,goal));
        if(f.target>ceiling){suspend("Above rider limit · turn the knob down");return -1;}
        if(lastCommandAt<0)lastCommandAt=now;
        target=expected;mode="auto";
        boolean increase=goal>expected,follow=game();
        if(increase && !follow && rideMs<120000){why="Warmup · holding until 2:00";lastCommandAt=now;return -1;}
        if(increase && !follow && (f.cadence<50 || steadyAt<0 || bike.at-steadyAt<1500)){why="Holding · pedal steadily at 50+ rpm";lastCommandAt=now;return -1;}
        why=ranged()?"Following "+(targetReason.isEmpty()?"target":targetReason)+" · limit "+ceiling:"intervals".equals(profile)?"Intervals · target "+goal:"Holding "+goal;
        if(proposed>=0)return -1;
        if(follow){ // one command straight to the spot; the motor moves at its own speed
            if(goal==expected || now-lastCommandAt<FOLLOW_MS)return -1;
            return proposed=goal;
        }
        int points=(int)(Math.min(1000,Math.max(0,now-lastCommandAt))/500);
        if(points<1 || goal==expected)return -1;
        proposed=expected+Integer.signum(goal-expected)*Math.min(points,Math.abs(goal-expected));
        return proposed;
    }
    private void hold(String value,String reason){mode=value;why=reason;target=-1;}
}
