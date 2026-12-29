package app.homegym.bike;

import java.time.*;
import java.time.temporal.IsoFields;
import java.time.temporal.TemporalAdjusters;
import java.util.*;

/**
 * Weekly challenges for two riders (CHALLENGES-DESIGN.md): which three challenges a week gets, how far along they are, who
 * won, and what that pays (a bonus for the monthly race). Which weeks have them is up to the race (Race.challenges).
 *
 * Pure Java, no Android. Swift's RideCore mirrors it line for line (Challenges.swift) and both run the same fixture file,
 * src/test/fixtures/challenges.json, so the bike and both phones agree on every number and every word.
 *
 * Rules that keep it honest:
 * - Only saved, real rides count: never QA-simulated rides (or QA sample rides outside a QA build), never a ride in progress.
 * - Everything is a function of the ISO week and the saved rides. Generation reads only rides
 *   saved before the week began, so a week's challenges never change while it runs.
 * - All arithmetic is in whole numbers (ms, hundredths of a mile, permille), so Java and Swift can't drift apart.
 */
final class ChallengeRules {
    private ChallengeRules(){}
    static final String COOP="coop",H2H="h2h",WILD="wild";
    /** The Event record kind for challenge notifications (new week, lead change, co-op done, head-to-head result). */
    static final String EVENT_KIND="challenge";
    /** A day counts toward days and streaks with at least this much saved riding that day. */
    static final long DAY_MS=10*60000L;
    /** Baselines look back this many weeks. */
    static final int BASE_WEEKS=4;

    // ---------------------------------------------------------------- Inputs

    /**
     * A saved ride as the challenges see it. zoneMs: ms in heart-rate zones 1–5, or null when no heart rate was heard. Every mode
     * counts the same (old "game" rides too).
     */
    static final class Ride {
        final String id,rider,mode;final long durationMs,measuredMs,completedAtMs;final double distanceMeters;
        final long[] zoneMs;final boolean qa;
        Ride(String id,String rider,String mode,long durationMs,long measuredMs,double distanceMeters,long completedAtMs,long[] zoneMs,boolean qa){
            this.id=id==null?"":id;this.rider=rider==null?"":rider;this.mode=mode==null?"":mode;this.durationMs=durationMs;this.measuredMs=measuredMs;
            this.distanceMeters=distanceMeters;this.completedAtMs=completedAtMs;this.zoneMs=zoneMs;this.qa=qa;
        }
    }

    // ---------------------------------------------------------------- Weeks

