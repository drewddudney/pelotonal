package app.homegym.bike;

import java.time.LocalDateTime;
import java.time.ZoneOffset;

/** Readiness comes from the board's packet, not the age of a successful IPC poll. */
final class BikeHardware {
    static final long FRESH_MS=2500;
    private BikeHardware(){}

    static final class Frame {
        final long cadence,rawPower,stamp;
        final int current,target,encoder,calibration,state,health,activeErrors;
        final boolean known,powerAuto,immersiveAuto;
        Frame(long cadence,long rawPower,int current,int target,String packetTime,int encoder,
              int calibration,int state,int health,int activeErrors,boolean powerAuto,boolean immersiveAuto,boolean known){
            this.cadence=cadence;this.rawPower=rawPower;this.current=current;this.target=target;
            this.stamp=stamp(packetTime);this.encoder=encoder;this.calibration=calibration;this.state=state;
            this.health=health;this.activeErrors=activeErrors;this.powerAuto=powerAuto;this.immersiveAuto=immersiveAuto;this.known=known;
        }
        boolean validMetrics(){return cadence>=0 && cadence<=250 && rawPower>=0 && rawPower<=250000 && current>=0 && current<=100 && target>=0 && target<=100;}
        String problem(){
            if(!known || !validMetrics() || encoder<0 || stamp<0)return "Bike data unavailable";
            if(state==255)return "Bike sensor packets stopped";
            if(activeErrors!=0 || (health&4)!=0 || state>=4 && state<=7)return "Bike hardware fault";
            if(calibration!=0 || state==1)return "Bike calibrating";
            if(state!=0 || (health&~7)!=0)return "Bike hardware is not ready";
            if(powerAuto || immersiveAuto)return "Peloton Auto Follow is active";
            return "";
        }
        boolean metricsUsable(){return known && validMetrics() && stamp>=0 && calibration==0 && state==0 && activeErrors==0 && (health&4)==0;}
    }

    static final class Snapshot {
        final Frame frame;final long at,epoch;final boolean advanced;
        final long knobRevision,safetyRevision;final String lastProblem;
        Snapshot(Frame frame,long at,long epoch,boolean advanced){this(frame,at,epoch,advanced,0,0,"");}
        Snapshot(Frame frame,long at,long epoch,boolean advanced,long knobRevision,long safetyRevision,String lastProblem){this.frame=frame;this.at=at;this.epoch=epoch;this.advanced=advanced;this.knobRevision=knobRevision;this.safetyRevision=safetyRevision;this.lastProblem=lastProblem;}
        boolean fresh(long now){return advanced && at>=0 && now>=at && now-at<FRESH_MS;}
        String problem(long now){String why=frame.problem();return !why.isEmpty()?why:!fresh(now)?"Waiting for fresh bike packets":"";}
        boolean metricsFresh(long now){return frame.metricsUsable() && fresh(now);}
    }

    static final class Tracker {
        private long stamp=-1,at=-1;private boolean advanced;
        private int encoder=Integer.MIN_VALUE;private long knobRevision,safetyRevision;private boolean wasReady;private String lastProblem="";
        Snapshot observe(Frame frame,long now,long epoch){
            if(frame.known && frame.encoder>=0){if(encoder!=Integer.MIN_VALUE && encoder!=frame.encoder)knobRevision++;encoder=frame.encoder;}
            if(frame.known && frame.stamp>=0){
                if(stamp<0){stamp=frame.stamp;at=-1;advanced=false;}
                else if(frame.stamp>stamp){stamp=frame.stamp;at=now;advanced=true;}
                else if(frame.stamp<stamp){at=-1;advanced=false;}
            }else{at=-1;advanced=false;}
            Snapshot current=new Snapshot(frame,at,epoch,advanced);String problem=current.problem(now);
            if(!problem.isEmpty()){if(wasReady)safetyRevision++;lastProblem=problem;}
            wasReady=problem.isEmpty();
            // Keep event revisions even when a busy main thread discards intermediate sensor callbacks.
            return new Snapshot(frame,at,epoch,advanced,knobRevision,safetyRevision,lastProblem);
        }
        void reset(){stamp=at=-1;advanced=wasReady=false;encoder=Integer.MIN_VALUE;knobRevision=safetyRevision=0;lastProblem="";}
    }

    /** The vendor encodes y:m:d:h:m:s:subsecond. Compare it only; never trust it as the workout clock. */
    static long stamp(String value){
        if(value==null || value.length()>48)return -1;
        String[] fields=value.split(":",-1);if(fields.length!=7)return -1;
        try{
            int[] n=new int[7];for(int i=0;i<7;i++){if(fields[i].isEmpty() || fields[i].length()>5)return -1;n[i]=Integer.parseInt(fields[i]);}
            if(n[0]<0 || n[0]>99 || n[6]<0 || n[6]>65535)return -1;
            return LocalDateTime.of(2000+n[0],n[1],n[2],n[3],n[4],n[5]).toEpochSecond(ZoneOffset.UTC)*65536+n[6];
        }catch(RuntimeException invalid){return -1;}
    }
}
