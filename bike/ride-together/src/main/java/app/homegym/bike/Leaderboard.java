package app.homegym.bike;

import java.time.*;
import java.time.temporal.TemporalAdjusters;
import java.util.*;

/**
 * Rankings from completed local rides. Estimates are explicit race credits, separate from measured work. Only CALORIES doesn't
 * come from rides: it's what the iPhones shared (CalorieRace). BURNED is what a ride itself took, from its power.
 */
final class Leaderboard {
    enum Period { WEEK, MONTH, ALL }
    enum Metric {
        CALORIES, POINTS, DISTANCE, TIME, WORK, RIDES, BURNED;
        /** What a rider has, in the race of a month with the month's percentage and challenge bonus. */
        long score(Entry e) { return e.race!=null && e.race.counts==this && this!=CALORIES?e.race.share(e.rider,own(e))+e.race.bonus(e.bonus):own(e); }
        long own(Entry e) {
            if(this==CALORIES)return e.calories; // after the rider's percentage, which is a matter of each month
            if(this==POINTS)return e.points; // hundredths of a heart-zone point (ZoneScore)
            if(this==DISTANCE)return Math.round(e.distanceMeters/16.09344); // 0.01 mi, matching display precision
            if(this==TIME)return e.durationMs/1000;
            if(this==WORK)return Math.round(e.workJoules/100.0); // 0.1 kJ, matching display precision
            if(this==BURNED)return e.burned;
            return e.rideCount;
        }
        /** A monthly race score in figures ("8,039", "152.4", "40.27"). Ride time has its units in it: "12 h 8 min". Nobody races on WORK. */
        String figure(long score){
            switch(this){
                case CALORIES:case BURNED:return CalorieRace.text(score);
                case POINTS:return ZoneScore.text(score);
                case TIME:return RideText.hours(score*1000);
                case RIDES:return RideText.count(score);
                default:return RideText.miles(score);
            }
        }
        /** What stands behind that figure: "cal", "pts", "mi", "ride"; nothing behind a time. */
        String unit(long score){
            switch(this){
                case CALORIES:case BURNED:return "cal";
                case POINTS:return "pts";
                case TIME:return "";
                case RIDES:return score==1?"ride":"rides";
                default:return "mi";
            }
        }
        String words(long score){return with(figure(score),score);}
        /** A figure with this score's unit. */
        String with(String figure,long score){String unit=unit(score);return unit.isEmpty()?figure:figure+" "+unit;}
    }
    static final class Ride {
        final String id,rider;
        final long durationMs,completedAtMs;
        final double workJoules,measuredMs,distanceMeters;
        /** Ms in heart zones 1–5 as saved with the ride (zone_ms), or null: what earns points (ZoneScore). */
        final long[] zoneMs;
        final long estimatedPoints;
        Ride(String id,String rider,long durationMs,double workJoules,double measuredMs,long completedAtMs) {
            this(id,rider,durationMs,workJoules,measuredMs,completedAtMs,0);
        }
        Ride(String id,String rider,long durationMs,double workJoules,double measuredMs,long completedAtMs,double distanceMeters) {
            this(id,rider,durationMs,workJoules,measuredMs,completedAtMs,distanceMeters,null);
        }
        Ride(String id,String rider,long durationMs,double workJoules,double measuredMs,long completedAtMs,double distanceMeters,long[] zoneMs) {
            this(id,rider,durationMs,workJoules,measuredMs,completedAtMs,distanceMeters,zoneMs,0);
        }
        Ride(String id,String rider,long durationMs,double workJoules,double measuredMs,long completedAtMs,double distanceMeters,long[] zoneMs,long estimatedPoints) {
            this.zoneMs=zoneMs;this.id=id;this.rider=rider;this.durationMs=durationMs;this.workJoules=workJoules;
            this.measuredMs=measuredMs;this.completedAtMs=completedAtMs;this.distanceMeters=distanceMeters;
            this.estimatedPoints=estimatedPoints;
        }
        long racePoints(){return ZoneScore.racePoints(zoneMs,durationMs,estimatedPoints);}
        /** The calories History shows for it. Whole ones for every ride, so that a month is the sum of what one can read there. */
        long burned(){return measured(workJoules,measuredMs,durationMs)?Math.round(Effort.calories(workJoules)):0;}
    }
    static final class Entry {
        final String rider;
        long durationMs,rideCount,points,calories,burned;
        double workJoules,distanceMeters;
        int rank;
        /** The rule of the month these figures race in, or null outside a race. The challenge bonus is in hundredths of a mile. */
        Race.Rule race;long bonus;
        Entry(String rider) { this.rider=rider; }
        void add(Ride ride) {
            durationMs+=ride.durationMs;rideCount++;
            // A ride without valid measured power still counts its time, never an invented output.
            if(measured(ride.workJoules,ride.measuredMs,ride.durationMs))workJoules+=ride.workJoules;
            if(measuredDistance(ride.distanceMeters,ride.measuredMs,ride.durationMs))distanceMeters+=ride.distanceMeters;
            points+=ride.racePoints();burned+=ride.burned();
        }
    }
    static long weekStart(long now) { return HomeTime.start(HomeTime.day(now).with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY))); }
    static long monthStart(long now) { return HomeTime.start(HomeTime.month(now)); }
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
        return calculate(rides, profiles, metric, period, now, Race.OFF, Collections.emptyMap(), null);
    }
    /**
     * {@code race}: only a month in the measure that decides it is raced, with its percentages and {@code challengeBonus} (hundredths of
     * a mile per rider). {@code moves}: the calories shared so far, or null. They're kept by month, so there's no weekly score.
     */
    static List<Entry> calculate(List<Ride> rides,List<String> profiles,Metric metric,Period period,long now,
                                 Race race,Map<String,Long> challengeBonus,CalorieRace moves) {
        LinkedHashMap<String,Entry> totals=new LinkedHashMap<>();
        Race.Rule rule=period==Period.MONTH?race.at(now):Race.NONE;
        for(String profile:profiles){
            Entry entry=new Entry(profile);totals.put(profile,entry);
            if(rule.counts==metric){entry.race=rule;entry.bonus=challengeBonus.getOrDefault(profile,0L);}
        }
        HashSet<String> seen=new HashSet<>();long start=period==Period.MONTH?monthStart(now):weekStart(now);
        for(Ride ride:rides) {
            if(!countable(ride,now) || !totals.containsKey(ride.rider)
                || (period!=Period.ALL && ride.completedAtMs<start) || !seen.add(ride.id))continue;
            totals.get(ride.rider).add(ride);
        }
        if(moves!=null && period!=Period.WEEK)for(Entry entry:totals.values())
            entry.calories=period==Period.MONTH?moves.score(entry.rider,HomeTime.month(now)):moves.score(entry.rider);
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
}
