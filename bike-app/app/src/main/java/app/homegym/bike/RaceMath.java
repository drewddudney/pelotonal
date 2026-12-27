package app.homegym.bike;

import java.time.LocalDate;
import java.util.*;

/**
 * Where the rider stands this month and this week. This ride's miles, points and minutes are always kept apart from saved
 * totals (they count once the ride is saved), and are compared in hundredths, the board's own rounding, so a tie here is a
 * tie there.
 */
final class RaceMath {
    private RaceMath(){}
    /** EMPTY: nobody has miles. PASSING: behind on saved miles, ahead counting this ride. SOLO: no one to race. */
    enum Kind {EMPTY, LEAD, PASSING, TIED, BEHIND, SOLO}

    static final class Standing {
        final Kind kind;final String rival;
        /** Hundredths of a mile, or of a heart-zone point when {@link #points}: the rider's saved total, this ride, and the rival's. */
        final long saved,live,theirs;
        /** The race is heart-zone points (ZoneScore), not distance. */
        final boolean points;
        Standing(Kind kind,String rival,long saved,long live,long theirs,boolean points){this.kind=kind;this.rival=rival;this.saved=saved;this.live=live;this.theirs=theirs;this.points=points;}
        /** "0.81 mi" or "12 pts". */
        String amount(long value){return points?ZoneScore.text(value)+" pts":miles(value)+" mi";}
        long mine(){return saved+live;}
        /** How much further this rider must go to be strictly ahead (0 once ahead). */
        long toPass(){return kind==Kind.BEHIND || kind==Kind.TIED?theirs-mine()+1:0;}
        /** How far ahead this rider is, counting this ride (0 unless ahead). */
        long lead(){return kind==Kind.LEAD || kind==Kind.PASSING?mine()-theirs:0;}
    }
    /** Same units as the saved entries used by the Board and race panel. */
    static long liveScore(Leaderboard.Metric metric, RideEngine engine){
        if(metric==Leaderboard.Metric.POINTS)return ZoneScore.points(engine.zoneMs.clone(),engine.durationMs);
        return engine.measuredMs>0?hundredths(engine.distanceMeters):0;
    }
    /** The board's rounding: 0.01 mi. Negative or missing distance counts as none. */
    static long hundredths(double meters){return Double.isNaN(meters) || meters<=0?0:Math.round(meters/16.09344);}
    /** Miles as the app shows them: hundredths under 100 mi, tenths above. */
    static String miles(long hundredths){return RideText.miles(hundredths);}

    /**
     * Where {@code me} stands against the best of the other riders, in the race's own unit: hundredths of a mile, or (points)
     * hundredths of a heart-zone point. {@code savedTotals} holds each rider's saved total this month; {@code liveTotal} is this
     * unfinished ride's, shown on top, never merged.
     */
    static Standing standing(String me,Map<String,Long> savedTotals,long liveTotal,boolean points){
        Long own=savedTotals.get(me);long saved=Math.max(0,own==null?0:own),live=Math.max(0,liveTotal);
        String rival=null;long theirs=0;
        for(Map.Entry<String,Long> e:savedTotals.entrySet()){
            if(e.getKey().equals(me))continue;long h=Math.max(0,e.getValue()==null?0:e.getValue());
            if(rival==null || h>theirs){rival=e.getKey();theirs=h;}
        }
        long mine=saved+live;Kind kind;
        if(rival==null)kind=mine==0?Kind.EMPTY:Kind.SOLO;
        else if(mine==0 && theirs==0)kind=Kind.EMPTY;
        else if(mine==theirs)kind=Kind.TIED;
        else if(mine<theirs)kind=Kind.BEHIND;
        else kind=live>0 && saved<=theirs?Kind.PASSING:Kind.LEAD;
        return new Standing(kind,rival,saved,live,theirs,points);
    }

    /** Whole days left in the month after today; 0 on the last day. */
    static int daysLeft(long now){LocalDate d=HomeTime.day(now);return d.lengthOfMonth()-d.getDayOfMonth();}
    static String daysLeftText(long now){int n=daysLeft(now);return n==0?"Last day of the month":n+" day"+(n==1?"":"s")+" left";}

    /** Saved weekly minutes, rounded like Home's goal card; this ride's minutes as its clock shows them. */
    static long savedMinutes(long savedMs){return Math.round(Math.max(0,savedMs)/60000.0);}
    static long liveMinutes(long liveMs){return Math.max(0,liveMs)/60000;}
    /** Minutes still to ride for the weekly goal, counting this ride (0 when reached or when there's no goal). */
    static long goalLeft(long goalMinutes,long savedMs,long liveMs){return goalMinutes<=0?0:Math.max(0,goalMinutes-savedMinutes(savedMs)-liveMinutes(liveMs));}
    /** True only when this ride is what takes the week past its goal. */
    static boolean goalByThisRide(long goalMinutes,long savedMs,long liveMs){return goalMinutes>0 && savedMinutes(savedMs)<goalMinutes && goalLeft(goalMinutes,savedMs,liveMs)==0;}

    /** Fractions of the goal ring for saved and this ride's time, together never more than a full ring. */
    static float[] goalArcs(long goalMinutes,long savedMs,long liveMs){
        if(goalMinutes<=0)return new float[]{0,0};
        double goal=goalMinutes*60000.0;float saved=(float)Math.min(1,Math.max(0,savedMs)/goal);
        return new float[]{saved,(float)Math.min(1-saved,Math.max(0,liveMs)/goal)};
    }
    /** Fractions of a race bar for saved and this ride's points, against the highest total on the board (0 when empty). */
    static float[] bar(long saved,long live,long highest){return bar((double)saved,(double)live,(double)highest);}
    /** Fractions of a race bar for saved and this ride's distance, against the longest total on the board (0 when empty). */
    static float[] bar(double savedMeters,double liveMeters,double longestMeters){
        if(!(longestMeters>0))return new float[]{0,0};
        float saved=(float)Math.min(1,Math.max(0,savedMeters)/longestMeters);
        return new float[]{saved,(float)Math.min(1-saved,Math.max(0,liveMeters)/longestMeters)};
    }
}
