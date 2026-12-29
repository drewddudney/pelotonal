package app.homegym.bike;

import java.time.*;
import java.util.*;

/**
 * How the months of a race came out, each by its own rule (Race.Rule): who had how much, who won, and what the winner got where the
 * home has a prize for it. Ties split it. A month nobody scored pays nothing. Everything comes from saved rides, except for the
 * months that go by what each iPhone counted (CalorieRace).
 */
final class Prize {
    private Prize(){}

    static final class Month {
        final YearMonth month;final Race.Rule rule;final long startMs,endMs;
        /** Over, and nothing in it can still change. A calorie month waits for everybody's final reading. */
        final boolean complete;
        /** Everybody's own figures, with the month's rule and their challenge bonus in them. In the order of the riders. */
        final LinkedHashMap<String,Leaderboard.Entry> standings=new LinkedHashMap<>();
        /** Each rider's month as their iPhone last shared it (calorie months). Nobody listed has shared nothing yet. */
        final LinkedHashMap<String,CalorieRace.Total> burned=new LinkedHashMap<>();
        final LinkedHashMap<String,Integer> dollars=new LinkedHashMap<>();
        final ArrayList<String> winners=new ArrayList<>();
        Month(YearMonth month,Race.Rule rule,boolean complete){
            this.month=month;this.rule=rule;this.complete=complete;startMs=HomeTime.start(month);endMs=HomeTime.start(month.plusMonths(1));
        }
        String key(){return month.toString();}
        Set<String> riders(){return standings.keySet();}
        Leaderboard.Metric metric(){return rule.counts;}
        /** Whether it goes by what the iPhones count. */
        boolean calories(){return rule.counts==Leaderboard.Metric.CALORIES;}
        /** Weekly challenge bonus per rider, hundredths of a mile (ChallengeRules). Counted in the race, always shown apart from what was ridden. */
        long bonus(String rider){Leaderboard.Entry e=standings.get(rider);return e==null?0:e.bonus;}
        /** The same in the race's unit. */
        long bonusScore(String rider){return rule.bonus(bonus(rider));}
        /** A rider's race total in the measure's own whole numbers: their part of what they did, and their bonus. */
        long total(String rider){Leaderboard.Entry e=standings.get(rider);return e==null?0:rule.counts.score(e);}
        /** The gap between the top two race totals. */
        long lead(){
            long first=0,second=0;
            for(String rider:riders()){long v=total(rider);if(v>=first){second=first;first=v;}else if(v>second)second=v;}
            return first-second;
        }
    }
    /** The weekly challenges' bonus for a month, hundredths of a mile per rider, as earned by `now` (ChallengeRules.bonus). */
    interface Bonus {Map<String,Long> hundredths(YearMonth month,long now);}
    static long score(double meters){return Math.round(meters/16.09344);} // 0.01 mi, as displayed

    private static YearMonth lastCompletedMonth(long now){return HomeTime.month(now).minusMonths(1);}

    /** {@code moves}: the calories shared so far, or null where no month goes by them. */
    static Month month(List<Leaderboard.Ride> rides,List<String> riders,YearMonth ym,long now,Race race,Bonus bonus,CalorieRace moves){
        Month m = beginMonth(ym, lastCompletedMonth(now), riders, now, race.at(ym), bonus, moves);
        Set<String> seen = new HashSet<>();
        for (Leaderboard.Ride ride : rides) {
            if (Leaderboard.countable(ride, now) && ride.completedAtMs >= m.startMs
                    && ride.completedAtMs < m.endMs) addRide(m, seen, ride);
        }
        finishMonth(m, now);
        return m;
    }

