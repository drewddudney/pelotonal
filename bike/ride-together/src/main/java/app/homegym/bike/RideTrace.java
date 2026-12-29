package app.homegym.bike;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.zip.DataFormatException;
import java.util.zip.Deflater;
import java.util.zip.Inflater;

/**
 * A saved ride's time series, for the ride detail charts on the bike (History) and the iPhone (Ride Companion).
 *
 * <p>One point per 5 s of ride time (pauses take no ride time): average and highest power, average cadence, the average
 * resistance the bike reported (its current resistance), and average heart rate from fresh readings. A point with no
 * reading for a channel is missing (JSON {@code null}), never 0 and never filled in. Marks note where the ride was paused
 * (and for how long, on the wall clock) and where its mode or title changed. The ride's heart zones (max heart rate and
 * time in each zone, from its own summary) come along, so both devices show the same effort score.
 *
 * <p>Format v1, shared with the iPhone's {@code RideCore/TraceCodec.swift}: raw DEFLATE (RFC 1951, no zlib/gzip header) of
 * UTF-8 JSON {@code {"v":1,"step":5,"n":…,"durationMs":…,"w":[…],"wMax":[…],"rpm":[…],"res":[…],"hr":[…],"marks":[…],
 * "zoneMax":…,"zoneMs":[…]}}. Each channel is delta-coded: {@code prev=0}; an entry {@code e} gives {@code prev+=e}, a null
 * entry is missing and leaves {@code prev} alone. A channel never heard is left out; trailing missing points are trimmed
 * (a short array means the rest are missing). About 4 KB for a 45-minute ride.
 *
 * <p>Pure Java (no Android, no org.json), so the recorder, codec and the numbers derived from it are unit-tested.
 */
final class RideTrace {
    static final int VERSION=1,STEP_S=5;
    static final long STEP_MS=STEP_S*1000L;
    /** A day of ride time, the longest ride history accepts. */
    static final int MAX_POINTS=(int)(86400000L/STEP_MS);
    static final int MISSING=Integer.MIN_VALUE;
    static final int POWER=0,POWER_MAX=1,CADENCE=2,RESISTANCE=3,HEART=4,CHANNELS=5;
    static final String[] KEYS={"w","wMax","rpm","res","hr"};
    /** Effort score: points per minute in heart zones 1–5 (0.2 per zone number). */
    static final double EFFORT_PER_ZONE_MINUTE=0.2;
    private static final int MAX_JSON_BYTES=4<<20;

    /** A pause ({@code kind} "pause", {@code d} wall-clock seconds) or a change of mode/title ("segment") at ride second {@code t}. */
    static final class Mark {
        final int t,d;final String kind,mode,title;
        Mark(int t,String kind,String mode,String title,int d){this.t=Math.max(0,t);this.kind=kind;this.mode=mode;this.title=title;this.d=d;}
        boolean pause(){return "pause".equals(kind);}
        boolean segment(){return "segment".equals(kind);}
        @Override public boolean equals(Object o){
            if(!(o instanceof Mark))return false;Mark m=(Mark)o;
            return t==m.t && d==m.d && Objects.equals(kind,m.kind) && Objects.equals(mode,m.mode) && Objects.equals(title,m.title);
        }
        @Override public int hashCode(){return Objects.hash(t,d,kind,mode,title);}
        @Override public String toString(){return kind+"@"+t+(d>=0?" d="+d:"")+(mode!=null?" "+mode:"")+(title!=null?" "+title:"");}
    }

    // Per point and channel: the sum and number of readings heard (the highest reading for POWER_MAX, with heard=1).
    private double[][] sum=new double[CHANNELS][0];
    private int[][] heard=new int[CHANNELS][0];
    private int points;
    /** Ride time covered, in ms (the ride's own duration once {@link #finish} is called). */
    long durationMs;
    final ArrayList<Mark> marks=new ArrayList<>();
    /** The rider's max heart rate used for zones, or 0 when not set. */
    int zoneMax;
    /** Time in heart zones 1–5 from the ride's own summary, or null. */
    long[] zoneMs;