    static final class Week {
        final String id;final LocalDate monday;final long startMs,endMs;
        final List<Challenge> challenges=new ArrayList<>();
        Week(LocalDate monday){
            this.monday=monday;id=weekId(monday);
            startMs=HomeTime.start(monday);endMs=HomeTime.start(monday.plusWeeks(1));
        }
        Challenge slot(String slot){for(Challenge c:challenges)if(c.slot.equals(slot))return c;return null;}
    }
    /** "2026-W42": the ISO week of the home's Monday. */
    static String weekId(LocalDate monday){return String.format(Locale.US,"%d-W%02d",monday.get(IsoFields.WEEK_BASED_YEAR),monday.get(IsoFields.WEEK_OF_WEEK_BASED_YEAR));}
    /** The Monday of the home's week containing this moment. */
    static LocalDate mondayOf(long at){return HomeTime.day(at).with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));}

    // ---------------------------------------------------------------- Seeded choice (FNV-1a 64 → SplitMix64; mirrored in Swift)

    static long seed(String weekId){
        long h=0xcbf29ce484222325L;
        for(byte b:("ride-together/challenges/"+weekId).getBytes(java.nio.charset.StandardCharsets.UTF_8)){h^=(b&0xff);h*=0x100000001b3L;}
        return h;
    }
    static final class Rng {
        private long state;
        Rng(long seed){state=seed;}
        long next(){
            state+=0x9E3779B97F4A7C15L;long z=state;
            z=(z^(z>>>30))*0xBF58476D1CE4E5B9L;z=(z^(z>>>27))*0x94D049BB133111EBL;return z^(z>>>31);
        }
        int pick(int n){return (int)Long.remainderUnsigned(next(),n);}
    }

    // ---------------------------------------------------------------- Baselines (the four weeks before, per rider)

    /** One rider's usual week, from the BASE_WEEKS weeks before this one (fewer if they started riding more recently). */
    static final class Baseline {
        boolean history;long weeks,minutes,dayTenths,hundredths,zoneMinutes,rideMs,heartRides;
    }
    /** Fallbacks for a rider with no saved rides yet, and floors so a quiet month never makes a challenge trivial. */
    static final long DEFAULT_MINUTES=60,DEFAULT_DAY_TENTHS=20,DEFAULT_HUNDREDTHS=1000,DEFAULT_ZONE_MINUTES=15,DEFAULT_RIDE_MS=30*60000L;
    static final long FLOOR_MINUTES=30,FLOOR_DAY_TENTHS=10,FLOOR_HUNDREDTHS=500,FLOOR_ZONE_MINUTES=10,FLOOR_RIDE_MS=15*60000L;

    static Baseline baseline(List<Ride> clean,String rider,LocalDate monday){
        Baseline b=new Baseline();
        long start=HomeTime.start(monday),from=HomeTime.start(monday.minusWeeks(BASE_WEEKS));
        long first=Long.MAX_VALUE,total=0,count=0,zone=0;double meters=0;
        TreeMap<LocalDate,Long> days=new TreeMap<>();
        for(Ride r:clean){
            if(!r.rider.equals(rider) || r.completedAtMs>=start)continue;
            first=Math.min(first,r.completedAtMs);
            if(r.completedAtMs<from)continue;
            total+=r.durationMs;count++;
            if(measuredDistance(r))meters+=r.distanceMeters;
            long z=zone3(r);if(z>=0){zone+=z;b.heartRides++;}
            LocalDate d=day(r.completedAtMs);days.put(d,(days.containsKey(d)?days.get(d):0)+r.durationMs);
        }
        if(first==Long.MAX_VALUE){
            b.weeks=0;b.minutes=DEFAULT_MINUTES;b.dayTenths=DEFAULT_DAY_TENTHS;b.hundredths=DEFAULT_HUNDREDTHS;b.zoneMinutes=DEFAULT_ZONE_MINUTES;b.rideMs=DEFAULT_RIDE_MS;
            return b;
        }
        b.history=true;
        long sinceFirst=(monday.toEpochDay()-mondayOf(first).toEpochDay())/7;
        b.weeks=Math.max(1,Math.min(BASE_WEEKS,sinceFirst));
        long rideDays=0;for(long ms:days.values())if(ms>=DAY_MS)rideDays++;
        b.minutes=Math.max(FLOOR_MINUTES,total/(60000L*b.weeks));
        b.dayTenths=Math.max(FLOOR_DAY_TENTHS,rideDays*10/b.weeks);
        b.hundredths=Math.max(FLOOR_HUNDREDTHS,Prize.score(meters)/b.weeks);
        b.zoneMinutes=Math.max(FLOOR_ZONE_MINUTES,zone/(60000L*b.weeks));
        b.rideMs=Math.max(FLOOR_RIDE_MS,count==0?0:total/count);
        return b;
    }

    // ---------------------------------------------------------------- The three challenges

    static final class Challenge {
        /** id: "2026-W42/coop". slot: coop, h2h or wild. kind: coop (together) or h2h (head-to-head). */
        final String id,slot,type,kind,title,detail;
        /** coop kinds: the combined target (minutes, hundredths of a mile, zone minutes) or 0 when per rider. */
        final long target;
        /** Per-rider targets (days, streak days) or the h2h baseline each rider is measured against. */
        final LinkedHashMap<String,Long> targets=new LinkedHashMap<>(),baselines=new LinkedHashMap<>();
        Challenge(String week,String slot,String type,String kind,String title,String detail,long target){
            this.id=week+"/"+slot;this.slot=slot;this.type=type;this.kind=kind;this.title=title;this.detail=detail;this.target=target;
        }
    }
    static final String[] COOP_TYPES={"coop-minutes","coop-days","coop-miles"};
    static final String[] H2H_TYPES={"h2h-minutes","h2h-longest","h2h-miles","h2h-days"};

    /** The week's three challenges: one co-op, one head-to-head, one wildcard. */
    static Week generate(LocalDate monday,List<Ride> rides,List<String> riders,boolean includeSamples){return generate(monday,rides,riders,includeSamples,null);}
    /**
     * types: null for the seeded choice; otherwise the three types to use (tests and the shared fixtures, so every type is
     * exercised whatever the seed picks).
     */
    static Week generate(LocalDate monday,List<Ride> rides,List<String> riders,boolean includeSamples,String[] types){
        Week w=new Week(monday);
        List<Ride> clean=clean(rides,riders,w.startMs,includeSamples);
        LinkedHashMap<String,Baseline> base=new LinkedHashMap<>();for(String r:riders)base.put(r,baseline(clean,r,monday));
        if(types==null)types=pick(w.id,base);
        w.challenges.add(make(w.id,COOP,types[0],base,riders));
        w.challenges.add(make(w.id,H2H,types[1],base,riders));
        w.challenges.add(make(w.id,WILD,types[2],base,riders));
        return w;
    }
    /** The seeded choice: a co-op type, a head-to-head type, then a wildcard among those the two can do. */
    static String[] pick(String weekId,Map<String,Baseline> base){
        Rng rng=new Rng(seed(weekId));
        String coop=COOP_TYPES[rng.pick(COOP_TYPES.length)],h2h=H2H_TYPES[rng.pick(H2H_TYPES.length)];
        // The zone wildcard needs what it measures: heart rate from both riders in the last four weeks.
        boolean hearts=true;for(Baseline b:base.values())hearts&=b.heartRides>0;
        ArrayList<String> wild=new ArrayList<>();
        if(hearts)wild.add("wild-zone");
        wild.add("wild-streak");
        return new String[]{coop,h2h,wild.get(rng.pick(wild.size()))};
    }
    private static Challenge make(String week,String slot,String type,Map<String,Baseline> base,List<String> riders){
        long sumMinutes=0,sumHundredths=0,sumZone=0,minDays=Long.MAX_VALUE;
        for(Baseline b:base.values()){sumMinutes+=b.minutes;sumHundredths+=b.hundredths;sumZone+=b.zoneMinutes;minDays=Math.min(minDays,(b.dayTenths+5)/10);}
        Challenge c;StringBuilder d=new StringBuilder();
        switch(type){
            case "coop-minutes":{
                long n=clamp(round5(sumMinutes*11/10),60,900);
                c=new Challenge(week,slot,type,COOP,"Ride "+n+" minutes together","Combined, any kind of ride · your usual is about "+sumMinutes+" min a week",n);
                break;
            }
            case "coop-miles":{
                long n=clamp((sumHundredths*11/10+50)/100*100,1000,20000);
                c=new Challenge(week,slot,type,COOP,"Ride "+(n/100)+" miles together","Combined measured miles · your usual is about "+RaceMath.miles(sumHundredths)+" mi a week",n);
                break;
            }
            case "coop-days":{
                for(String r:riders){long t=clamp((base.get(r).dayTenths+5)/10+1,2,5);d.append(d.length()>0?" · ":"").append(r).append(" ").append(t).append(" days");}
                c=new Challenge(week,slot,type,COOP,"Both hit your ride days",d+" · a day counts with 10+ minutes",0);
                for(String r:riders)c.targets.put(r,clamp((base.get(r).dayTenths+5)/10+1,2,5));
                break;
            }
            case "h2h-minutes":{
                for(String r:riders)d.append(d.length()>0?" · ":"Your usual week: ").append(r).append(" ").append(base.get(r).minutes).append(" min");
                c=new Challenge(week,slot,type,H2H,"Most minutes, vs your usual",d.toString(),0);
                for(String r:riders)c.baselines.put(r,base.get(r).minutes*60000L);
                break;
            }
            case "h2h-longest":{
                for(String r:riders)d.append(d.length()>0?" · ":"Your usual ride: ").append(r).append(" ").append(base.get(r).rideMs/60000).append(" min");
                c=new Challenge(week,slot,type,H2H,"Longest single ride, vs your usual",d.toString(),0);
                for(String r:riders)c.baselines.put(r,base.get(r).rideMs);
                break;
            }
            case "h2h-miles":{
                for(String r:riders)d.append(d.length()>0?" · ":"Your usual week: ").append(r).append(" ").append(RaceMath.miles(base.get(r).hundredths)).append(" mi");
                c=new Challenge(week,slot,type,H2H,"Most miles, vs your usual",d.toString(),0);
                for(String r:riders)c.baselines.put(r,base.get(r).hundredths);
                break;
            }
            case "h2h-days":
                c=new Challenge(week,slot,type,H2H,"Most ride days","A day counts with 10+ minutes · a tie is a tie",0);
                break;
            case "wild-zone":{
                long n=clamp(round5(sumZone*11/10),20,300);
                c=new Challenge(week,slot,type,COOP,"Hold Zone 3+ for "+n+" minutes together","Heart rate in zones 3 to 5 · your usual is about "+sumZone+" min a week",n);
                break;
            }
            case "wild-streak":{
                long n=clamp(minDays,2,4);
                c=new Challenge(week,slot,type,COOP,"Both ride "+n+" days in a row","A day counts with 10+ minutes",0);
                for(String r:riders)c.targets.put(r,n);
                break;
            }
            default:throw new IllegalArgumentException("Unknown challenge type: "+type);
        }
        return c;
    }
    static long clamp(long v,long lo,long hi){return Math.max(lo,Math.min(hi,v));}
    static long round5(long v){return (Math.max(0,v)+2)/5*5;}

    // ---------------------------------------------------------------- Progress

    static final class Progress {
        final Challenge challenge;
        /** Per rider, in the challenge's unit: ms (minutes, longest, zone), hundredths of a mile, days or streak. */
        final LinkedHashMap<String,Long> values=new LinkedHashMap<>();
        /** h2h: each rider's score in permille of their own usual (days: the raw count × 1000). */
        final LinkedHashMap<String,Long> relative=new LinkedHashMap<>();
        /** coop with a combined target: both together in the target's unit. */
        long combined;
        /** open, done, missed (coop); open, won, tied, none (h2h). */
        String status="open";
        /** h2h: who's ahead now ("" when tied or nobody has scored); the winner once the week is over. */
        String leader="",winner="";
        /** coop: when the ride that completed it finished (0 if not done). */
        long doneAt;
        /** Home's row: "75 of 150 min", "Alex 120% · Sam 150%". */
        String line="";
        /** "Done", "Sam leads", "Tied", "Alex won", "Missed", "Not started". */
        String state="";
        /** coop: 0–100, how full the row's bar is. h2h: the first rider's share of the scores, 0–100 (50 when nobody scored). */
        int percent;
        Progress(Challenge c){challenge=c;}
        boolean finished(){return !"open".equals(status);}
    }

    /** Rides that count: these riders', valid, saved by `now`, not QA-simulated (QA samples only when allowed), one per id. */
    static List<Ride> clean(List<Ride> rides,List<String> riders,long now,boolean includeSamples){
        ArrayList<Ride> out=new ArrayList<>();HashSet<String> seen=new HashSet<>();
        for(Ride r:rides){
            if(r==null || r.id.isEmpty() || !riders.contains(r.rider) || r.durationMs<1000 || r.durationMs>86400000L || r.completedAtMs<=0
                || r.completedAtMs>now || (r.qa && !includeSamples) || !seen.add(r.id))continue;
            out.add(r);
        }
        out.sort((a,b)->a.completedAtMs!=b.completedAtMs?Long.compare(a.completedAtMs,b.completedAtMs):a.id.compareTo(b.id));
        return out;
    }
    static boolean measuredDistance(Ride r){return Leaderboard.measuredDistance(r.distanceMeters,r.measuredMs,r.durationMs);}
    /** Ms in zones 3–5, or -1 when the ride has no usable zone record. */
    static long zone3(Ride r){
        if(r.zoneMs==null || r.zoneMs.length!=5)return -1;
        long sum=0;
        try{for(long z:r.zoneMs){if(z<0)return -1;sum=Math.addExact(sum,z);}}catch(ArithmeticException e){return -1;} // a corrupt record never wraps into a "valid" sum
        if(sum>r.durationMs+2000)return -1;
        return r.zoneMs[2]+r.zoneMs[3]+r.zoneMs[4];
    }
    static LocalDate day(long at){return HomeTime.day(at);}

    /** One rider's week so far. */
    static final class Tally {
        long ms,longest,zone,days,streak;double meters;
        private LocalDate currentDay, lastQualified;
        private long dayMs, run;

        long hundredths(){return Prize.score(meters);}

        // Input is ordered by completion time and then ID. A day qualifies only once.
        void add(Ride ride) {
            ms += ride.durationMs;
            longest = Math.max(longest, ride.durationMs);
            if (measuredDistance(ride)) meters += ride.distanceMeters;
            long z = zone3(ride);
            if (z > 0) zone += z;
            LocalDate date = day(ride.completedAtMs);
            if (!date.equals(currentDay)) {
                currentDay = date;
                dayMs = 0;
            }
            boolean alreadyQualified = dayMs >= DAY_MS;
            dayMs += ride.durationMs;
            if (!alreadyQualified && dayMs >= DAY_MS) {
                days++;
                run = lastQualified != null && lastQualified.plusDays(1).equals(date) ? run + 1 : 1;
                lastQualified = date;
                streak = Math.max(streak, run);
            }
        }
    }

    private static LinkedHashMap<String, Tally> emptyTallies(List<String> riders) {
        LinkedHashMap<String, Tally> tally = new LinkedHashMap<>();
        for (String rider : riders) tally.put(rider, new Tally());
        return tally;
    }

    private static LinkedHashMap<String, Tally> tally(List<Ride> weekRides, List<String> riders) {
        LinkedHashMap<String, Tally> tally = emptyTallies(riders);
        for (Ride ride : weekRides) tally.get(ride.rider).add(ride);
        return tally;
    }

    private static int lowerBound(List<Ride> sorted, long time) {
        int lo = 0, hi = sorted.size();
        while (lo < hi) {
            int mid = lo + (hi - lo) / 2;
            if (sorted.get(mid).completedAtMs < time) lo = mid + 1;
            else hi = mid;
        }
        return lo;
    }

    private static List<Ride> inWeek(Week w, List<Ride> sorted) {
        return sorted.subList(lowerBound(sorted, w.startMs), lowerBound(sorted, w.endMs));
    }

    /** Each challenge's progress from the week's saved rides up to `now`. */
    static List<Progress> progress(Week w,List<Ride> rides,List<String> riders,long now,boolean includeSamples){
        if (w.challenges.isEmpty()) return new ArrayList<>();
        return progressForWeek(w, inWeek(w, clean(rides, riders, now, includeSamples)), riders, now);
    }

    private static List<Progress> progressForWeek(Week w, List<Ride> week, List<String> riders, long now) {
        ArrayList<Progress> out = new ArrayList<>();
        LinkedHashMap<String, Tally> totals = tally(week, riders);
        boolean over = now >= w.endMs;
        for (Challenge c : w.challenges) {
            Progress p = evaluate(c, totals, riders);
            if(COOP.equals(c.kind)){
                if(p.status.equals("done")){
                    // Replay each prefix without rescanning its earlier rides.
                    Map<String, Tally> running = emptyTallies(riders);
                    for (Ride ride : week) {
                        running.get(ride.rider).add(ride);
                        if (evaluate(c, running, riders).status.equals("done")) {
                            p.doneAt = ride.completedAtMs;
                            break;
                        }
                    }
                }else if(over)p.status="missed";
            }else if(over){
                if(!p.leader.isEmpty()){p.status="won";p.winner=p.leader;}
                else{boolean any=false;for(long v:p.relative.values())any|=v>0;p.status=any?"tied":"none";}
            }
            describe(p,riders);
            out.add(p);
        }
        return out;
    }
    /** Values and the coop/h2h verdict for one set of rides (status is open or done; leader for h2h). */
    private static Progress evaluate(Challenge c,Map<String,Tally> t,List<String> riders){
        Progress p=new Progress(c);
        for(String r:riders){
            Tally x=t.get(r);long v;
            switch(c.type){
                case "coop-minutes":case "h2h-minutes":v=x.ms;break;
                case "coop-miles":case "h2h-miles":v=x.hundredths();break;
                case "coop-days":case "h2h-days":v=x.days;break;
                case "h2h-longest":v=x.longest;break;
                case "wild-zone":v=x.zone;break;
                default:v=x.streak;break; // wild-streak
            }
            p.values.put(r,v);
        }
        if(COOP.equals(c.kind)){
            boolean done;
            if(c.target>0){
                long sum=0;for(long v:p.values.values())sum+=v;
                boolean ms=c.type.equals("coop-minutes") || c.type.equals("wild-zone");
                p.combined=ms?sum/60000:sum;
                done=ms?sum>=c.target*60000L:sum>=c.target;
            }else{
                done=true;for(String r:riders)done&=p.values.get(r)>=c.targets.get(r);
            }
            if(done)p.status="done";
        }else{
            long top=0;String lead="";boolean tie=false;
            for(String r:riders){
                long v=p.values.get(r),rel;
                Long base=c.baselines.get(r);
                rel=base!=null && base>0?v*1000/base:v*1000;
                p.relative.put(r,rel);
                if(rel>top){top=rel;lead=r;tie=false;}else if(rel==top && rel>0)tie=true;
            }
            p.leader=tie?"":lead;
        }
        return p;
    }
    /** Home's line, state word and bar. */
    private static void describe(Progress p,List<String> riders){
        Challenge c=p.challenge;StringBuilder b=new StringBuilder();
        if(COOP.equals(c.kind)){
            if(c.target>0){
                if(c.type.equals("coop-miles")){b.append(RaceMath.miles(p.combined)).append(" of ").append(c.target/100).append(" mi");}
                else b.append(p.combined).append(" of ").append(c.target).append(" min");
                p.percent=(int)Math.min(100,p.combined*100/Math.max(1,c.target));
            }else{
                long have=0,need=0;
                for(String r:riders){
                    long v=p.values.get(r),t=c.targets.get(r);have+=Math.min(v,t);need+=t;
                    b.append(b.length()>0?" · ":"").append(r).append(" ");
                    b.append(Math.min(v,t)).append("/").append(t);
                }
                p.percent=(int)Math.min(100,have*100/Math.max(1,need));
            }
            p.state=p.status.equals("done")?"Done":p.status.equals("missed")?"Missed":"Together";
            if(p.status.equals("done"))p.percent=100;
        }else{
            boolean relative=!c.baselines.isEmpty();long sum=0;
            for(String r:riders){
                long rel=p.relative.get(r);sum+=rel;
                b.append(b.length()>0?" · ":"").append(r).append(" ");
                if(relative)b.append(rel/10).append("%");else b.append(p.values.get(r));
            }
            // A tug-of-war bar: the first rider's share of the scores (50 when nobody has scored).
            p.percent=sum==0?50:(int)(p.relative.get(riders.get(0))*100/sum);
            switch(p.status){
                case "won":p.state=p.winner+" won";break;
                case "tied":p.state="Tied";break;
                case "none":p.state="No contest";break;
                default:
                    boolean any=false;for(long v:p.relative.values())any|=v>0;
                    p.state=!p.leader.isEmpty()?p.leader+" leads":any?"Tied":"Not started";
            }
        }
        p.line=b.toString();
    }

    // ---------------------------------------------------------------- Rewards

    /**
     * What a finished challenge pays one rider: bonus, kept in hundredths of a mile (never real miles). A month raced on miles adds
     * it as it is, one raced on heart-zone points ×10 (ZoneScore.BONUS_PER_HUNDREDTH_MILE). No other takes any (Race.Rule).
     */
    static final class Reward {
        final String id,week,challengeId,rider;final long bonus,at;
        Reward(String week,Challenge c,String rider,long bonus,long at){
            this.week=week;this.challengeId=c.id;this.rider=rider;this.bonus=bonus;this.at=at;
            id=c.id+"/"+rider;
        }
    }
    static final long COOP_BONUS=50,WIN_BONUS=100,TIE_BONUS=50;

    /** Rewards earned so far: co-op ones as soon as they're done, head-to-head ones once the week is over. */
    static List<Reward> rewards(Week w,List<Progress> progress,List<String> riders){
        ArrayList<Reward> out=new ArrayList<>();
        for(Progress p:progress){
            Challenge c=p.challenge;
            if(p.status.equals("done"))for(String r:riders)out.add(new Reward(w.id,c,r,COOP_BONUS,p.doneAt));
            else if(p.status.equals("won"))out.add(new Reward(w.id,c,p.winner,WIN_BONUS,w.endMs-1));
            else if(p.status.equals("tied"))for(String r:riders)out.add(new Reward(w.id,c,r,TIE_BONUS,w.endMs-1));
        }
        return out;
    }

    // ---------------------------------------------------------------- A week, whole

    static final class Result {
        final Week week;final List<Progress> progress;final List<Reward> rewards;
        Result(Week week,List<Progress> progress,List<Reward> rewards){this.week=week;this.progress=progress;this.rewards=rewards;}
        Progress slot(String slot){for(Progress p:progress)if(p.challenge.slot.equals(slot))return p;return null;}
    }
    static Result result(LocalDate monday,List<Ride> rides,List<String> riders,long now,boolean includeSamples){return result(monday,rides,riders,now,includeSamples,null);}
    static Result result(LocalDate monday,List<Ride> rides,List<String> riders,long now,boolean includeSamples,String[] types){
        Week w=generate(monday,rides,riders,includeSamples,types);List<Progress> p=progress(w,rides,riders,now,includeSamples);
        return new Result(w,p,rewards(w,p,riders));
    }
    private static Result resultWithProgressSource(LocalDate monday, List<Ride> source, List<Ride> sorted,
            List<String> riders, long now, boolean includeSamples) {
        // Baselines still deduplicate at the historical cutoff, not at today's cutoff.
        Week w = generate(monday, source, riders, includeSamples);
        List<Progress> p = progressForWeek(w, inWeek(w, sorted), riders, now);
        return new Result(w, p, rewards(w, p, riders));
    }

    /** This week's challenges, and none in a week without them. */
    static Result current(List<Ride> rides,List<String> riders,long now,Race race,boolean includeSamples){
        LocalDate monday=mondayOf(now);
        return race.challenges(monday)?result(monday,rides,riders,now,includeSamples):new Result(new Week(monday),Collections.emptyList(),Collections.emptyList());
    }
    /** Finished weeks with challenges since the first ride, newest first, at most `max`. */
    static List<Result> past(List<Ride> rides,List<String> riders,long now,int max,Race race,boolean includeSamples){
        ArrayList<Result> out = new ArrayList<>();
        List<Ride> sorted = clean(rides, riders, now, includeSamples);
        if (max <= 0 || sorted.isEmpty()) return out;
        LocalDate start = mondayOf(sorted.get(0).completedAtMs);
        for (LocalDate m = mondayOf(now).minusWeeks(1); !m.isBefore(start) && out.size() < max; m = m.minusWeeks(1)) {
            if (race.challenges(m)) out.add(resultWithProgressSource(m, rides, sorted, riders, now, includeSamples));
        }
        return out;
    }

    /** Head-to-head wins per rider, ties, and co-op challenges done out of tried, over finished weeks. */
    static final class Record {
        final LinkedHashMap<String,Integer> wins=new LinkedHashMap<>();int ties,coopDone,coopTotal;
    }
    static Record record(List<Result> weeks,List<String> riders){
        Record rec=new Record();for(String r:riders)rec.wins.put(r,0);
        for(Result w:weeks)for(Progress p:w.progress){
            if(COOP.equals(p.challenge.kind)){rec.coopTotal++;if(p.status.equals("done"))rec.coopDone++;}
            else if(p.status.equals("won"))rec.wins.put(p.winner,rec.wins.get(p.winner)+1);
            else if(p.status.equals("tied"))rec.ties++;
        }
        return rec;
    }

    /**
     * Bonus (hundredths of a mile) each rider earned in a month of the home, by `now`: every reward dated in that month.
     * This is what the monthly race adds on top of real miles or points (Prize.Bonus); it is never added to the miles themselves.
     */
    static LinkedHashMap<String,Long> bonus(List<Ride> rides,List<String> riders,YearMonth month,long now,Race race,boolean includeSamples){
        LinkedHashMap<String,Long> out=new LinkedHashMap<>();for(String r:riders)out.put(r,0L);
        long from=HomeTime.start(month),to=HomeTime.start(month.plusMonths(1));
        if(now<from)return out;
        List<LocalDate> weeks=new ArrayList<>();
        for(LocalDate m=mondayOf(from),last=mondayOf(Math.min(now,to-1));!m.isAfter(last);m=m.plusWeeks(1))if(race.challenges(m))weeks.add(m);
        if(weeks.isEmpty())return out;
        List<Ride> sorted = clean(rides, riders, now, includeSamples);
        for(LocalDate m:weeks){
            for(Reward r:resultWithProgressSource(m,rides,sorted,riders,now,includeSamples).rewards)
                if(r.bonus>0 && r.at>=from && r.at<to && r.at<=now)out.put(r.rider,out.get(r.rider)+r.bonus);
        }
        return out;
    }

    // ---------------------------------------------------------------- Notifications (Event records, kind "challenge")

    /** One Event record (same shape as EventRules.Event). */
    static final class Note {
        final String recordName,rider,title,body,rideId;final long at;
        Note(String recordName,String rider,String title,String body,long at,String rideId){
            this.recordName=recordName;this.rider=rider==null?"":rider;this.title=title;this.body=body;this.at=at;this.rideId=rideId==null?"":rideId;
        }
        @Override public String toString(){return recordName+": "+title+" | "+body;}
    }
    /**
     * Every challenge notification the week has caused by `now`, oldest first. Record names are deterministic, so posting them
     * again never notifies twice:
     * - event-challenge-new-&lt;week&gt;: "New challenges" on Monday;
     * - event-challenge-lead-&lt;week&gt;-&lt;slot&gt;-&lt;ride id&gt;: "Sam just took the lead on Most minutes, vs your usual" when a ride
     *   takes a head-to-head lead away from the other rider (not the first score of the week, not a tie, at most one a day per
 *   challenge);
     * - event-challenge-done-&lt;week&gt;-&lt;slot&gt;: "Co-op challenge complete!";
     * - event-challenge-result-&lt;week&gt;-&lt;slot&gt;: "Alex won Longest single ride, vs your usual" (or a tie) after the week.
     */
    static List<Note> notes(LocalDate monday,List<Ride> rides,List<String> riders,long now,Race race,boolean includeSamples){
        return race.challenges(monday)?notes(monday,rides,riders,now,race,includeSamples,null):new ArrayList<>();
    }
    /** What a result's alert says it paid in the month it counts for: "+10 bonus pts each". Nothing where that takes no bonus. */
    private static String paid(Race race,long at,long bonus,String to){
        Race.Rule rule=race.at(at);if(!rule.takesBonus())return "";
        String amount=rule.bonusText(bonus);int unit=amount.lastIndexOf(' ');return " · +"+amount.substring(0,unit)+" bonus"+amount.substring(unit)+" "+to;
    }
    static List<Note> notes(LocalDate monday,List<Ride> rides,List<String> riders,long now,Race race,boolean includeSamples,String[] types){
        ArrayList<Note> out=new ArrayList<>();
        Week w = generate(monday, rides, riders, includeSamples, types);
        if(w.challenges.isEmpty() || now<w.startMs)return out;
        StringBuilder titles=new StringBuilder();for(Challenge c:w.challenges)titles.append(titles.length()>0?" · ":"").append(c.title);
        out.add(new Note("event-challenge-new-"+w.id,"","New challenges",titles.toString(),w.startMs,""));
        List<Ride> week = inWeek(w, clean(rides, riders, now, includeSamples));
        for (Progress p : progressForWeek(w, week, riders, now)) {
            Challenge c=p.challenge;
            if(H2H.equals(c.kind)){
                String was="";LocalDate told=null;
                LinkedHashMap<String, Tally> running = emptyTallies(riders);
                for (Ride r : week) {
                    running.get(r.rider).add(r);
                    Progress at = evaluate(c, running, riders);
                    String lead = at.leader;
                    // At most one lead change per challenge and day.
                    if (!lead.isEmpty() && !was.isEmpty() && !lead.equals(was) && !day(r.completedAtMs).equals(told)) {
                        told = day(r.completedAtMs);
                        describe(at, riders);
                        out.add(new Note("event-challenge-lead-"+w.id+"-"+c.slot+"-"+r.id,lead,lead+" just took the lead on "+c.title,at.line+" · ends Sunday",r.completedAtMs,r.id));
                    }
                    if (!lead.isEmpty()) was = lead;
                }
                if(p.status.equals("won") || p.status.equals("tied")){
                    String title=p.status.equals("won")?p.winner+" won "+c.title:"Tied: "+c.title;
                    boolean won=p.status.equals("won");
                    out.add(new Note("event-challenge-result-"+w.id+"-"+c.slot,won?p.winner:"",title,
                        p.line+paid(race,w.endMs-1,won?WIN_BONUS:TIE_BONUS,won?"to "+p.winner:"each"),w.endMs-1,""));
                }
            }else if(p.status.equals("done")){
                out.add(new Note("event-challenge-done-"+w.id+"-"+c.slot,"","Co-op challenge complete!",
                    c.title+paid(race,p.doneAt,COOP_BONUS,"each"),p.doneAt,""));
            }
        }
        out.sort((a,b)->a.at!=b.at?Long.compare(a.at,b.at):a.recordName.compareTo(b.recordName));
        return out;
    }
    /**
     * The notes worth sending now (bike only; the phones just receive them): not already in iCloud, not from before notifications
     * first ran (`since`), and still news: "New challenges" during its week, a lead change within a day, a result within three.
     */
    static List<Note> due(List<Note> notes,long now,long since,Set<String> done){
        ArrayList<Note> out=new ArrayList<>();HashSet<String> names=new HashSet<>();
        for(Note n:notes){
            if(done.contains(n.recordName) || n.at<since || n.at>now || !names.add(n.recordName))continue;
            long age=now-n.at,keep=n.recordName.startsWith("event-challenge-new-")?6*86400000L:n.recordName.startsWith("event-challenge-lead-")?86400000L:3*86400000L;
            if(age<=keep)out.add(n);
        }
        return out;
    }
    /** Hundredths of a mile as the bonus is shown: "1.0", "0.5", "2.25". */
    static String bonusText(long hundredths){
        long h=Math.max(0,hundredths);
        return h%10==0?String.format(Locale.US,"%d.%d",h/100,h%100/10):String.format(Locale.US,"%d.%02d",h/100,h%100);
    }
}
