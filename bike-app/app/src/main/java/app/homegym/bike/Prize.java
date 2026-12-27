package app.homegym.bike;

import java.time.YearMonth;
import java.util.*;

/**
 * The household's optional monthly prize. The home server sets the amount and the first month; without a server there is none.
 * In each calendar month the rider with the most heart-zone points wins, ties split it, and a month nobody scored pays
 * nothing. Worked out from saved rides only. The app keeps the tally; no money moves.
 */
final class Prize {
    private Prize(){}

    static final class Month {
        final YearMonth month;final long startMs,endMs;final boolean complete;
        /** Riding points per rider in hundredths, without challenge bonuses. */
        final LinkedHashMap<String,Long> points=new LinkedHashMap<>();
        /** Weekly challenge bonus per rider, hundredths of a point (ChallengeRules). Counted in the race, shown apart. */
        final LinkedHashMap<String,Long> bonus=new LinkedHashMap<>();
        final LinkedHashMap<String,Integer> dollars=new LinkedHashMap<>();
        final ArrayList<String> winners=new ArrayList<>();
        Month(YearMonth month,boolean complete){
            this.month=month;this.complete=complete;
            startMs=HomeTime.start(month.atDay(1));endMs=HomeTime.start(month.plusMonths(1).atDay(1));
        }
        long points(String rider){return points.getOrDefault(rider,0L);}
        long bonus(String rider){return bonus.getOrDefault(rider,0L);}
        boolean hasBonus(){for(long b:bonus.values())if(b>0)return true;return false;}
        /** A rider's race total: riding points and challenge bonus, in hundredths. */
        long total(String rider){return points(rider)+bonus(rider);}
        /** The gap between the top two race totals. */
        long lead(){
            long first=0,second=0;
            for(String rider:points.keySet()){long v=total(rider);if(v>=first){second=first;first=v;}else if(v>second)second=v;}
            return first-second;
        }
    }
    /** The weekly challenges' bonus for a month, hundredths of a point per rider, as earned by {@code now}. */
    interface Bonus {Map<String,Long> hundredths(YearMonth month,long now);}

    static Month current(List<Leaderboard.Ride> rides,List<String> riders,long now,Bonus bonus){
        YearMonth ym=HomeTime.month(now);
        Month m=begin(ym,ym.minusMonths(1),riders,now,bonus);
        Set<String> seen=new HashSet<>();
        for(Leaderboard.Ride ride:rides)
            if(Leaderboard.countable(ride,now) && ride.completedAtMs>=m.startMs && ride.completedAtMs<m.endMs)add(m,seen,ride);
        finish(m,0);
        return m;
    }
    /** Every finished month since the prize started, newest first. */
    static List<Month> completed(List<Leaderboard.Ride> rides,List<String> riders,YearMonth start,long now,Bonus bonus,int dollars){
        LinkedHashMap<YearMonth,Month> months=new LinkedHashMap<>();
        if(start==null)return new ArrayList<>();
        YearMonth last=HomeTime.month(now).minusMonths(1);
        for(YearMonth ym=last;!ym.isBefore(start);ym=ym.minusMonths(1))months.put(ym,begin(ym,last,riders,now,bonus));
        if(months.isEmpty())return new ArrayList<>();
        Map<YearMonth,Set<String>> seen=new HashMap<>();
        long from=months.get(start).startMs,to=months.get(last).endMs;
        for(Leaderboard.Ride ride:rides){
            if(!Leaderboard.countable(ride,now) || ride.completedAtMs<from || ride.completedAtMs>=to)continue;
            YearMonth ym=HomeTime.month(ride.completedAtMs);
            add(months.get(ym),seen.computeIfAbsent(ym,ignored->new HashSet<>()),ride);
        }
        for(Month m:months.values())finish(m,dollars);
        return new ArrayList<>(months.values());
    }

    private static Month begin(YearMonth ym,YearMonth last,List<String> riders,long now,Bonus bonus){
        Month m=new Month(ym,!ym.isAfter(last));
        for(String rider:riders){m.points.put(rider,0L);m.dollars.put(rider,0);}
        Map<String,Long> extra=bonus==null?null:bonus.hundredths(ym,now);
        if(extra!=null)for(String rider:riders){Long value=extra.get(rider);if(value!=null && value>0)m.bonus.put(rider,value);}
        return m;
    }
    private static void add(Month month,Set<String> seen,Leaderboard.Ride ride){
        // Claim the ID in input order, including when its first record has no points.
        if(!month.points.containsKey(ride.rider) || !seen.add(ride.id))return;
        month.points.put(ride.rider,month.points(ride.rider)+ride.racePoints());
    }
    private static void finish(Month month,int dollars){
        long best=0;
        for(String rider:month.points.keySet())best=Math.max(best,month.total(rider));
        if(best>0)for(String rider:month.points.keySet())if(month.total(rider)==best)month.winners.add(rider);
        if(month.complete)for(String winner:month.winners)month.dollars.put(winner,dollars/month.winners.size());
    }

    static LinkedHashMap<String,Integer> totals(List<Month> months,List<String> riders){
        LinkedHashMap<String,Integer> t=new LinkedHashMap<>();for(String r:riders)t.put(r,0);
        for(Month m:months)for(Map.Entry<String,Integer> e:m.dollars.entrySet())t.put(e.getKey(),t.get(e.getKey())+e.getValue());
        return t;
    }
    static int monthsWon(List<Month> months,String rider){int n=0;for(Month m:months)if(m.winners.contains(rider))n++;return n;}
    /** Null: no prize has been set up. */
    static YearMonth parseStart(String value){try{return value==null?null:YearMonth.parse(value);}catch(RuntimeException e){return null;}}
}
