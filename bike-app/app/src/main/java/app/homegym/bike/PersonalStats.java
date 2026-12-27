package app.homegym.bike;
import java.util.*;

final class PersonalStats {
    long longestMs,rides,totalMs;double mostWorkJ,bestAverageWatts,longestMeters,totalMeters;
    static PersonalStats calculate(List<Leaderboard.Ride> records,String rider,long now){
        PersonalStats stats=new PersonalStats();HashSet<String> seen=new HashSet<>();
        for(Leaderboard.Ride r:records){
            if(r==null || !rider.equals(r.rider) || r.id==null || r.id.isEmpty() || r.durationMs<1000 || r.durationMs>86400000 || r.completedAtMs<0 || r.completedAtMs>now || !seen.add(r.id))continue;
            stats.rides++;stats.totalMs+=r.durationMs;stats.longestMs=Math.max(stats.longestMs,r.durationMs);
            if(Leaderboard.measuredDistance(r.distanceMeters,r.measuredMs,r.durationMs)){stats.longestMeters=Math.max(stats.longestMeters,r.distanceMeters);stats.totalMeters+=r.distanceMeters;}
            if(Leaderboard.measured(r.workJoules,r.measuredMs,r.durationMs)){stats.mostWorkJ=Math.max(stats.mostWorkJ,r.workJoules);
                if(r.durationMs>=300000 && r.measuredMs>=r.durationMs*.9)stats.bestAverageWatts=Math.max(stats.bestAverageWatts,r.workJoules*1000/r.measuredMs);
            }
        }return stats;
    }
}
