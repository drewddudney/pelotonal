package app.homegym;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.text.NumberFormat;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.EnumSet;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TimeZone;

/** The week of a person over all machines of the house, as the home server counts it: /local/gym/{id}/week. This trainer knows its own lifts
 *  better, so Home takes from here only what was done on the others. A machine that comes later brings its mark along and needs nothing new
 *  here. Days are counted as in DashboardStats. Nothing of Android in here. */
final class GymWeek {
    /** What can be done on another machine, and what it is called afterwards. */
    private enum Did {
        RIDE("Rode","min ridden"),WALK("Walked","min walked"),RUN("Ran","min run"),ROW("Rowed","min rowed"),OTHER("Trained","min trained");
        final String past,word;
        Did(String past,String word){this.past=past;this.word=word;}
        /** null = a lift. */
        static Did of(String mark) {
            for(Did d:values())if(d.name().toLowerCase(Locale.ROOT).equals(mark))return d;
            return "lift".equals(mark)?null:OTHER;
        }
    }
    private static final class Session {
        final Did did;
        final String title,facts;
        final int minutes;
        Session(Did did,JSONObject row) throws JSONException {
            this.did=did;
            title=row.isNull("title")?"":row.getString("title");
            minutes=row.optInt("minutes");
            String rest="";
            JSONArray all=row.optJSONArray("facts");
            for(int i=0;all!=null && i<all.length();i++)if(!all.getString(i).equals(minutes+" min"))rest=dots(rest,all.getString(i));
            facts=rest;
        }
    }
    private static final class Day {
        final Set<Did> did=EnumSet.noneOf(Did.class);
        final List<Session> sessions=new ArrayList<>();
        int minutes;                                       // of a day with nothing else on it, 0 = not known
    }
    /** To see whether a new answer says anything new. */
    final String text;
    private final long monday;
    private final Map<Long,Day> days=new HashMap<>();
    private final String line;
    private final boolean onlyRides;

    /** null = not a week to go by. */
    static GymWeek read(JSONObject from) {
        try {return from.optInt("version")==1 && from.getJSONArray("days").length()==7?new GymWeek(from):null;}
        catch(JSONException odd){return null;}
    }
    private GymWeek(JSONObject from) throws JSONException {
        text=from.toString();
        JSONObject marks=from.getJSONObject("marks");
        JSONArray week=from.getJSONArray("days"),recent=from.getJSONArray("recent");
        monday=day(week.getJSONObject(0).getString("date"));
        for(int i=0;i<week.length();i++) {
            JSONObject row=week.getJSONObject(i);
            JSONArray kinds=row.getJSONArray("kinds");
            Day d=new Day();
            boolean lifted=false;
            for(int k=0;k<kinds.length();k++) {
                Did did=Did.of(marks.optString(kinds.getString(k)));
                if(did==null)lifted=true;else d.did.add(did);
            }
            if(d.did.isEmpty())continue;
            if(!lifted && d.did.size()==1)d.minutes=row.optInt("minutes");
            days.put(day(row.getString("date")),d);
        }
        for(int i=recent.length()-1;i>=0;i--) {                // the newest comes first, a day is told from its morning
            JSONObject row=recent.getJSONObject(i);
            Did did=Did.of(marks.optString(row.getString("kind")));
            if(did==null)continue;
            long at=day(row.getString("at"));
            Day d=days.get(at);
            if(d==null)days.put(at,d=new Day());               // before Monday: the strip on Home shows those days too
            d.did.add(did);
            d.sessions.add(new Session(did,row));
        }

        Map<String,Double> sums=new LinkedHashMap<>();
        Map<String,String> said=new HashMap<>();
        NumberFormat number=NumberFormat.getIntegerInstance(Locale.US);
        JSONArray kinds=from.getJSONArray("kinds"),figures=from.getJSONArray("figures");
        boolean rides=true;
        for(int i=0;i<kinds.length();i++) {
            JSONObject row=kinds.getJSONObject(i);
            Did did=Did.of(marks.optString(row.getString("kind")));
            if(did==null)continue;
            double value=row.optDouble("minutes",0);
            String word=did.word,shown=number.format(value);
            for(int k=0;k<figures.length();k++) {
                JSONObject f=figures.getJSONObject(k);
                if(!row.getString("kind").equals(f.opt("kind")))continue;
                value=f.getDouble("value");word=f.getString("word");shown=f.getString("text");
            }
            if(value<=0)continue;
            rides&=did==Did.RIDE;
            Double before=sums.get(word);                      // two machines for the same thing
            sums.put(word,before==null?value:before+value);
            said.put(word,before==null?shown:number.format(before+value));
        }
        String all="";
        for(String word:sums.keySet())all=dots(all,said.get(word)+" "+word);
        line=all.isEmpty()?"":all+" this week";
        onlyRides=rides;
    }
    private static String dots(String a,String b){return a.isEmpty()?b:b.isEmpty()?a:a+" · "+b;}
    private static long day(String date) throws JSONException {
        SimpleDateFormat iso=new SimpleDateFormat("yyyy-MM-dd",Locale.US);
        iso.setLenient(false);
        iso.setTimeZone(TimeZone.getTimeZone("UTC"));
        long day=DashboardStats.day(iso,date.length()>10?date.substring(0,10):date);
        if(day<0)throw new JSONException("Not a day");
        return day;
    }

    // ---------------------------------------------------------------- what Home shows

    /** Something was ridden: an open ring, for the wheel. */
    boolean ring(long day){Day d=days.get(day);return d!=null && d.did.contains(Did.RIDE);}
    /** Something else that is no lift: a dot. */
    boolean dot(long day){Day d=days.get(day);return d!=null && (d.did.size()>1 || !d.did.contains(Did.RIDE));}
    /** "Rode 45 min". "" = nothing was done on another machine, or nobody knows how long. */
    String did(long day) {
        Day d=days.get(day);
        String all="";
        if(d!=null)for(Did did:d.did) {
            int minutes=0;
            for(Session s:d.sessions)if(s.did==did)minutes+=Math.max(1,s.minutes);
            if(d.minutes>0 && d.did.size()==1)minutes=d.minutes;       // the ten newest may not reach back to Monday
            if(minutes>0)all=dots(all,did.past+" "+minutes+" min");
        }
        return all;
    }
    /** What it was: the name and the numbers of one, the names of several. */
    String about(long day) {
        Day d=days.get(day);
        String all="";
        if(d!=null && d.sessions.size()==1)return dots(d.sessions.get(0).title,d.sessions.get(0).facts);
        if(d!=null)for(Session s:d.sessions)all=dots(all,s.title);
        return all;
    }
    /** "96 min ridden this week". "" = nothing yet, or the answer is from another week. */
    String line(long monday){return monday==this.monday?line:"";}
    boolean onlyRides(){return onlyRides;}
}