    // ---------------------------------------------------------------- Recording
    private static int index(long rideMs){return (int)Math.min(MAX_POINTS-1,Math.max(0,rideMs/STEP_MS));}
    private void ensure(int i){
        if(i<points)return;
        if(i>=sum[0].length){int cap=Math.min(MAX_POINTS,Math.max(i+1,Math.max(64,sum[0].length*2)));
            for(int c=0;c<CHANNELS;c++){sum[c]=Arrays.copyOf(sum[c],cap);heard[c]=Arrays.copyOf(heard[c],cap);}}
        points=i+1;
    }
    private void add(int c,int i,double v){
        ensure(i);
        if(c==POWER_MAX){if(heard[c][i]==0 || v>sum[c][i])sum[c][i]=v;heard[c][i]=1;}
        else{sum[c][i]+=v;heard[c][i]++;}
    }
    /** A fresh bike reading at this much ride time. Implausible fields are left out (that channel is missing there). */
    void bike(long rideMs,double watts,long cadence,int resistance){
        if(rideMs<0)return;int i=index(rideMs);durationMs=Math.max(durationMs,rideMs);
        if(Double.isFinite(watts) && watts>=0 && watts<=2500){add(POWER,i,watts);add(POWER_MAX,i,watts);}
        if(cadence>=0 && cadence<=250)add(CADENCE,i,cadence);
        if(resistance>=0 && resistance<=100)add(RESISTANCE,i,resistance);
    }
    /** A fresh heart reading (the recorder samples it once a second while it's fresh). */
    void heart(long rideMs,double bpm){
        if(rideMs<0 || !Effort.validHeart(bpm))return;
        int i=index(rideMs);durationMs=Math.max(durationMs,rideMs);add(HEART,i,bpm);
    }
    /** Leaves out what this channel has heard so far; the others keep theirs. */
    void forget(int channel){
        Arrays.fill(sum[channel],0);
        Arrays.fill(heard[channel],0);
        if(channel==HEART){zoneMax=0;zoneMs=null;}
    }
    void segment(long rideMs,String mode,String title){marks.add(new Mark((int)(Math.max(0,rideMs)/1000),"segment",mode==null?"":mode,title==null?"":title,-1));}
    void paused(long rideMs,long wallMs){marks.add(new Mark((int)(Math.max(0,rideMs)/1000),"pause",null,null,(int)Math.min(Integer.MAX_VALUE,Math.max(0,wallMs/1000))));}
    /** The last segment mark ("mode\ntitle"), or null: a restored recorder doesn't repeat it. */
    String lastSegment(){for(int i=marks.size()-1;i>=0;i--)if(marks.get(i).segment())return marks.get(i).mode+"\n"+marks.get(i).title;return null;}
    /** Settles the ride's length and heart zones as saved. */
    void finish(long rideDurationMs,int maxHeart,long[] zones){
        durationMs=Math.max(0,Math.min(86400000L,rideDurationMs));
        zoneMax=Effort.validMax(maxHeart)?maxHeart:0;
        zoneMs=zoneMax>0 && zones!=null && zones.length==5?zones.clone():null;
    }

    // ---------------------------------------------------------------- Reading
    /** Number of points: the ride's length in 5-s steps, or every point heard if that's more. */
    int count() { return pointCount(points, durationMs); }

    private static int pointCount(int points, long durationMs) {
        int durationPoints = (int) ((durationMs + STEP_MS - 1) / STEP_MS);
        return Math.min(MAX_POINTS, Math.max(points, durationPoints));
    }
    /** The point's value for a channel, or {@link #MISSING}. */
    int value(int c,int i){
        if(i<0 || i>=points || heard[c][i]==0)return MISSING;
        return (int)Math.round(c==POWER_MAX?sum[c][i]:sum[c][i]/heard[c][i]);
    }
    boolean has(int c){for(int i=0;i<points;i++)if(heard[c][i]>0)return true;return false;}
    /** One pass over the rounded chart points, excluding gaps. Never cache a live bucket. */
    static final class ChannelStats {
        final int count, min, max;
        final double average;

        ChannelStats(int count, long sum, int min, int max) {
            this.count = count;
            this.average = count == 0 ? Double.NaN : sum / (double) count;
            this.min = count == 0 ? MISSING : min;
            this.max = count == 0 ? MISSING : max;
        }
    }

    ChannelStats stats(int channel) {
        long sum = 0;
        int count = 0, min = Integer.MAX_VALUE, max = Integer.MIN_VALUE;
        for (int i = 0; i < points; i++) {
            int v = value(channel, i);
            if (v == MISSING) continue;
            sum += v;
            count++;
            min = Math.min(min, v);
            max = Math.max(max, v);
        }
        return new ChannelStats(count, sum, min, max);
    }

