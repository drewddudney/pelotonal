package app.homegym.bike;

import java.time.*;
import java.util.*;
import java.util.function.UnaryOperator;

/**
 * The monthly race between the riders of a home: who races, and by which rule each month went. There is none until somebody turns it
 * on: on the home's server, or on a bike without one in the Control Center (RaceSheet). It starts over on the 1st.
 *
 * A month keeps the rule it was raced by. A change holds from its month on, so that no result of a month that's over moves.
 */
final class Race {
    /** What a month can go by on a bike without a server, in the order it's offered. */
    static final List<Leaderboard.Metric> CHOICES=Collections.unmodifiableList(Arrays.asList(Leaderboard.Metric.DISTANCE,
            Leaderboard.Metric.BURNED,Leaderboard.Metric.TIME,Leaderboard.Metric.RIDES,Leaderboard.Metric.POINTS));
    /** The same on the home's server and in this bike's settings, and the red Move ring, which only the riders' iPhones can count. */
    private static final List<String> KEYS=Arrays.asList("distance","calories","time","rides","points","move");
    private static final List<Leaderboard.Metric> COUNTS=Arrays.asList(Leaderboard.Metric.DISTANCE,
            Leaderboard.Metric.BURNED,Leaderboard.Metric.TIME,Leaderboard.Metric.RIDES,Leaderboard.Metric.POINTS,Leaderboard.Metric.CALORIES);
    /** Unknown words are a race this app can't count: then there is none. */
    static Leaderboard.Metric counts(Object key){int at=key instanceof String?KEYS.indexOf(key):-1;return at<0?null:COUNTS.get(at);}
    static String key(Leaderboard.Metric counts){return counts==null?null:KEYS.get(COUNTS.indexOf(counts));}

    /** How the months from {@link #from} on are decided, until the next rule. */
    static final class Rule {
        /** The first month it holds for; null for every month back to the first ride. */
        final YearMonth from;
        /** What the month goes by, or null without a race. */
        final Leaderboard.Metric counts;
        /** Three challenges a week, for two riders. */
        final boolean challenges;
        /** What a month's winner gets in whole dollars; 0 for a race that pays nothing. */
        final int dollars;
        /** How much of a rider's score counts, 1–100. Who isn't listed counts in full. */
        final Map<String,Integer> percent;

        Rule(YearMonth from,Leaderboard.Metric counts,boolean challenges){this(from,counts,challenges,0,Collections.emptyMap());}
        Rule(YearMonth from,Leaderboard.Metric counts,boolean challenges,int dollars,Map<String,Integer> percent){
            if(counts!=null && !COUNTS.contains(counts))throw new IllegalArgumentException("Nobody can race on "+counts);
            this.from=from;this.counts=counts;this.challenges=counts!=null && challenges;this.dollars=counts==null?0:Math.max(0,dollars);
            LinkedHashMap<String,Integer> parts=new LinkedHashMap<>();
            percent.forEach((rider,part)->{if(part!=null && part>=1 && part<100)parts.put(rider,part);});
            this.percent=Collections.unmodifiableMap(parts);
        }
        boolean on(){return counts!=null;}
        int percent(String rider){return percent.getOrDefault(rider,100);}
        /** Whole numbers, half up, so that the bike, the phones and the server always agree. */
        long share(String rider,long score){return (Math.max(0,score)*percent(rider)+50)/100;}
        /** "0.95", or null when everything counts. */
        String multiplier(String rider){int p=percent(rider);return p==100?null:String.format(Locale.US,"%d.%02d",p/100,p%100);}
        /** Challenges add to a race for miles or for points, and to no other. */
        boolean paysBonus(){return challenges && takesBonus();}
        boolean takesBonus(){return counts==Leaderboard.Metric.DISTANCE || counts==Leaderboard.Metric.POINTS;}
        /** A challenge bonus, kept in hundredths of a mile, in what this month counts. */
        long bonus(long hundredthsMile){
            long b=Math.max(0,hundredthsMile);return counts==Leaderboard.Metric.DISTANCE?b:counts==Leaderboard.Metric.POINTS?b*ZoneScore.BONUS_PER_HUNDREDTH_MILE:0;
        }
        /** The same as people read it: "1.0 mi" or "10 pts". */
        String bonusText(long hundredthsMile){
            return counts==Leaderboard.Metric.DISTANCE?ChallengeRules.bonusText(hundredthsMile)+" mi":ZoneScore.bonusText(hundredthsMile)+" pts";
        }
        private Rule since(YearMonth month){return new Rule(month,counts,challenges,dollars,percent);}
        private boolean same(Rule o){return counts==o.counts && challenges==o.challenges && dollars==o.dollars && percent.equals(o.percent) && Objects.equals(from,o.from);}
    }
    /** A month nobody raced. */
    static final Rule NONE=new Rule(null,null,false);
    static final Race OFF=new Race(Collections.emptyList(),Collections.emptyList(),null,false,null);

