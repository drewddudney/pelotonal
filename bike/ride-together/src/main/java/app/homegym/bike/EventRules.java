package app.homegym.bike;

import java.time.*;
import java.util.*;
import java.util.function.Predicate;

/**
 * A home's notifications: which saved rides, lead changes, finished prize months and weekly goals
 * become iCloud "Event" records (the iPhones subscribe to them), and their exact wording. Pure Java, unit-tested.
 * Record names are deterministic, so a retried upload never notifies twice.
 */
final class EventRules {
    private EventRules(){}
    static final String RIDE="ride",LEAD="lead",MONTH="month",GOAL="goal";

    /** A saved ride as the event rules see it. Zero means "not measured". */
    static final class Ride {
        final String id,rider,title;
        final long durationMs,completedAtMs,heartMs;
        final double workJoules,measuredMs,distanceMeters,averageHeart;
        final boolean qaSimulated;
        Ride(String id,String rider,String title,long durationMs,double measuredMs,double workJoules,double distanceMeters,
             long heartMs,double averageHeart,long completedAtMs,boolean qaSimulated){
            this.id=id==null?"":id;this.rider=rider==null?"":rider;this.title=title==null?"":title;
            this.durationMs=durationMs;this.measuredMs=measuredMs;this.workJoules=workJoules;this.distanceMeters=distanceMeters;
            this.heartMs=heartMs;this.averageHeart=averageHeart;this.completedAtMs=completedAtMs;this.qaSimulated=qaSimulated;
        }
        /** Ms in heart zones 1–5 (zone_ms), or null: the race's points (ZoneScore). */
        long[] zoneMs;
        long estimatedPoints;
        Ride zones(long[] zoneMs){this.zoneMs=zoneMs;return this;}
        Ride estimate(long value){estimatedPoints=value;return this;}
        Leaderboard.Ride score(){return new Leaderboard.Ride(id,rider,durationMs,workJoules,measuredMs,completedAtMs,distanceMeters,zoneMs,heartMs>0?0:estimatedPoints);}
    }

    /** One Event record: fields kind, rider, title, body, at, rideId (rider/rideId empty when not applicable). */
    static final class Event {
        final String recordName,kind,rider,title,body,rideId;final long at;
        Event(String recordName,String kind,String rider,String title,String body,long at,String rideId){
            this.recordName=recordName;this.kind=kind;this.rider=rider;this.title=title;this.body=body;this.at=at;this.rideId=rideId;
        }
        @Override public String toString(){return recordName+": "+title+" | "+body;}
    }

    // ---- Which rides notify ----

    /** Only real rides saved after notifications first ran (rides restored or re-uploaded from before never notify). */
    static boolean notifies(Ride r,List<String> riders,long since,long now){
        return r!=null && !r.qaSimulated && riders.contains(r.rider) && r.completedAtMs>=since && Leaderboard.countable(r.score(),now);
    }

    /**
     * Every event one new ride causes, in order: the ride itself, a lead change, a weekly goal reached. bonus: the weekly
     * challenges' bonus miles, which count in the race (Prize.Bonus); null for none.
     */
    static List<Event> forRide(List<Ride> all, Ride current, List<String> riders, Race race,
            Map<String, Long> goalMinutes, long now, Prize.Bonus bonus) {
        List<Event> events = new ArrayList<>();
        events.add(ride(current));
        Event lead = lead(all, current, riders, race, now, bonus);
        if (lead != null) events.add(lead);
        Long minutes = goalMinutes.get(current.rider);
        Event goal = goal(all, current, minutes == null ? 0 : minutes);
        if (goal != null) events.add(goal);
        return events;
    }

    /** Retry a partially uploaded ride. Its deterministic record names prevent duplicate notices. */
    static Set<String> confirmedRides(Map<String, List<Event>> byRide, Set<String> created) {
        Set<String> confirmed = new HashSet<>();
        byRide.forEach((id, events) -> {
            if (events.stream().allMatch(event -> created.contains(event.recordName))) confirmed.add(id);
        });
        return confirmed;
    }

    // ---- kind "ride" ----

