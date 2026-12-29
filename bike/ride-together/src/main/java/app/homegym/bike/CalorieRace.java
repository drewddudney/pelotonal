package app.homegym.bike;

import java.time.*;
import java.util.*;

/**
 * The months that go by Apple's active calories: the number on the red Move ring, all day, whatever burned them. Each iPhone reads its
 * owner's month from Apple Health and shares that one number, through the home's server or as an iCloud "Event" record. The bike only
 * reads them and never counts a ride's calories itself.
 *
 * Walking a mile takes energy in proportion to body weight, so the heavier rider would win with the same walk. A home can let a
 * rider's score count by a percentage (Race.Rule).
 *
 * This is what the iPhones have shared so far. Pure Java, unit-tested; the phone app's RideCore (Swift) has the same rules.
 */
final class CalorieRace {
    /** The Event kind the iPhones share their totals with. */
    static final String KIND="calories";
    /** A Watch can hand over the last evening's calories late. A month read this long after it ended is final. */
    static final long SETTLING_MS=6*3600000L;

    /** One rider's month, as their own iPhone last read it: Apple's number, before the rider's percentage. */
    static final class Total {
        final String rider;final YearMonth month;final long calories,readAt;
        private Total(String rider,YearMonth month,long calories,long readAt){this.rider=rider;this.month=month;this.calories=calories;this.readAt=readAt;}
        /** From an Event record's title ("2027-01"), body (the plain number) and time; null for anything that can't be a month of calories. */
        static Total of(String rider,String month,String calories,long readAt){
            try{
                YearMonth m=YearMonth.parse(month);long value=Long.parseLong(calories);
                return rider==null || rider.isEmpty() || !m.toString().equals(month) || value<1 || value>1_000_000 || readAt<=0?null:new Total(rider,m,value,readAt);
            }catch(RuntimeException e){return null;}
        }
        /** Read after the month had ended and the Watch had time to hand everything over. */
        boolean isFinal(){return readAt>=HomeTime.start(month.plusMonths(1))+SETTLING_MS;}
    }

    private final LinkedHashMap<String,Total> totals=new LinkedHashMap<>();
    /** By which rule each month goes. */
    final Race race;
    CalorieRace(Collection<Total> shared,Race race){
        this.race=race;
        for(Total t:shared){
            Total known=totals.get(key(t.rider,t.month));
            if(known==null || t.readAt>known.readAt)totals.put(key(t.rider,t.month),t); // the newest reading counts
        }
    }
    private static String key(String rider,YearMonth month){return month+"/"+rider;}
    /** These totals and newer readings. */
    CalorieRace with(Collection<Total> more){ArrayList<Total> all=new ArrayList<>(totals.values());all.addAll(more);return new CalorieRace(all,race);}
    /** A rider's month, or null when their iPhone has shared nothing for it. */
    Total total(String rider,YearMonth month){return totals.get(key(rider,month));}
    /** What a rider's month counts, after their percentage; 0 in a month that goes by something else. */
    long score(String rider,YearMonth month){Total t=total(rider,month);return t==null?0:score(t);}
    /** Every month that went by calories together. */
    long score(String rider){long sum=0;for(Total t:totals.values())if(t.rider.equals(rider))sum+=score(t);return sum;}
    private long score(Total t){Race.Rule rule=race.at(t.month);return rule.counts==Leaderboard.Metric.CALORIES?rule.share(t.rider,t.calories):0;}
    /** "8,039" */
    static String text(long calories){return String.format(Locale.US,"%,d",Math.max(0,calories));}

    // ---- On this bike: [{"rider":"…","month":"2027-01","calories":"7619","at":1800000000000}, …] ----
    String encode(){
        ArrayList<Object> rows=new ArrayList<>();
        for(Total t:totals.values()){
            LinkedHashMap<String,Object> row=new LinkedHashMap<>();
            row.put("rider",t.rider);row.put("month",t.month.toString());row.put("calories",Long.toString(t.calories));row.put("at",t.readAt);rows.add(row);
        }
        return Json.stringify(rows);
    }
    static CalorieRace decode(String saved,Race race){
        ArrayList<Total> out=new ArrayList<>();
        for(Object o:list(saved,null)){
            Map<?,?> row=o instanceof Map?(Map<?,?>)o:Collections.emptyMap();
            Total t=total(row.get("rider"),row.get("month"),row.get("calories"),row.get("at"));if(t!=null)out.add(t);
        }
        return new CalorieRace(out,race);
    }

    // ---- iCloud ----
    /** The CloudKit query for the newest shared totals. Event also carries the home's alerts; this asks for its own kind only. */
    static String queryBody(){
        Map<String,Object> kind=new LinkedHashMap<>(),query=new LinkedHashMap<>(),newest=new LinkedHashMap<>(),value=new LinkedHashMap<>(),body=new LinkedHashMap<>();
        value.put("value",KIND);value.put("type","STRING");
        kind.put("fieldName","kind");kind.put("comparator","EQUALS");kind.put("fieldValue",value);
        newest.put("fieldName","at");newest.put("ascending",false);
        query.put("recordType","Event");query.put("filterBy",Collections.singletonList(kind));query.put("sortBy",Collections.singletonList(newest));
        body.put("query",query);body.put("resultsLimit",200L);
        return Json.stringify(body);
    }
    /** The usable totals in a query's answer, for these riders only. */
    static List<Total> parse(String response,Collection<String> riders){
        ArrayList<Total> out=new ArrayList<>();
        for(Object o:list(response,"records")){
            Object found=o instanceof Map?((Map<?,?>)o).get("fields"):null;if(!(found instanceof Map))continue;
            Map<?,?> f=(Map<?,?>)found;
            if(!KIND.equals(value(f,"kind")))continue;
            Total t=total(value(f,"rider"),value(f,"title"),value(f,"body"),value(f,"at"));
            if(t!=null && riders.contains(t.rider))out.add(t);
        }
        return out;
    }
    private static Object value(Map<?,?> fields,String name){Object f=fields.get(name);return f instanceof Map?((Map<?,?>)f).get("value"):null;}
    private static Total total(Object rider,Object month,Object calories,Object at){
        return rider instanceof String && month instanceof String && calories instanceof String && at instanceof Number
            ?Total.of((String)rider,(String)month,(String)calories,((Number)at).longValue()):null;
    }
    private static List<?> list(String json,String field){
        try{
            Object o=json==null || json.isEmpty()?null:Json.parse(json);
            if(field!=null)o=o instanceof Map?((Map<?,?>)o).get(field):null;
            return o instanceof List?(List<?>)o:Collections.emptyList();
        }catch(IllegalArgumentException e){return Collections.emptyList();}
    }
}