    int max(int c) { return stats(c).max; }

    /** Time in heart zones 1–5: the ride's own summary, else counted from heart points against {@link #zoneMax}; null when unknown. */
    long[] zoneTimes(){
        if(zoneMs!=null && zoneMs.length==5)return zoneMs.clone();
        if(!Effort.validMax(zoneMax) || !has(HEART))return null;
        long[] z=new long[5];int n=count();
        for(int i=0;i<n;i++){
            int v=value(HEART,i);if(v==MISSING)continue;int zone=Effort.zone(v,zoneMax);if(zone<1)continue;
            long left=durationMs>0?durationMs-i*STEP_MS:STEP_MS;z[zone-1]+=Math.max(0,Math.min(STEP_MS,left));
        }
        return z;
    }
    /** Effort score from time in zones (0.2 points a minute per zone number), or NaN without zones. */
    static double effortScore(long[] zones){
        if(zones==null || zones.length!=5)return Double.NaN;
        double s=0;for(int z=0;z<5;z++)s+=Math.max(0,zones[z])/60000.0*EFFORT_PER_ZONE_MINUTE*(z+1);
        return s;
    }
    static String effortText(double score){return Double.isFinite(score)?String.format(Locale.US,"%.1f",score):"—";}

    // ---------------------------------------------------------------- Codec
    String json(){return json("");}
    private String json(String handoffId){
        int n=count();StringBuilder b=new StringBuilder(160+n*20);
        b.append("{\"v\":").append(VERSION).append(",\"step\":").append(STEP_S).append(",\"n\":").append(n).append(",\"durationMs\":").append(durationMs);
        for(int c=0;c<CHANNELS;c++){
            // Short or absent channels need no scan through the ride's empty tail.
            int last = Math.min(points, n) - 1;
            while (last >= 0 && heard[c][last] == 0) last--;
            if(last<0)continue;
            b.append(",\"").append(KEYS[c]).append("\":[");int prev=0;
            for(int i=0;i<=last;i++){
                if(i>0)b.append(',');int v=value(c,i);
                if(v==MISSING)b.append("null");else{b.append(v-prev);prev=v;}
            }
            b.append(']');
        }
        if(!marks.isEmpty()){
            b.append(",\"marks\":[");
            for(int i=0;i<marks.size();i++){
                Mark m=marks.get(i);if(i>0)b.append(',');
                b.append("{\"t\":").append(m.t).append(",\"k\":").append(Json.stringify(m.kind));
                if(m.d>=0)b.append(",\"d\":").append(m.d);
                if(m.mode!=null)b.append(",\"mode\":").append(Json.stringify(m.mode));
                if(m.title!=null)b.append(",\"title\":").append(Json.stringify(m.title));
                b.append('}');
            }
            b.append(']');
        }
        if(!handoffId.isEmpty())b.append(",\"handoffId\":").append(Json.stringify(handoffId));
        if(zoneMax>0)b.append(",\"zoneMax\":").append(zoneMax);
        if(zoneMs!=null){b.append(",\"zoneMs\":[");for(int z=0;z<zoneMs.length;z++){if(z>0)b.append(',');b.append(zoneMs[z]);}b.append(']');}
        return b.append('}').toString();
    }
    /** Only this immutable value crosses from the ride clock to the disk worker. */
    static final class Snapshot {
        private final String json;

        private Snapshot(String json) {
            this.json = json;
        }

        byte[] encode() {
            return deflate(json.getBytes(StandardCharsets.UTF_8));
        }
    }

    Snapshot snapshot() {
        return snapshot("");
    }

    /** Only an unfinished chart needs to match the journal. Saved charts keep the shared v1 format. */
    Snapshot snapshot(String handoffId) {
        return new Snapshot(json(handoffId));
    }

    byte[] encode() {
        return snapshot().encode();
    }
    /** The trace in these bytes; throws IllegalArgumentException for anything that isn't a v1 ride trace. */
    static RideTrace decode(byte[] bytes) {
        return parse(new String(inflate(bytes), StandardCharsets.UTF_8));
    }

    static RideTrace parse(String json) {
        RideTrace trace = new RideTrace();
        read(json, trace, null);
        return trace;
    }

