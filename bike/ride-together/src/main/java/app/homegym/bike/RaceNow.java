package app.homegym.bike;

import java.util.*;

/**
 * The ride that is going on, counted in the race as if it were saved this moment. The Board, its prize and the race panel all take it
 * from here, so that they say the same as each other and as the riding page. Once it is saved, or discarded, nothing of it is left here.
 */
final class RaceNow {
    private RaceNow(){}

    /** The unfinished ride, running or paused; null without one. */
    static Leaderboard.Ride ride(RideService r,long now){return r==null?null:ride(r.sessionId,r.rider,r.engine,now);}
    static Leaderboard.Ride ride(String session,String rider,RideEngine e,long now){
        if(!e.active && e.durationMs<=0)return null;
        return new Leaderboard.Ride(session,rider,e.durationMs,e.workJoules,e.measuredMs,now,e.distanceMeters,e.zoneMs.clone());
    }
    /** The saved rides and this one; the standings, the prize and the bars then count it by their own rules. */
    static List<Leaderboard.Ride> with(List<Leaderboard.Ride> saved,Leaderboard.Ride now){
        if(now==null)return saved;
        List<Leaderboard.Ride> all=new ArrayList<>(saved);all.add(now);return all;
    }
    /** What it adds to its rider's score. Nothing in calories: those count once the iPhone has them. */
    static long adds(Leaderboard.Metric metric,Leaderboard.Ride now){
        return now==null?0:metric.score(Leaderboard.calculate(Collections.singletonList(now),Collections.singletonList(now.rider),
                metric,Leaderboard.Period.ALL,now.completedAtMs).get(0));
    }
    /** What it adds to {@code saved}, its rider's total so far (RaceMath.adds). */
    static long adds(Leaderboard.Metric metric,Leaderboard.Entry saved,Leaderboard.Ride now){
        long alone=adds(metric,now);
        return alone<=0?0:RaceMath.adds(metric,saved,alone,now.durationMs,now.distanceMeters);
    }
}
