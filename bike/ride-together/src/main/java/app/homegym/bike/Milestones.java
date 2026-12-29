package app.homegym.bike;

import java.util.Map;

/**
 * Which real milestones a ride just crossed, for the shell's toasts: a whole mile, the weekly goal, passing the other rider.
 * Built on RaceMath's rounding (hundredths of a mile, the board's own), so a toast never disagrees with the Race tab. Pure Java.
 */
final class Milestones {
    private Milestones(){}
    /** At most one toast this often. */
    static final long TOAST_GAP_MS=60000;

    /** The whole mile this ride just reached (1, 2, …) as the app shows miles, or 0. */
    static int mileReached(double rideBeforeM,double rideNowM){
        long before=RaceMath.hundredths(rideBeforeM)/100,now=RaceMath.hundredths(rideNowM)/100;
        return now>before?(int)now:0;
    }
    /** This ride just took {@code me} from level or behind to strictly ahead of a rival who has saved miles this month. */
    static String passed(String me,Map<String,Double> savedMeters,double rideBeforeM,double rideNowM){
        RaceMath.Standing before=RaceMath.standing(me,savedMeters,rideBeforeM),now=RaceMath.standing(me,savedMeters,rideNowM);
        return now.rival!=null && now.theirs>0 && before.mine()<=before.theirs && now.mine()>now.theirs?now.rival:null;
    }
    /** The same in the race's own unit ({@code metric}'s score): saved totals and this ride's, before and now. */
    static String passed(String me,Map<String,Long> saved,long rideBefore,long rideNow,Leaderboard.Metric metric){
        if(metric==Leaderboard.Metric.RIDES)return null; // getting on the bike is no overtaking
        RaceMath.Standing before=RaceMath.standing(me,saved,rideBefore,metric),now=RaceMath.standing(me,saved,rideNow,metric);
        return now.rival!=null && now.theirs>0 && before.mine()<=before.theirs && now.mine()>now.theirs?now.rival:null;
    }
    /** This ride's time just took the week to its goal (rounded as the Race tab shows it); a goal already met is no news. */
    static boolean goalReached(long goalMinutes,long savedWeekMs,long rideBeforeMs,long rideNowMs){
        return !RaceMath.goalByThisRide(goalMinutes,savedWeekMs,rideBeforeMs) && RaceMath.goalByThisRide(goalMinutes,savedWeekMs,rideNowMs);
    }
    /** A toast may show now: none yet ({@code lastAt}<0), or the last was at least a minute ago. */
    static boolean toastDue(long lastAt,long now){return lastAt<0 || now-lastAt>=TOAST_GAP_MS;}
}