    /** Oldest first. */
    final List<Rule> rules;
    /** Who races; empty for every rider of the home (RiderProfiles.racers). */
    final List<String> riders;
    /** The Monday the weekly challenges began, where that isn't simply the first one of a month with them. */
    final LocalDate challengesFrom;
    /** Whether somebody of this bike who doesn't race sees the Board too. */
    final boolean guests;
    /** The month a rule without a first one was chosen in on this bike: until it's over, a change replaces the rule. */
    private final YearMonth chosen;

    /** One rule for all months back to the first ride. */
    Race(Leaderboard.Metric counts,boolean challenges){
        this(counts==null?Collections.emptyList():Collections.singletonList(new Rule(null,counts,challenges)),Collections.emptyList(),null,false,null);
    }
    Race(List<Rule> rules,List<String> riders,LocalDate challengesFrom,boolean guests){this(rules,riders,challengesFrom,guests,null);}
    private Race(List<Rule> rules,List<String> riders,LocalDate challengesFrom,boolean guests,YearMonth chosen){
        ArrayList<Rule> sorted=new ArrayList<>(rules);
        sorted.sort(Comparator.comparing(rule->rule.from,Comparator.nullsFirst(Comparator.naturalOrder())));
        this.rules=Collections.unmodifiableList(sorted);this.riders=Collections.unmodifiableList(new ArrayList<>(riders));
        this.challengesFrom=challengesFrom;this.guests=guests;this.chosen=chosen;
    }
    static Race of(Object key,boolean challenges){Leaderboard.Metric counts=counts(key);return counts==null?OFF:new Race(counts,challenges);}

    Rule at(YearMonth month){
        Rule at=NONE;for(Rule rule:rules)if(rule.from==null || !rule.from.isAfter(month))at=rule;return at;
    }
    Rule at(long moment){return at(HomeTime.month(moment));}
    /** Whether any month at all was or is raced. */
    boolean any(){for(Rule rule:rules)if(rule.on())return true;return false;}
    /** Whether some month pays: then riders have something to save for. */
    boolean prizes(){for(Rule rule:rules)if(rule.dollars>0)return true;return false;}
    /** Whether some month goes by the red Move ring. */
    boolean moves(){for(Rule rule:rules)if(rule.counts==Leaderboard.Metric.CALORIES)return true;return false;}
    /** The first month that went by {@code counts}; null when none did or it goes back to the first ride. */
    YearMonth first(Leaderboard.Metric counts){for(Rule rule:rules)if(rule.counts==counts)return rule.from;return null;}
    /** Whether the week from this Monday has challenges. It goes by its Monday's month, also when a new month begins in it. */
    boolean challenges(LocalDate monday){
        return at(YearMonth.from(monday)).challenges && (challengesFrom==null || !monday.isBefore(challengesFrom));
    }
    /** The first month of the race: the first rule's, or else the one of the first ride. Null while there is none. */
    YearMonth start(List<Leaderboard.Ride> rides,List<String> racers,long now){
        for(Rule rule:rules)if(rule.on()){
            if(rule.from!=null)return rule.from;
            long first=first(rides,racers,now);return first==Long.MAX_VALUE?null:HomeTime.month(first);
        }
        return null;
    }
    /** When the first ride that counts here was, or {@link Long#MAX_VALUE}. */
    private static long first(List<Leaderboard.Ride> rides,List<String> racers,long now){
        long first=Long.MAX_VALUE;
        for(Leaderboard.Ride r:rides)if(Leaderboard.countable(r,now) && r.completedAtMs>0 && racers.contains(r.rider))first=Math.min(first,r.completedAtMs);
        return first;
    }
    /** Whether a month of it is over. */
    boolean hasPast(List<Leaderboard.Ride> rides,List<String> racers,long now){
        YearMonth start=start(rides,racers,now);return start!=null && start.isBefore(HomeTime.month(now));
    }

