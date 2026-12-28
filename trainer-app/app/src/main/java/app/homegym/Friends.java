package app.homegym;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.text.NumberFormat;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Calendar;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;

/** Friends in other homes, as the home server says it, and the words of the page. Whatever a post says comes from a stranger's
 *  program: a post that makes no sense is left out, and the page still opens. */
final class Friends {
    enum Kind {WORKOUT,RIDE,PLAN}
    static final int CODE=63;                              // letters of a friend code
    private static final int MOST_POSTS=60,MOST_PEOPLE=200,QR=37;

    /** Somebody to follow. at 0 = shared nothing yet. */
    static final class Person {
        final String code,name;final long at;
        Person(String code,String name,long at){this.code=code;this.name=name;this.at=at;}
        String end(){return code.substring(code.length()-4);}
    }
    static final class Sign {
        final String emoji,names;final int count;final boolean mine;
        Sign(String emoji,int count,boolean mine,String names){this.emoji=emoji;this.count=count;this.mine=mine;this.names=names;}
    }
    static final class Post {
        final String id,name,app,title,words;
        final Kind kind;
        final boolean mine,waiting;
        final long at;
        final int seconds,pounds,sets,watts;
        final double miles;
        final List<String> bests,moves;
        final List<Sign> signs=new ArrayList<>();
        private Post(JSONObject o,Kind kind) throws JSONException {
            this.kind=kind;
            id=o.getString("id");name=o.getString("name");app=o.optString("app");title=o.getString("title");words=o.optString("words");
            mine=o.getBoolean("mine");waiting=o.getBoolean("waiting");at=time(o.getString("at"));
            if(at==0 || !id.matches("[0-9a-f]{64}"))throw new JSONException("post");
            seconds=o.optInt("seconds");pounds=o.optInt("pounds");sets=o.optInt("sets");watts=o.optInt("watts");miles=o.optDouble("miles",0);
            bests=names(o.optJSONArray("bests"));moves=names(o.optJSONArray("moves"));
            JSONArray given=o.getJSONArray("reactions");
            for(int i=0;i<given.length();i++) {
                JSONObject s=given.getJSONObject(i);
                signs.add(new Sign(s.getString("emoji"),s.getInt("count"),s.getBoolean("mine"),list(names(s.getJSONArray("names")))));
            }
        }
        /** Beside the name: what this is, and when. */
        String when(long now) {
            String did=kind==Kind.RIDE?"rode":kind==Kind.PLAN?mine?"shared a workout":"shares a workout":"worked out";
            return dots(waiting?did+" · on its way":did+" · "+ago(at,now),app.equals("Swonal")?"on Swonal":"");
        }
        String facts() {
            if(kind==Kind.PLAN)return moves.isEmpty()?words:moves.size()+(moves.size()==1?" movement: ":" movements: ")+list(moves);
            String s=seconds<60?"":Math.round(seconds/60f)+" min";
            if(kind==Kind.RIDE)return dots(dots(s,miles>0?String.format(Locale.US,"%.1f mi",miles):""),watts>0?watts+" W":"");
            s=dots(s,pounds>0?NumberFormat.getIntegerInstance(Locale.US).format(pounds)+" lb":"");
            return dots(s,sets>0?sets+(sets==1?" set":" sets"):"");
        }
        String best(){return bests.isEmpty()?"":(bests.size()==1?"New best: ":bests.size()+" new bests: ")+list(bests);}
        /** Who cheered. */
        String cheers() {
            List<String> all=new ArrayList<>();
            for(Sign s:signs)if(!s.names.isEmpty())for(String one:s.names.split(", "))if(!all.contains(one))all.add(one);
            return all.isEmpty()?"":"From "+list(all);
        }
    }

    final boolean on,workouts,rides,canRide,leftovers,checking;
    final String nickname,code,problem;
    final int unseen;
    final List<Person> friends,nearby;
    final List<Post> posts=new ArrayList<>();
    final List<String> qr=new ArrayList<>();
    final String text;                                     // the whole answer: the page is only built again when it changed

