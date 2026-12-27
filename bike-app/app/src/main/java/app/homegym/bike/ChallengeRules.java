package app.homegym.bike;

import java.time.*;
import java.time.temporal.IsoFields;
import java.time.temporal.TemporalAdjusters;
import java.util.*;

/**
 * Weekly challenges for two riders: which three a week gets, how far along they are, who won, and what that pays (bonus points
 * for the monthly race). Pure Java, no Android.
 *
 * Rules that keep it honest:
 * - Only saved, real rides count: never simulated ones, never a ride in progress.
 * - Everything is a function of the week and the saved rides, so every device that has the rides works out the same answer.
 *   Choosing a week's challenges reads only rides saved before the week began, so they never change while it runs.
 * - All arithmetic is in whole numbers (ms, hundredths, permille), so another language can't drift from this one.
 */
final class ChallengeRules {
    private ChallengeRules(){}
    static final String COOP="coop",H2H="h2h",WILD="wild";
    /** A day counts toward days and streaks with at least this much saved riding. */
    static final long DAY_MS=10*60000L;
    /** Baselines look back this many weeks. */
    static final int BASE_WEEKS=4;

    // ---------------------------------------------------------------- Inputs

    /** A saved ride as the challenges see it. zoneMs: ms in heart-rate zones 1–5, or null when no heart rate was heard. */
    static final class Ride {
        final String id,rider;final long durationMs,measuredMs,completedAtMs;final double distanceMeters;
        final long[] zoneMs;
        Ride(String id,String rider,long durationMs,long measuredMs,double distanceMeters,long completedAtMs,long[] zoneMs){
            this.id=id==null?"":id;this.rider=rider==null?"":rider;this.durationMs=durationMs;this.measuredMs=measuredMs;
            this.distanceMeters=distanceMeters;this.completedAtMs=completedAtMs;this.zoneMs=zoneMs;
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
    /** "2027-W03": the ISO week that starts on this Monday. */
    static String weekId(LocalDate monday){return String.format(Locale.US,"%d-W%02d",monday.get(IsoFields.WEEK_BASED_YEAR),monday.get(IsoFields.WEEK_OF_WEEK_BASED_YEAR));}
    /** The Monday of the week containing this moment. */
    static LocalDate mondayOf(long at){return HomeTime.day(at).with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));}

    // ---------------------------------------------------------------- Seeded choice (FNV-1a 64, then SplitMix64)

    /** The same words in the same order on every device, or two devices would pick different challenges. */
    static final String SEED="ride-together/challenges/";
    static long seed(String weekId){
        long h=0xcbf29ce484222325L;
        for(byte b:(SEED+weekId).getBytes(java.nio.charset.StandardCharsets.UTF_8)){h^=(b&0xff);h*=0x100000001b3L;}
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
        b.hundredths=Math.max(FLOOR_HUNDREDTHS,RaceMath.hundredths(meters)/b.weeks);
        b.zoneMinutes=Math.max(FLOOR_ZONE_MINUTES,zone/(60000L*b.weeks));
        b.rideMs=Math.max(FLOOR_RIDE_MS,count==0?0:total/count);
        return b;
    }

    // ---------------------------------------------------------------- The three challenges

    static final class Challenge {
        /** id: "2027-W03/coop". slot: coop, h2h or wild. kind: coop (together) or h2h (head-to-head). */
        final String id,slot,type,kind,title;
        /** coop kinds: the combined target (minutes, hundredths of a mile, zone minutes) or 0 when per rider. */
        final long target;
        /** Per-rider targets (days, streak days) or the h2h baseline each rider is measured against. */
        final LinkedHashMap<String,Long> targets=new LinkedHashMap<>(),baselines=new LinkedHashMap<>();
        Challenge(String week,String slot,String type,String kind,String title,long target){
            this.id=week+"/"+slot;this.slot=slot;this.type=type;this.kind=kind;this.title=title;this.target=target;
        }
    }
    static final String[] COOP_TYPES={"coop-minutes","coop-days","coop-miles"};
    static final String[] H2H_TYPES={"h2h-minutes","h2h-longest","h2h-miles","h2h-days"};