    /** "Sam finished a ride" / "Watching Hulu · 6.42 mi · 32:10 · 245 cal · avg 142 bpm" (only what was measured). */
    static Event ride(Ride r){
        String name=Ui.cleanTitle(RideText.title(r.title.trim())); // as the bike's pages show it
        StringBuilder b=new StringBuilder(name.isEmpty()?"Free Ride":name);
        if(Leaderboard.measuredDistance(r.distanceMeters,r.measuredMs,r.durationMs) && Prize.score(r.distanceMeters)>0)b.append(" · ").append(Ui.miles(r.distanceMeters)).append(" mi");
        b.append(" · ").append(RideText.time(r.durationMs));
        long kcal=Leaderboard.measured(r.workJoules,r.measuredMs,r.durationMs)?Math.round(Effort.calories(r.workJoules)):0;
        if(kcal>0)b.append(" · ").append(kcal).append(" cal");
        if(r.heartMs>0 && Effort.validHeart(r.averageHeart))b.append(" · avg ").append(Math.round(r.averageHeart)).append(" bpm");
        return new Event("event-ride-"+r.id,RIDE,r.rider,r.rider+" finished a ride",b.toString(),r.completedAtMs,r.id);
    }

    // ---- kind "lead" ----

    /**
     * When this ride makes its rider the sole leader of the current month of the race.
     * Standings are taken as of the ride (rides completed up to it), with and without it, by the board's rules.
     * A ride that only ties, extends a lead, or falls in an earlier month (its result is announced instead) is silent.
     * So is a calorie month: a ride decides nothing there, and the iPhone that counts itself ahead posts the alert.
     */
    static Event lead(List<Ride> all, Ride r, List<String> riders, Race race, long now, Prize.Bonus bonus) {
        YearMonth month = HomeTime.month(r.completedAtMs);
        Race.Rule rule = race.at(month);
        if (!month.equals(HomeTime.month(now)) || !rule.on() || rule.counts == Leaderboard.Metric.CALORIES) return null;

        List<Leaderboard.Ride> scores = previousScores(all, r, Leaderboard.monthStart(r.completedAtMs), false);
        Prize.Month before = Prize.month(scores, riders, month, r.completedAtMs, race, bonus, null);
        scores.add(r.score());
        Prize.Month after = Prize.month(scores, riders, month, r.completedAtMs, race, bonus, null);
        if (after.winners.size() != 1 || !after.winners.get(0).equals(r.rider)
                || before.winners.equals(after.winners)) return null;

        String runnerUp = "";
        long best = -1;
        for (String rider : after.riders()) {
            if (rider.equals(r.rider) || after.total(rider) <= best) continue;
            best = after.total(rider);
            runnerUp = rider;
        }
        String body = "Up " + rule.counts.words(after.lead()) + (runnerUp.isEmpty() ? "" : " on " + runnerUp)
                + " in " + monthName(month) + " · " + daysLeft(r.completedAtMs)
                + (rule.dollars > 0 ? " · " + Ui.money(rule.dollars) + " on the line" : "");
        return new Event("event-lead-" + r.id, LEAD, r.rider, r.rider + " takes the lead", body, r.completedAtMs, r.id);
    }

    /** Keep input order for duplicate IDs. Other rides at the same instant count as previous. */
    private static List<Leaderboard.Ride> previousScores(List<Ride> rides, Ride current, long start, boolean sameRider) {
        List<Leaderboard.Ride> scores = new ArrayList<>();
        for (Ride ride : rides) {
            if (ride.completedAtMs < start || ride.completedAtMs > current.completedAtMs) continue;
            if (ride.qaSimulated || ride.id.equals(current.id)) continue;
            if (!sameRider || ride.rider.equals(current.rider)) scores.add(ride.score());
        }
        return scores;
    }

    /** "20 days left", "1 day left" or "last day" in the month containing this moment. */
    static String daysLeft(long at){
        int left=RaceMath.daysLeft(at);
        return left==0?"last day":left+" day"+(left==1?"":"s")+" left";
    }

    // ---- kind "month" ----

    /**
     * Finished months of the race still to announce: complete, ended after notifications
     * first ran (so a fresh install never announces old months), and not already announced on this bike. Oldest first.
     */
    static List<YearMonth> pendingMonths(Race race, long since, long now, Predicate<String> announced) {
        YearMonth current = HomeTime.month(now);
        List<YearMonth> pending = new ArrayList<>();
        for (YearMonth month = HomeTime.month(since); month.isBefore(current); month = month.plusMonths(1)) {
            if (race.at(month).on() && !announced.test(month.toString())) pending.add(month);
        }
        return pending;
    }

