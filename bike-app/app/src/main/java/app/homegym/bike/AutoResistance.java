package app.homegym.bike;

/**
 * The policy behind Auto resistance: when it may ask the bike for a new resistance, and how large a step. It decides only;
 * RideService sends the command. Off until the rider turns it on, and only for that ride.
 *
 * Two plans: hold one target, or alternate a work target with it every two minutes after the warm-up.
 *
 * The knob wins at once. Turning it stops Auto; turning it back onto the target and leaving it there lets Auto continue, and
 * every such return is counted ({@link #resumes}) so RideService can announce it. A fault stays latched until the rider taps
 * Auto again.
 */
final class AutoResistance {
    /** How many times Auto continued after the knob was turned back onto the target, for RideService to announce. */
    int resumes;
    /** The one version of the bike's own service that these commands have been tried with. */
    static final long CHECKED_VERSION=3002001;
    static final long FRESH_MS=BikeHardware.FRESH_MS;
    /** The bike must confirm a new target within this time, or Auto stops. */
    static final long ACK_MS=1500;
    /** Resistance is never raised before this much ride time. */
    static final long WARMUP_MS=120000;
    /** Intervals: how long each work and recovery block lasts. */
    static final long BLOCK_MS=120000;
    /** Resistance is only raised after this long at a steady cadence of at least this many rpm. */
    static final long STEADY_MS=1500,STEADY_RPM=50;
    /** Below this cadence Auto asks for nothing at all. */
    static final long MIN_RPM=30;
    /** One point of resistance per this many ms, at most. */
    static final long STEP_MS=500;
    /** How long the knob must rest on the target before Auto continues. */
    static final long KNOB_STILL_MS=900;

    boolean enabled,manualForRide;
    String profile="hold",mode="unavailable",why="Turn on Auto resistance for this ride";
    int hold=40,work=48,ceiling=65,target=-1;
    private long lastCommandAt=-1,steadyAt=-1,lastSampleAt=-1,pendingAt=-1;
    private int expected=-1,pending=-1,proposed=-1,encoder=Integer.MIN_VALUE;
    private long previousRpm;
    private long connectionEpoch=Long.MIN_VALUE;
    private long knobRevision=Long.MIN_VALUE,safetyRevision=Long.MIN_VALUE;
    private String lockMode="",lockReason="";
    private long manualAt=-1,manualMovementAt=-1,manualEpoch,manualSafety,manualKnob;
    private int manualEncoder,manualTarget;
    private boolean manualInside;