    static RideTrace restoreCheckpoint(byte[] bytes, String handoffId) {
        RideTrace trace = new RideTrace();
        read(new String(inflate(bytes), StandardCharsets.UTF_8), trace, handoffId);
        return trace;
    }

    /** Sync checks the same fields as a chart reader, without allocating the five series. */
    static int validatedPointCount(byte[] bytes) {
        return read(new String(inflate(bytes), StandardCharsets.UTF_8), null, null);
    }

    private static int read(String json, RideTrace target, String expectedHandoff) {
        Object root;
        try {
            root = Json.parse(json);
        } catch (RuntimeException e) {
            throw new IllegalArgumentException("not a ride trace: " + e.getMessage(), e);
        }
        if (!(root instanceof Map<?, ?> fields)) throw new IllegalArgumentException("not a ride trace");
        if (!fields.containsKey("v") || whole(fields.get("v")) != VERSION)
            throw new IllegalArgumentException("unsupported ride trace version");
        if (fields.containsKey("step") && whole(fields.get("step")) != STEP_S)
            throw new IllegalArgumentException("unsupported step");

        int n = (int) Math.max(0, Math.min(MAX_POINTS, whole(fields.get("n"))));
        long duration = fields.get("durationMs") == null ? 0
                : Math.max(0, Math.min(86400000L, whole(fields.get("durationMs"))));
        if (target != null) {
            target.durationMs = duration;
            if (n > 0) target.ensure(n - 1);
        }
        for (int channel = 0; channel < CHANNELS; channel++) {
            if (fields.get(KEYS[channel]) instanceof List<?> deltas)
                readChannel(deltas, n, channel, target);
        }
        if (fields.get("marks") instanceof List<?> marks) readMarks(marks, target);
        readZones(fields, target);
        // A just-written journal may be ahead of the 15-second chart, or vice versa.
        // Two unmarked files belong to a ride with no recorded handoff, including old versions.
        if (target != null && expectedHandoff != null &&
                !expectedHandoff.equals(fields.containsKey("handoffId") ? fields.get("handoffId") : "")) {
            target.forget(HEART);
        }
        return pointCount(n, duration);
    }

    private static void readMarks(List<?> marks, RideTrace target) {
        for (Object item : marks) {
            if (!(item instanceof Map<?, ?> mark) || !(mark.get("k") instanceof String kind)
                    || mark.get("t") == null) continue;
            int time = (int) Math.max(0, Math.min(86400, whole(mark.get("t"))));
            int paused = mark.get("d") == null ? -1
                    : (int) Math.max(0, Math.min(Integer.MAX_VALUE, whole(mark.get("d"))));
            if (target != null) target.marks.add(new Mark(time, kind,
                    mark.get("mode") instanceof String mode ? mode : null,
                    mark.get("title") instanceof String title ? title : null, paused));
        }
    }

    private static void readZones(Map<?, ?> fields, RideTrace target) {
        if (fields.get("zoneMax") != null) {
            int max = (int) whole(fields.get("zoneMax"));
            if (target != null && Effort.validMax(max)) target.zoneMax = max;
        }
        if (fields.get("zoneMs") instanceof List<?> zones && zones.size() == 5) {
            long[] times = new long[5];
            for (int i = 0; i < times.length; i++) times[i] = Math.max(0, whole(zones.get(i)));
            if (target != null) target.zoneMs = times;
        }
    }

    private static void readChannel(List<?> deltas, int points, int channel, RideTrace target) {
        int count = Math.min(points, deltas.size());
        long value = 0;
        for (int i = 0; i < count; i++) {
            Object delta = deltas.get(i);
            if (delta == null) continue; // A gap leaves the preceding value in effect for the next delta.
            value += whole(delta);
            if (target != null && value >= -100000 && value <= 100000) {
                target.sum[channel][i] = value;
                target.heard[channel][i] = 1;
            }
        }
    }