    /**
     * Include empty months, but never request challenge bonuses for months we already posted. A calorie month still waiting
     * for an iPhone's final number is left out; it stays pending and is asked for again on the next sync.
     */
    static List<Prize.Month> dueMonths(List<Ride> all, List<String> riders, List<YearMonth> pending,
            long now, Race race, Prize.Bonus bonus, CalorieRace moves) {
        if (pending.isEmpty()) return Collections.emptyList();
        Map<YearMonth, List<Leaderboard.Ride>> scores = new LinkedHashMap<>();
        for (YearMonth month : pending) scores.put(month, new ArrayList<>());
        long start = HomeTime.start(pending.get(0));
        for (Ride ride : all) {
            if (ride.qaSimulated || ride.completedAtMs < start) continue;
            YearMonth month = HomeTime.month(ride.completedAtMs);
            List<Leaderboard.Ride> bucket = scores.get(month);
            if (bucket != null) bucket.add(ride.score());
        }
        List<Prize.Month> results = new ArrayList<>();
        scores.forEach((month, rides) -> {
            Prize.Month result = Prize.month(rides, riders, month, now, race, bonus, moves);
            if (result.complete) results.add(result);
        });
        return results;
    }

    /** "Alex wins October!" / "+$100 to the New Shoes fund · Alex 41.20 mi, Sam 38.90 mi" (or pts, or cal), plus ties and empty months. */
    static Event month(Prize.Month m,Map<String,String> fundNames){
        String name=monthName(m.month),title,body,rider="";
        StringBuilder totals=new StringBuilder();
        ArrayList<String> order=new ArrayList<>(m.winners);for(String r:m.riders())if(!order.contains(r))order.add(r);
        for(String r:order){
            totals.append(totals.length()>0?", ":"").append(r).append(" ")
                .append(m.metric()==Leaderboard.Metric.DISTANCE && m.rule.percent(r)==100?Ui.miles(m.standings.get(r).distanceMeters)+" mi":m.metric().words(m.total(r)-m.bonusScore(r)));
            if(m.bonusScore(r)>0)totals.append(" + ").append(m.rule.bonusText(m.bonus(r)).replaceAll(" .*","")).append(" bonus"); // weekly challenges, never merged
        }
        if(m.winners.isEmpty()){
            title="No winner in "+name;body=(m.calories()?"No calories in ":m.metric()==Leaderboard.Metric.POINTS?"No heart-zone points in ":"No rides in ")+name+(m.rule.dollars>0?", so no prize":"");
        }else if(m.winners.size()==1){
            rider=m.winners.get(0);String fund=fundNames.get(rider);
            title=rider+" wins "+name+"!";
            body=m.rule.dollars==0?totals.toString():"+"+Ui.money(m.dollars.get(rider))+" to "+(fund==null || fund.trim().isEmpty()?rider+"’s":"the "+fund.trim())+" fund · "+totals;
        }else{
            title=join(m.winners)+" tie for "+name+"!";
            body=(m.rule.dollars>0?"Split "+Ui.money(m.rule.dollars/m.winners.size())+" each · ":"")+totals;
        }
        return new Event("event-month-"+m.key(),MONTH,rider,title,body,m.endMs,"");
    }

    // ---- kind "goal" ----

    /**
     * When this ride takes its rider past their weekly minutes goal (Monday–Sunday).
     * The record name is per rider and week, so it notifies at most once a week even if the goal changes.
     */
    static Event goal(List<Ride> all, Ride r, long goalMinutes) {
        if (goalMinutes <= 0) return null;
        Leaderboard.Ride current = r.score();
        if (!Leaderboard.countable(current, r.completedAtMs)) return null;
        long start = Leaderboard.weekStart(r.completedAtMs);
        List<Leaderboard.Ride> scores = previousScores(all, r, start, true);
        scores.add(current);
        Leaderboard.Entry weekTotal = Leaderboard.calculate(scores, Collections.singletonList(r.rider),
                Leaderboard.Metric.TIME, Leaderboard.Period.WEEK, r.completedAtMs).get(0);
        // The current ID occurs exactly once, so its duration is the entire change this week.
        long target = goalMinutes * 60000;
        if (weekTotal.durationMs - r.durationMs >= target || weekTotal.durationMs < target) return null;
        LocalDate week = HomeTime.day(start);
        String body = (weekTotal.durationMs / 60000) + " of " + goalMinutes + " min this week · "
                + weekTotal.rideCount + (weekTotal.rideCount == 1 ? " ride" : " rides");
        return new Event("event-goal-" + r.rider + "-" + week, GOAL, r.rider,
                r.rider + " reached the weekly goal", body, r.completedAtMs, r.id);
    }

    // ---- Names ----

    static String monthName(YearMonth m){return m.getMonth().getDisplayName(java.time.format.TextStyle.FULL,Locale.US);}
    private static String join(List<String> names){
        if(names.size()<=2)return String.join(" and ",names);
        return String.join(", ",names.subList(0,names.size()-1))+" and "+names.get(names.size()-1);
    }
}