    void reset(){
        enabled=manualForRide=false;target=-1;clearTracking();lockMode=lockReason="";
        manualAt=-1;manualInside=false;
        mode="unavailable";why="Turn on Auto resistance for this ride";
    }
    private void clearTracking(){expected=pending=proposed=-1;encoder=Integer.MIN_VALUE;connectionEpoch=knobRevision=safetyRevision=Long.MIN_VALUE;pendingAt=lastCommandAt=steadyAt=lastSampleAt=-1;}
    /** An explicit Auto tap may clear a fault after the service has checked fresh, healthy hardware. */
    boolean enable(){manualForRide=false;lockMode=lockReason="";manualAt=-1;manualInside=false;clearTracking();enabled=true;return true;}
    boolean locked(){return !lockMode.isEmpty();}
    void manual(){enabled=false;manualForRide=true;manualAt=-1;manualInside=false;clearTracking();lockMode=lockReason="";hold("unavailable","Manual resistance · tap Auto to resume");}
    void fault(String reason){if(enabled || locked()){enabled=false;lockMode="fault";lockReason=reason;clearTracking();hold(lockMode,lockReason);}}
    private void knob(BikeHardware.Snapshot bike,long now,long rideMs,boolean encoderMoved){
        enabled=false;lockMode="manual_override";lockReason="Manual · turn back to "+planned(rideMs)+" or tap Auto";
        clearTracking();manualAt=now;manualMovementAt=encoderMoved?now:-1;manualEpoch=bike.epoch;manualSafety=bike.safetyRevision;
        manualEncoder=bike.frame.encoder;manualKnob=bike.knobRevision;manualTarget=bike.frame.target;
        manualInside=encoderMoved && onTarget(manualTarget,rideMs);hold(lockMode,lockReason);
    }
    /** The plan's target at this moment of the ride, before the rider's limit. */
    private int planned(long rideMs){
        long block=rideMs<WARMUP_MS?-1:(rideMs-WARMUP_MS)/BLOCK_MS;
        return "intervals".equals(profile) && block>=0 && block%2==0?work:hold;
    }
    private boolean onTarget(int value,long rideMs){return value<=ceiling && value==planned(rideMs);}
    private void manualStep(long now,boolean active,long rideMs,BikeHardware.Snapshot bike){
        if(bike.epoch!=manualEpoch || bike.safetyRevision!=manualSafety){fault("Bike hardware state changed · Auto stopped");return;}
        BikeHardware.Frame f=bike.frame;
        boolean encoderMoved=f.encoder!=manualEncoder || bike.knobRevision!=manualKnob;
        if(encoderMoved)manualMovementAt=now;
        if(encoderMoved || f.target!=manualTarget){
            manualAt=now;manualEncoder=f.encoder;manualKnob=bike.knobRevision;manualTarget=f.target;
            // Only a hand on the knob can bring Auto back; a target that moved by itself can't.
            boolean byHand=manualMovementAt>=0 && now>=manualMovementAt && now-manualMovementAt<=1000;
            manualInside=onTarget(f.target,rideMs) && (manualInside || byHand);
        }
        // An interval that moves its target onto a manual setting cannot start the motor again.
        if(!onTarget(f.target,rideMs))manualInside=false;
        if(active && f.cadence>=MIN_RPM && manualInside && manualAt>=0 && now>=manualAt && now-manualAt>=KNOB_STILL_MS){
            resumeFrom(bike);lastCommandAt=now;resumes++;
            hold("auto","Auto resumed · back on target");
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
    void commandSent(int value,long now){
        if(!enabled || proposed!=value){fault("Unexpected motor command · Auto stopped");return;}
        pending=value;pendingAt=now;lastCommandAt=now;proposed=-1;target=value;
    }
    void commandFailed(){fault("Motor connection unavailable · Auto stopped");}
    void commandSuperseded(long now){if(enabled){proposed=-1;lastCommandAt=now;hold("waiting_data","Waiting for latest bike data");}}

    /** The next resistance to ask the bike for, or -1 for nothing. Called for every packet and every timer tick. */
    int step(long now,long version,boolean active,long rideMs,BikeHardware.Snapshot bike){
        if(version!=CHECKED_VERSION){
            String reason="Auto resistance needs a Bike+ with a checked software version";
            fault(reason);enabled=false;hold("unavailable",reason);return -1;
        }
        if(!enabled && !"manual_override".equals(lockMode)){hold(locked()?lockMode:"unavailable",locked()?lockReason:manualForRide?"Manual resistance · tap Auto to resume":"Turn on Auto resistance for this ride");return -1;}
        String problem=bike==null?"Waiting for fresh bike packets":bike.problem(now);
        if(!problem.isEmpty()){fault(problem+" · Auto stopped");return -1;}
        if(!enabled){manualStep(now,active,rideMs,bike);return -1;}
        BikeHardware.Frame f=bike.frame;
        if(connectionEpoch!=Long.MIN_VALUE && connectionEpoch!=bike.epoch){fault("Bike connection changed · Auto stopped");return -1;}
        connectionEpoch=bike.epoch;
        if(safetyRevision!=Long.MIN_VALUE && safetyRevision!=bike.safetyRevision){fault((bike.lastProblem.isEmpty()?"Bike hardware state changed":bike.lastProblem)+" · Auto stopped");return -1;}
        safetyRevision=bike.safetyRevision;
        // Compare the independent knob encoder, including sub-resistance-point turns and movement while paused.
        if(encoder!=Integer.MIN_VALUE && (encoder!=f.encoder || knobRevision!=bike.knobRevision)){knob(bike,now,rideMs,true);return -1;}
        encoder=f.encoder;knobRevision=bike.knobRevision;
        if(expected<0)expected=f.target;
        if(pending>=0){
            if(f.target==pending){expected=pending;pending=-1;pendingAt=-1;}
            else if(f.target!=expected){knob(bike,now,rideMs,false);return -1;}
            else if(now<pendingAt || now-pendingAt>=ACK_MS){fault("Motor target was not confirmed · Auto stopped");return -1;}
            else{hold("waiting_ack","Waiting for bike to confirm target");return -1;}
        }else if(f.target!=expected){knob(bike,now,rideMs,false);return -1;}
        if(!active){suspend("Ride paused · no commands");return -1;}
        if(f.cadence<MIN_RPM){suspend("Pedal to resume Auto resistance");return -1;}
        if(bike.at!=lastSampleAt){
            if(f.cadence<STEADY_RPM || lastSampleAt>=0 && (bike.at-lastSampleAt>=FRESH_MS || Math.abs(f.cadence-previousRpm)>15))steadyAt=-1;
            else if(steadyAt<0)steadyAt=bike.at;
            previousRpm=f.cadence;lastSampleAt=bike.at;
        }
        if(f.target>ceiling){suspend("Above rider limit · turn the knob down");return -1;}
        int goal=Math.min(ceiling,Math.max(0,planned(rideMs)));
        if(lastCommandAt<0)lastCommandAt=now;
        target=expected;mode="auto";
        boolean increase=goal>expected;
        if(increase && rideMs<WARMUP_MS){why="Warmup · holding until 2:00";lastCommandAt=now;return -1;}
        if(increase && (f.cadence<STEADY_RPM || steadyAt<0 || bike.at-steadyAt<STEADY_MS)){why="Holding · pedal steadily at 50+ rpm";lastCommandAt=now;return -1;}
        why="intervals".equals(profile)?"Intervals · target "+goal:"Holding "+goal;
        if(proposed>=0)return -1;
        int points=(int)(Math.min(1000,Math.max(0,now-lastCommandAt))/STEP_MS);
        if(points<1 || goal==expected)return -1;
        proposed=expected+Integer.signum(goal-expected)*Math.min(points,Math.abs(goal-expected));
        return proposed;
    }
    private void hold(String value,String reason){mode=value;why=reason;target=-1;}
}
