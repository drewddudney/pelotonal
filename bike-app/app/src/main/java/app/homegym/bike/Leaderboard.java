package app.homegym.bike;

import java.time.DayOfWeek;
import java.time.temporal.TemporalAdjusters;
import java.util.*;

/** Rankings from saved rides. Only measured numbers count. */
final class Leaderboard {
    enum Period { WEEK, MONTH, ALL }
    enum Metric {
        POINTS, DISTANCE, TIME, WORK, RIDES;
        long score(Entry e) {
            if(this==POINTS)return e.points; // hundredths of a heart-zone point (ZoneScore)
            if(this==DISTANCE)return Math.round(e.distanceMeters/16.09344); // 0.01 mi, matching display precision
            if(this==TIME)return e.durationMs/1000;
            if(this==WORK)return Math.round(e.workJoules/100.0); // 0.1 kJ, matching display precision
            return e.rideCount;
        }
    }
    static final class Ride {
        final String id,rider;
        final long durationMs,completedAtMs;
        final double workJoules,measuredMs,distanceMeters;
        /** Ms in heart zones 1–5 as saved with the ride (zone_ms), or null: the race's points (ZoneScore). */
        final long[] zoneMs;
        Ride(String id,String rider,long durationMs,double workJoules,double measuredMs,long completedAtMs) {
            this(id,rider,durationMs,workJoules,measuredMs,completedAtMs,0);
        }
        Ride(String id,String rider,long durationMs,double workJoules,double measuredMs,long completedAtMs,double distanceMeters) {
            this(id,rider,durationMs,workJoules,measuredMs,completedAtMs,distanceMeters,null);
        }
        Ride(String id,String rider,long durationMs,double workJoules,double measuredMs,long completedAtMs,double distanceMeters,long[] zoneMs) {
            this.zoneMs=zoneMs;this.id=id;this.rider=rider;this.durationMs=durationMs;this.workJoules=workJoules;
            this.measuredMs=measuredMs;this.completedAtMs=completedAtMs;this.distanceMeters=distanceMeters;
        }
        long racePoints(){return ZoneScore.points(zoneMs,durationMs);}
    }
    static final class Entry {
        final String rider;
        long durationMs,rideCount,points;
        double workJoules,distanceMeters;
        int rank;
        Entry(String rider) { this.rider=rider; }
    }
    static long weekStart(long now) {
        return HomeTime.start(HomeTime.day(now).with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY)));
    }
    static long monthStart(long now) { return HomeTime.start(HomeTime.day(now).withDayOfMonth(1)); }
    /** Only observed, plausible work counts; missing/invalid power never becomes an estimate. */
    static boolean measured(double workJoules,double measuredMs,long durationMs) {
        return Double.isFinite(workJoules) && workJoules>=0 && Double.isFinite(measuredMs)
            && measuredMs>0 && measuredMs<=durationMs+2000 && workJoules<=measuredMs/1000.0*2500;
    }
    /** Distance is derived from measured power only, so it needs the same measured coverage as work. */
    static boolean measuredDistance(double meters,double measuredMs,long durationMs) {
        return Double.isFinite(meters) && meters>=0 && Double.isFinite(measuredMs) && measuredMs>0
            && measuredMs<=durationMs+2000 && meters<=RideEngine.maxDistance(measuredMs)+1;
    }
    static boolean countable(Ride ride,long now) {
        return ride!=null && ride.id!=null && !ride.id.isEmpty() && ride.durationMs>=1000 && ride.durationMs<=86400000
            && ride.completedAtMs>=0 && ride.completedAtMs<=now;
    }
    static List<Entry> calculate(List<Ride> rides,List<String> profiles,Metric metric,Period period,long now) {
        return calculate(rides, profiles, metric, period, now, Collections.emptyMap());
    }
    static List<Entry> calculate(List<Ride> rides,List<String> profiles,Metric metric,Period period,long now,
                                 Map<String,Long> challengeBonus) {
        LinkedHashMap<String,Entry> totals=new LinkedHashMap<>();
        for(String profile:profiles)totals.put(profile,new Entry(profile));
        HashSet<String> seen=new HashSet<>();long start=period==Period.MONTH?monthStart(now):weekStart(now);
        for(Ride ride:rides) {
            if(!countable(ride,now) || !totals.containsKey(ride.rider)
                || (period!=Period.ALL && ride.completedAtMs<start) || !seen.add(ride.id))continue;
            Entry entry=totals.get(ride.rider);entry.durationMs+=ride.durationMs;entry.rideCount++;
            // A ride without valid measured power still counts its time, never an invented output.
            if(measured(ride.workJoules,ride.measuredMs,ride.durationMs))entry.workJoules+=ride.workJoules;
            if(measuredDistance(ride.distanceMeters,ride.measuredMs,ride.durationMs))entry.distanceMeters+=ride.distanceMeters;
            entry.points+=ride.racePoints();
        }
        // Challenge bonuses count only in the monthly race.
        if(period==Period.MONTH && metric==Metric.POINTS){
            for(Entry entry:totals.values())
                entry.points+=challengeBonus.getOrDefault(entry.rider,0L);
        }
        ArrayList<Entry> result=new ArrayList<>(totals.values());
        result.sort((a,b)->Long.compare(metric.score(b),metric.score(a)));
        long prior=-1;int priorRank=0;
        for(int i=0;i<result.size();i++) {
            Entry entry=result.get(i);long score=metric.score(entry);
            if(score==0) { entry.rank=0;continue; }
            entry.rank=score==prior?priorRank:i+1;prior=score;priorRank=entry.rank;
        }
        return result;
    }
    /** Which days of the current calendar month this rider saved a countable ride. */
    static boolean[] monthRideDays(List<Ride> rides,String rider,long now) {
        boolean[] days=new boolean[HomeTime.day(now).lengthOfMonth()];long start=monthStart(now);HashSet<String> seen=new HashSet<>();
        for(Ride ride:rides) {
            if(!countable(ride,now) || !rider.equals(ride.rider) || ride.completedAtMs<start || !seen.add(ride.id))continue;
            days[HomeTime.day(ride.completedAtMs).getDayOfMonth()-1]=true;
        }
        return days;
    }
}
