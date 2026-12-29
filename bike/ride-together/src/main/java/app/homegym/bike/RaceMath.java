package app.homegym.bike;

import java.time.*;
import java.util.*;

/**
 * The edge Race tab's numbers: where the rider stands this month and this week. This ride's miles and minutes are always
 * kept apart from saved totals (they count once the ride is saved), and distance is compared in hundredths of a mile,
 * the board's own rounding, so a tie here is a tie there. No Android, no estimates.
 */
final class RaceMath {
    private RaceMath(){}
    /** EMPTY: nobody has miles. PASSING: behind on saved miles, ahead counting this ride. SOLO: no one to race. */
    enum Kind {EMPTY, LEAD, PASSING, TIED, BEHIND, SOLO}

    static final class Standing {
        final Kind kind;final String rival;
        /** In the metric's score (Leaderboard.Metric): the rider's saved total, this ride, and the rival's. */
        final long saved,live,theirs;
        /** What the race counts. */
        final Leaderboard.Metric metric;
        Standing(Kind kind,String rival,long saved,long live,long theirs){this(kind,rival,saved,live,theirs,Leaderboard.Metric.DISTANCE);}
        Standing(Kind kind,String rival,long saved,long live,long theirs,Leaderboard.Metric metric){this.kind=kind;this.rival=rival;this.saved=saved;this.live=live;this.theirs=theirs;this.metric=metric;}
        /** "0.81 mi", "12 pts" or "420 cal". */
        String amount(long value){return metric.words(value);}
        private String what(){
            switch(metric){
                case CALORIES:case BURNED:return "calories";
                case POINTS:return "points";
                case TIME:return "ride time";
                case RIDES:return "rides";
                default:return "miles";
            }
        }
        long mine(){return saved+live;}
        /** How much further this rider must go to be strictly ahead (0 once ahead). */
        long toPass(){return kind==Kind.BEHIND || kind==Kind.TIED?theirs-mine()+1:0;}
        /** How far ahead this rider is, counting this ride (0 unless ahead). */
        long lead(){return kind==Kind.LEAD || kind==Kind.PASSING?mine()-theirs:0;}
        /** "0.81 mi to pass Sam", "You lead Sam by 1.59 mi", "This ride puts you 0.12 mi ahead of Sam". */
        String line(){
            switch(kind){
                case EMPTY:return "No "+what()+" on the board yet this month";
                case SOLO:return amount(mine())+" this month";
                case TIED:return "All square with "+rival;
                case BEHIND:return amount(toPass())+" to pass "+rival;
                case PASSING:return "This ride puts you "+amount(lead())+" ahead of "+rival;
                default:return "You lead "+rival+" by "+amount(lead());
            }
        }
        /** The Race tab's scoreboard figure ("0.81 mi", "All square", "—") and the words after it ("to pass Sam"). */
        String figure(){
            switch(kind){
                case EMPTY:return "—";
                case TIED:return "All square";
                case SOLO:return amount(mine());
                case BEHIND:return amount(toPass());
                default:return amount(lead());
            }
        }
        String words(){
            switch(kind){
                case EMPTY:return "No "+what()+" yet this month";
                case TIED:return "with "+rival;
                case SOLO:return "this month";
                case BEHIND:return "to pass "+rival;
                default:return "ahead of "+rival;
            }
        }
    }
    /** What this ride adds, in the units of the saved entries the Board and the race panel use. The Move ring's calories count once the iPhone has them. */
    static long liveScore(Leaderboard.Metric metric, RideEngine engine){
        switch(metric){
            case CALORIES:return 0;
            case POINTS:return ZoneScore.points(engine.zoneMs.clone(),engine.durationMs);
            case BURNED:return engine.measuredMs>0?Math.round(engine.calories()):0;
            case TIME:return engine.durationMs/1000;
            case RIDES:return engine.durationMs>=1000?1:0;
            default:return engine.measuredMs>0?hundredths(engine.distanceMeters):0;
        }
    }
    /** The same on top of {@code saved}, the rider's total so far. */
    static long liveScore(Leaderboard.Metric metric,RideEngine engine,Leaderboard.Entry saved){
        long alone=liveScore(metric,engine);
        return alone<=0?0:adds(metric,saved,alone,engine.durationMs,engine.distanceMeters);
    }
    /**
     * How much a total grows with a ride that scores {@code alone} by itself. Miles and minutes are rounded as the Board rounds them, the
     * two together and once: otherwise the panel could say 24.77 mi ahead with 24.78 on the Board behind it.
     */
    static long adds(Leaderboard.Metric metric,Leaderboard.Entry saved,long alone,long durationMs,double meters){
        long before=metric.own(saved),grows;
        switch(metric){
            case DISTANCE:grows=hundredths(saved.distanceMeters+meters)-hundredths(saved.distanceMeters);break;
            case TIME:grows=(saved.durationMs+durationMs)/1000-saved.durationMs/1000;break;
            default:grows=alone;
        }
        Race.Rule race=saved.race;
        return race==null || race.counts!=metric?grows:race.share(saved.rider,before+grows)-race.share(saved.rider,before);
    }
    /** The board's rounding: 0.01 mi. Negative or missing distance counts as none. */
    static long hundredths(double meters){return Double.isNaN(meters) || meters<=0?0:Math.round(meters/16.09344);}
    /** Miles as the app shows them: hundredths under 100 mi, tenths above. */
    static String miles(long hundredths){return RideText.miles(hundredths);}

    /**
     * Where {@code me} stands against the best of the other riders. {@code savedMeters} holds each rider's saved distance
     * this month; {@code liveMeters} is this unfinished ride's distance (0 when not riding), shown on top, never merged.
     */
    static Standing standing(String me,Map<String,Double> savedMeters,double liveMeters){
        LinkedHashMap<String,Long> saved=new LinkedHashMap<>();
        for(Map.Entry<String,Double> e:savedMeters.entrySet())saved.put(e.getKey(),hundredths(e.getValue()==null?0:e.getValue()));
        return standing(me,saved,hundredths(liveMeters),Leaderboard.Metric.DISTANCE);
    }
    /**
     * The same in the race's own unit ({@code metric}'s score). {@code savedTotals} holds each rider's saved total this month;
     * {@code liveTotal} is this unfinished ride's, shown on top, never merged.
     */
    static Standing standing(String me,Map<String,Long> savedTotals,long liveTotal,Leaderboard.Metric metric){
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
        return new Standing(kind,rival,saved,live,theirs,metric);
    }

    /** Whole days left in the home's month after today; 0 on the last day. */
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