    private static Month beginMonth(YearMonth ym, YearMonth lastCompleted, List<String> riders,
            long now, Race.Rule rule, Bonus bonus, CalorieRace moves) {
        boolean ended = !ym.isAfter(lastCompleted), calories = rule.counts == Leaderboard.Metric.CALORIES;
        boolean complete = ended;
        LinkedHashMap<String, CalorieRace.Total> burned = new LinkedHashMap<>();
        if (calories) for (String rider : riders) {
            CalorieRace.Total total = moves == null ? null : moves.total(rider, ym);
            // A fast phone cannot settle a past month early. Keep the reading for the next refresh.
            if (total == null || (ended && total.readAt > now)) {
                complete = false;
                continue;
            }
            burned.put(rider, total);
            complete &= total.isFinal();
        }
        Month m = new Month(ym, rule, complete);
        m.burned.putAll(burned);
        Map<String, Long> extra = bonus == null || !rule.takesBonus() ? Collections.emptyMap() : bonus.hundredths(ym, now);
        for (String rider : riders) {
            Leaderboard.Entry entry = new Leaderboard.Entry(rider);
            entry.race = rule;
            entry.bonus = Math.max(0, extra.getOrDefault(rider, 0L));
            CalorieRace.Total total = burned.get(rider);
            if (total != null) entry.calories = rule.share(rider, total.calories);
            m.standings.put(rider, entry);
            m.dollars.put(rider, 0);
        }
        return m;
    }

    private static void addRide(Month month, Set<String> seen, Leaderboard.Ride ride) {
        // Claim the ID in input order, including when its first record has nothing usable.
        Leaderboard.Entry entry = month.standings.get(ride.rider);
        if (entry != null && seen.add(ride.id)) entry.add(ride);
    }

    private static void finishMonth(Month month, long now) {
        if (!month.rule.on()) return;
        // A live lead needs a reading from each phone. After the boundary they must all be final.
        if (month.calories() && (month.burned.size() < month.standings.size()
                || (now >= month.endMs && !month.complete))) return;
        long best = 0;
        for (String rider : month.riders()) best = Math.max(best, month.total(rider));
        if (best > 0) for (String rider : month.riders()) {
            if (month.total(rider) == best) month.winners.add(rider);
        }
        if (month.complete) for (String winner : month.winners) {
            month.dollars.put(winner, month.rule.dollars / month.winners.size());
        }
    }
    /**
     * Every finished month that was raced, newest first, back to the first rule's or the first ride. A calorie month that's over but
     * still waits for an iPhone is in the list too: not complete, nothing paid.
     */
    static List<Month> completed(List<Leaderboard.Ride> rides,List<String> riders,long now,Race race,Bonus bonus,CalorieRace moves){
        LinkedHashMap<YearMonth, Month> months = new LinkedHashMap<>();
        YearMonth last = lastCompletedMonth(now), start = race.start(rides, riders, now);
        if (start == null) return new ArrayList<>();
        for (YearMonth ym = last; !ym.isBefore(start); ym = ym.minusMonths(1)) {
            Race.Rule rule = race.at(ym);
            if (rule.on()) months.put(ym, beginMonth(ym, last, riders, now, rule, bonus, moves));
        }
        if (months.isEmpty()) return new ArrayList<>();
        Map<YearMonth, Set<String>> seen = new HashMap<>();
        long from = HomeTime.start(start), to = HomeTime.start(last.plusMonths(1));
        for (Leaderboard.Ride ride : rides) {
            if (!Leaderboard.countable(ride, now) || ride.completedAtMs < from || ride.completedAtMs >= to) continue;
            YearMonth ym = HomeTime.month(ride.completedAtMs);
            Month month = months.get(ym);
            if (month != null) addRide(month, seen.computeIfAbsent(ym, ignored -> new HashSet<>()), ride);
        }
        for (Month m : months.values()) finishMonth(m, now);
        return new ArrayList<>(months.values());
    }
    static Month current(List<Leaderboard.Ride> rides,List<String> riders,long now,Race race,Bonus bonus,CalorieRace moves){
        return month(rides,riders,HomeTime.month(now),now,race,bonus,moves);
    }
    static LinkedHashMap<String,Integer> totals(List<Month> months,List<String> riders){
        LinkedHashMap<String,Integer> t=new LinkedHashMap<>();for(String r:riders)t.put(r,0);
        for(Month m:months)for(Map.Entry<String,Integer> e:m.dollars.entrySet())t.put(e.getKey(),t.get(e.getKey())+e.getValue());
        return t;
    }
    static int monthsWon(List<Month> months,String rider){int n=0;for(Month m:months)if(m.complete && m.winners.contains(rider))n++;return n;}
}