    private static long whole(Object v){
        if(v instanceof Long)return (Long)v;
        if(v instanceof Double && ((Double)v)==Math.rint((Double)v) && Math.abs((Double)v)<9e15)return (long)(double)(Double)v;
        throw new IllegalArgumentException("expected a whole number, got "+v);
    }
    static byte[] deflate(byte[] input){
        Deflater d=new Deflater(Deflater.BEST_COMPRESSION,true);
        try{
            d.setInput(input);d.finish();ByteArrayOutputStream out=new ByteArrayOutputStream(Math.max(64,input.length/3));byte[] buf=new byte[8192];
            while(!d.finished()){int k=d.deflate(buf);out.write(buf,0,k);}
            return out.toByteArray();
        }finally{d.end();}
    }
    static byte[] inflate(byte[] input){
        if(input==null || input.length==0)throw new IllegalArgumentException("empty ride trace");
        Inflater f=new Inflater(true);
        try{
            // With nowrap, the inflater may want one byte past the end of the stream.
            f.setInput(Arrays.copyOf(input,input.length+1));
            ByteArrayOutputStream out=new ByteArrayOutputStream(input.length*4);byte[] buf=new byte[8192];
            while(!f.finished()){
                int k=f.inflate(buf);
                if(k==0 && (f.needsInput() || f.needsDictionary()))throw new IllegalArgumentException("truncated ride trace");
                out.write(buf,0,k);
                if(out.size()>MAX_JSON_BYTES)throw new IllegalArgumentException("ride trace too large");
            }
            return out.toByteArray();
        }catch(DataFormatException e){throw new IllegalArgumentException("not a ride trace: "+e.getMessage());}
        finally{f.end();}
    }

    // ---------------------------------------------------------------- "Compared with your last ride like this"
    /** What the comparison needs from a saved ride. */
    static final class Summary {
        final String id,rider,mode,title,classUrl;final long durationMs,completedAtMs;final double workJoules,averageWatts,averageHeart;final boolean measured;
        Summary(String id,String rider,String mode,String title,String classUrl,long durationMs,long completedAtMs,boolean measured,double workJoules,double averageWatts,double averageHeart){
            this.id=id==null?"":id;this.rider=rider==null?"":rider;this.mode=mode==null?"free":mode;this.title=title==null?"":title;this.classUrl=classUrl==null?"":classUrl;
            this.durationMs=durationMs;this.completedAtMs=completedAtMs;this.measured=measured;this.workJoules=workJoules;this.averageWatts=averageWatts;this.averageHeart=averageHeart;
        }
    }
    /**
     * The rider's most recent earlier ride "like this" one, or null. Candidates: same rider, another ride, finished before
     * this one, with measured work. First the same class; else the same mode and title at half to twice the length; else the
     * same mode within a quarter of the length.
     */
    static Summary likeThis(List<Summary> rides,Summary ride){
        if(ride==null || ride.completedAtMs<=0)return null;
        Summary sameClass=null,sameTitle=null,sameMode=null;
        for(Summary r:rides){
            if(r==null || !r.measured || r.id.equals(ride.id) || !r.rider.equals(ride.rider) || r.completedAtMs<=0 || r.completedAtMs>=ride.completedAtMs)continue;
            if(!ride.classUrl.isEmpty() && ride.classUrl.equals(r.classUrl) && newer(r,sameClass))sameClass=r;
            if(r.mode.equals(ride.mode) && r.title.equals(ride.title) && r.durationMs>=ride.durationMs*0.5 && r.durationMs<=ride.durationMs*2.0 && newer(r,sameTitle))sameTitle=r;
            if(r.mode.equals(ride.mode) && Math.abs(r.durationMs-ride.durationMs)<=ride.durationMs*0.25 && newer(r,sameMode))sameMode=r;
        }
        return sameClass!=null?sameClass:sameTitle!=null?sameTitle:sameMode;
    }
    private static boolean newer(Summary r,Summary best){return best==null || r.completedAtMs>best.completedAtMs;}
    /** "+38 kJ output · +6 W avg power · −3 bpm avg heart rate" (heart only when both rides heard one). */
    static String comparison(Summary now,Summary then){
        StringBuilder b=new StringBuilder();
        b.append(signed(Math.round((now.workJoules-then.workJoules)/1000.0)," kJ","work"));
        b.append("  ·  ").append(signed(Math.round(now.averageWatts-then.averageWatts)," W","average power"));
        if(now.averageHeart>0 && then.averageHeart>0)b.append("  ·  ").append(signed(Math.round(now.averageHeart-then.averageHeart)," bpm","average heart rate"));
        return b.toString();
    }
    private static String signed(long diff,String unit,String what){return diff==0?"same "+what:(diff>0?"+":"−")+Math.abs(diff)+unit+" "+what;}
}