    /** The week's three challenges: one co-op, one head-to-head, one wildcard. */
    static Week generate(LocalDate monday,List<Ride> rides,List<String> riders){return generate(monday,rides,riders,null);}
    /** types: null for the seeded choice; otherwise the three types to use, so a test reaches every type. */
    static Week generate(LocalDate monday,List<Ride> rides,List<String> riders,String[] types){
        Week w=new Week(monday);
        List<Ride> clean=clean(rides,riders,w.startMs);
        LinkedHashMap<String,Baseline> base=new LinkedHashMap<>();for(String r:riders)base.put(r,baseline(clean,r,monday));
        if(types==null)types=pick(w.id,base);
        w.challenges.add(make(w.id,COOP,types[0],base,riders));
        w.challenges.add(make(w.id,H2H,types[1],base,riders));
        w.challenges.add(make(w.id,WILD,types[2],base,riders));
        return w;
    }
    /** The seeded choice: a co-op type, a head-to-head type, then a wildcard among those the household can do. */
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
        Challenge c;
        switch(type){
            case "coop-minutes":{
                long n=clamp(round5(sumMinutes*11/10),60,900);
                c=new Challenge(week,slot,type,COOP,"Ride "+n+" minutes together",n);
                break;
            }
            case "coop-miles":{
                long n=clamp((sumHundredths*11/10+50)/100*100,1000,20000);
                c=new Challenge(week,slot,type,COOP,"Ride "+(n/100)+" miles together",n);
                break;
            }
            case "coop-days":{
                c=new Challenge(week,slot,type,COOP,"Both hit your ride days",0);
                for(String r:riders)c.targets.put(r,clamp((base.get(r).dayTenths+5)/10+1,2,5));
                break;
            }
            case "h2h-minutes":{
                c=new Challenge(week,slot,type,H2H,"Most minutes, vs your usual",0);
                for(String r:riders)c.baselines.put(r,base.get(r).minutes*60000L);
                break;
            }
            case "h2h-longest":{
                c=new Challenge(week,slot,type,H2H,"Longest single ride, vs your usual",0);
                for(String r:riders)c.baselines.put(r,base.get(r).rideMs);
                break;
            }
            case "h2h-miles":{
                c=new Challenge(week,slot,type,H2H,"Most miles, vs your usual",0);
                for(String r:riders)c.baselines.put(r,base.get(r).hundredths);
                break;
            }
            case "h2h-days":
                c=new Challenge(week,slot,type,H2H,"Most ride days",0);
                break;
            case "wild-zone":{
                long n=clamp(round5(sumZone*11/10),20,300);
                c=new Challenge(week,slot,type,COOP,"Hold Zone 3+ for "+n+" minutes together",n);
                break;
            }
            case "wild-streak":{
                long n=clamp(minDays,2,4);
                c=new Challenge(week,slot,type,COOP,"Both ride "+n+" days in a row",0);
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
        /** coop with a combined target: the household total in the target's unit. */
        long combined;
        /** open, done, missed (coop); open, won, tied, none (h2h). */
        String status="open";
        /** h2h: who's ahead now ("" when tied or nobody has scored); the winner once the week is over. */
        String leader="",winner="";
        /** coop: when the ride that completed it finished (0 if not done). */
        long doneAt;
        /** coop: 0–100, how full the row's bar is. h2h: the first rider's share of the scores, 0–100 (50 when nobody scored). */
        int percent;
        Progress(Challenge c){challenge=c;}
    }

    /** Rides that count: by these riders, valid, saved by `now`, one per id. */
    static List<Ride> clean(List<Ride> rides,List<String> riders,long now){
        ArrayList<Ride> out=new ArrayList<>();HashSet<String> seen=new HashSet<>();
        for(Ride r:rides){
            if(r==null || r.id.isEmpty() || !riders.contains(r.rider) || r.durationMs<1000 || r.durationMs>86400000L || r.completedAtMs<=0
                || r.completedAtMs>now || !seen.add(r.id))continue;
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

        long hundredths(){return RaceMath.hundredths(meters);}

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
    static List<Progress> progress(Week w,List<Ride> rides,List<String> riders,long now){
        return progressForWeek(w, inWeek(w, clean(rides, riders, now)), riders, now);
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
            p.percent=percent(p,riders);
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
    /** How full the bar is. */
    private static int percent(Progress p,List<String> riders){
        Challenge c=p.challenge;
        if(p.status.equals("done"))return 100;
        if(COOP.equals(c.kind)){
            if(c.target>0)return (int)Math.min(100,p.combined*100/c.target);
            long have=0,need=0;
            for(String r:riders){long t=c.targets.get(r);have+=Math.min(p.values.get(r),t);need+=t;}
            return (int)Math.min(100,have*100/Math.max(1,need));
        }
        long sum=0;for(long v:p.relative.values())sum+=v;
        return sum==0?50:(int)(p.relative.get(riders.get(0))*100/sum);
    }

    // ---------------------------------------------------------------- Rewards

    /** What a finished challenge pays one rider: bonus points for the monthly race, in hundredths of a point. */
    static final class Reward {
        final String id,week,challengeId,rider;final long bonus,at;
        Reward(String week,Challenge c,String rider,long bonus,long at){
            this.week=week;this.challengeId=c.id;this.rider=rider;this.bonus=bonus;this.at=at;
            id=c.id+"/"+rider;
        }
    }
    static final long COOP_BONUS=500,WIN_BONUS=1000,TIE_BONUS=500;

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
    static Result result(LocalDate monday,List<Ride> rides,List<String> riders,long now,String[] types){
        Week w=generate(monday,rides,riders,types);List<Progress> p=progress(w,rides,riders,now);
        return new Result(w,p,rewards(w,p,riders));
    }
    private static Result result(LocalDate monday, List<Ride> source, List<Ride> sorted, List<String> riders, long now) {
        // Baselines still deduplicate at the week's own start, not at today's cutoff.
        Week w = generate(monday, source, riders);
        List<Progress> p = progressForWeek(w, inWeek(w, sorted), riders, now);
        return new Result(w, p, rewards(w, p, riders));
    }

    /** This week's challenges. */
    static Result current(List<Ride> rides,List<String> riders,long now){return result(mondayOf(now),rides,riders,now,null);}
    /** Finished weeks since these riders' first ride, newest first, at most `max`. */
    static List<Result> past(List<Ride> rides,List<String> riders,long now,int max){
        ArrayList<Result> out = new ArrayList<>();
        List<Ride> sorted = clean(rides, riders, now);
        if (sorted.isEmpty()) return out;
        LocalDate start = mondayOf(sorted.get(0).completedAtMs);
        for (LocalDate m = mondayOf(now).minusWeeks(1); !m.isBefore(start) && out.size() < max; m = m.minusWeeks(1)) {
            out.add(result(m, rides, sorted, riders, now));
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

    /** Bonus points (hundredths) each rider earned in a calendar month, by `now`: every reward dated in that month. */
    static LinkedHashMap<String,Long> bonus(List<Ride> rides,List<String> riders,YearMonth month,long now){
        LinkedHashMap<String,Long> out=new LinkedHashMap<>();for(String r:riders)out.put(r,0L);
        long from=HomeTime.start(month.atDay(1)),to=HomeTime.start(month.plusMonths(1).atDay(1));
        List<Ride> sorted=clean(rides,riders,now);
        if(now<from || sorted.isEmpty())return out;
        LocalDate m=mondayOf(Math.max(from,sorted.get(0).completedAtMs)),last=mondayOf(Math.min(now,to-1));
        for(;!m.isAfter(last);m=m.plusWeeks(1))
            for(Reward r:result(m,rides,sorted,riders,now).rewards)
                if(r.at>=from && r.at<to && r.at<=now)out.put(r.rider,out.get(r.rider)+r.bonus);
        return out;
    }
}