    private Friends(JSONObject o) throws JSONException {
        text=o.toString();
        on=o.getBoolean("on");
        nickname=o.getString("nickname");
        canRide=o.optBoolean("canRide");
        leftovers=o.optBoolean("leftovers");
        workouts=o.optBoolean("workouts");
        rides=o.optBoolean("rides");
        checking=o.optBoolean("checking");
        unseen=o.optInt("unseen");
        code=on?o.getString("code"):"";
        problem=o.optString("problem");
        friends=people(on?o.getJSONArray("friends"):null);
        nearby=people(on?o.getJSONArray("nearby"):null);
        if(!on)return;
        JSONArray rows=o.getJSONArray("qr");
        for(int i=0;i<rows.length();i++)if(rows.getString(i).matches("[01]{"+QR+"}"))qr.add(rows.getString(i));
        if(qr.size()!=QR)qr.clear();
        JSONArray all=o.getJSONArray("posts");
        for(int i=0;i<Math.min(all.length(),MOST_POSTS);i++)try {
            JSONObject p=all.getJSONObject(i);
            Kind kind=Kind.valueOf(p.getString("kind").toUpperCase(Locale.ROOT));
            posts.add(new Post(p,kind));
        } catch(JSONException | IllegalArgumentException odd) {/* a kind of a newer server: the others still show */}
    }
    static Friends read(JSONObject o) throws JSONException {return new Friends(o);}

    /** The newest post of somebody else, null = none. */
    Post latest(){for(Post p:posts)if(!p.mine)return p;return null;}
    boolean empty(){return posts.isEmpty();}

    private static List<Person> people(JSONArray all) throws JSONException {
        List<Person> out=new ArrayList<>();
        for(int i=0;all!=null && i<Math.min(all.length(),MOST_PEOPLE);i++) {
            JSONObject o=all.getJSONObject(i);
            String code=o.getString("code");
            if(looksLikeCode(code))out.add(new Person(code,o.getString("name"),o.isNull("lastAt")?0:time(o.optString("lastAt"))));
        }
        return out;
    }
    private static List<String> names(JSONArray all) throws JSONException {
        List<String> out=new ArrayList<>();
        for(int i=0;all!=null && i<all.length();i++)out.add(all.getString(i));
        return out;
    }
    private static String dots(String a,String b){return a.isEmpty()?b:b.isEmpty()?a:a+" · "+b;}
    private static String list(List<String> all) {
        StringBuilder s=new StringBuilder();
        for(String one:all)s.append(s.length()==0?"":", ").append(one);
        return s.toString();
    }
    /** What somebody typed may be a code. Whether it is one, the server says. */
    static boolean looksLikeCode(String s){return s.trim().toLowerCase(Locale.ROOT).matches("npub1[02-9ac-hj-np-z]{58}");}
    /** In groups that can be compared with another screen. */
    static String spaced(String code) {
        StringBuilder s=new StringBuilder();
        for(int i=0;i<code.length();i+=8)s.append(s.length()==0?"":" ").append(code,i,Math.min(code.length(),i+8));
        return s.toString();
    }

    private static long time(String s) {
        if(!s.matches("\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\d(\\.\\d+)?Z"))return 0;
        SimpleDateFormat f=new SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss",Locale.US);
        f.setTimeZone(TimeZone.getTimeZone("UTC"));
        f.setLenient(false);
        try {return f.parse(s.substring(0,19)).getTime();} catch(java.text.ParseException odd){return 0;}
    }
    static String ago(long at,long now) {
        long min=(now-at)/60000;
        if(min<1)return "just now";
        if(min<60)return min+" min ago";
        if(min<12*60)return min/60+" h ago";
        Calendar then=Calendar.getInstance(),today=Calendar.getInstance();
        then.setTimeInMillis(at);today.setTimeInMillis(now);
        long days=DashboardStats.day(today)-DashboardStats.day(then);
        if(days==0)return "today";
        if(days==1)return "yesterday";
        return new SimpleDateFormat(days<7?"EEEE":"MMM d",Locale.US).format(then.getTime());
    }
}