    /** The same race begun in {@code month}. */
    Race startingIn(YearMonth month){
        if(rules.isEmpty() || month.equals(rules.get(0).from))return this;
        List<Rule> next=new ArrayList<>();next.add(at(month).on()?at(month).since(month):rules.get(0).since(month));
        for(Rule rule:rules)if(rule.from!=null && rule.from.isAfter(month))next.add(rule);
        return new Race(next,riders,challengesFrom,guests,chosen);
    }
    /** What the riders of a bike without a server choose now. The months before keep theirs; {@code counts} null ends it. */
    Race choose(Leaderboard.Metric counts,boolean challenges,YearMonth now){
        List<Rule> next=new ArrayList<>();
        if(rules.isEmpty() || rules.size()==1 && now.equals(chosen))
            return counts==null?OFF:new Race(Collections.singletonList(new Rule(null,counts,challenges)),riders,null,guests,now);
        for(Rule rule:rules)if(rule.from==null || rule.from.isBefore(now))next.add(rule);
        Rule last=next.isEmpty()?NONE:next.get(next.size()-1);
        if(last.counts!=counts || last.challenges!=(counts!=null && challenges))next.add(new Rule(now,counts,challenges));
        return new Race(next,riders,challengesFrom,guests,chosen);
    }
    boolean same(Race o){
        if(rules.size()!=o.rules.size() || guests!=o.guests || !riders.equals(o.riders) || !Objects.equals(challengesFrom,o.challengesFrom))return false;
        for(int i=0;i<rules.size();i++)if(!rules.get(i).same(o.rules.get(i)))return false;
        return true;
    }

    // ---- As text: on this bike, in the seed, and in the server's settings ----
    String encode(){
        Map<String,Object> all=new LinkedHashMap<>();List<Object> months=new ArrayList<>();
        for(Rule rule:rules){
            Map<String,Object> row=new LinkedHashMap<>();
            if(rule.from!=null)row.put("from",rule.from.toString());
            row.put("counts",rule.counts==null?"none":key(rule.counts));row.put("challenges",rule.challenges);
            if(rule.dollars>0)row.put("dollars",(long)rule.dollars);
            if(!rule.percent.isEmpty()){Map<String,Object> parts=new LinkedHashMap<>();rule.percent.forEach((rider,part)->parts.put(rider,(long)part));row.put("percent",parts);}
            months.add(row);
        }
        all.put("months",months);if(!riders.isEmpty())all.put("riders",new ArrayList<Object>(riders));
        if(challengesFrom!=null)all.put("challengesFrom",challengesFrom.toString());
        if(guests)all.put("guests",true);
        if(chosen!=null)all.put("chosen",chosen.toString());
        return Json.stringify(all);
    }
    /** {@link #OFF} for anything unreadable. */
    static Race decode(String saved){
        try{
            Map<?,?> all=(Map<?,?>)Json.parse(saved);Race race=read(all,id->id,Boolean.TRUE.equals(all.get("guests")));
            Object chosen=all.get("chosen");return chosen instanceof String?new Race(race.rules,race.riders,race.challengesFrom,race.guests,YearMonth.parse((String)chosen)):race;
        }catch(RuntimeException unreadable){return OFF;}
    }
    /**
     * A race as the server's settings have it. {@code local} gives the id a rider has on this bike, or null for somebody it doesn't know.
     * A server that sends no months has one rule for all of them.
     */
    static Race read(Object from,UnaryOperator<String> local,boolean guests){
        if(!(from instanceof Map))return OFF;
        Map<?,?> all=(Map<?,?>)from;List<Rule> rules=new ArrayList<>();List<String> riders=new ArrayList<>();
        if(all.get("months") instanceof List)for(Object item:(List<?>)all.get("months")){
            if(!(item instanceof Map))continue;
            Map<?,?> row=(Map<?,?>)item;Object month=row.get("from");YearMonth first=null;
            if(month!=null)try{first=YearMonth.parse((String)month);}catch(RuntimeException unknown){continue;}
            Map<String,Integer> parts=new LinkedHashMap<>();
            if(row.get("percent") instanceof Map)((Map<?,?>)row.get("percent")).forEach((rider,part)->{
                String id=rider instanceof String?local.apply((String)rider):null;
                if(id!=null && part instanceof Long && (Long)part>=1 && (Long)part<=100)parts.put(id,((Long)part).intValue());
            });
            Object dollars=row.get("dollars");
            rules.add(new Rule(first,counts(row.get("counts")),Boolean.TRUE.equals(row.get("challenges")),
                    dollars instanceof Long && (Long)dollars>0 && (Long)dollars<=1_000_000?((Long)dollars).intValue():0,parts));
        }
        else if(counts(all.get("counts"))!=null)rules.add(new Rule(null,counts(all.get("counts")),Boolean.TRUE.equals(all.get("challenges"))));
        if(all.get("riders") instanceof List)for(Object rider:(List<?>)all.get("riders")){
            String id=rider instanceof String?local.apply((String)rider):null;if(id!=null && !riders.contains(id))riders.add(id);
        }
        LocalDate challenges=null;
        if(all.get("challengesFrom") instanceof String)try{challenges=LocalDate.parse((String)all.get("challengesFrom"));}catch(DateTimeException ignored){}
        Race race=new Race(rules,riders,challenges,guests);return race.any()?race:OFF;
    }
}
