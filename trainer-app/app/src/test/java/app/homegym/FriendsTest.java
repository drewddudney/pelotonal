package app.homegym;

import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

import java.util.Calendar;
import java.util.GregorianCalendar;

import static org.junit.Assert.*;

/** Friends in other homes: what the page says, and that an odd post of a stranger costs only itself. */
public class FriendsTest {
    private static final String CODE="npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6";      // the example of NIP-19
    private static final long NOW=new GregorianCalendar(2030,Calendar.MARCH,14,15,0).getTimeInMillis();
    private static JSONObject post(String kind) throws Exception {
        JSONObject signs=new JSONObject().put("emoji","🔥").put("count",2).put("mine",true).put("names",new JSONArray().put("Maya"));
        return new JSONObject().put("id",new String(new char[64]).replace('\0','a')).put("name","Jordan").put("mine",false).put("waiting",false).put("app","Pelotonal")
                .put("at","2030-03-14T12:00:00Z").put("kind",kind).put("title","Push").put("seconds",2520).put("pounds",9240).put("sets",20).put("reps",168)
                .put("bests",new JSONArray().put("Bench Press")).put("reactions",new JSONArray().put(signs));
    }
    private static JSONObject page(JSONObject... posts) throws Exception {
        JSONArray rows=new JSONArray(),qr=new JSONArray();
        for(JSONObject p:posts)rows.put(p);
        for(int i=0;i<37;i++)qr.put(new String(new char[37]).replace('\0','1'));
        return new JSONObject().put("on",true).put("nickname","Iron Otter").put("workouts",true).put("rides",false).put("canRide",true).put("code",CODE).put("qr",qr)
                .put("friends",new JSONArray().put(new JSONObject().put("code",CODE).put("name","Jordan").put("lastAt",JSONObject.NULL)))
                .put("nearby",new JSONArray()).put("posts",rows).put("unseen",1).put("checking",false).put("problem","");
    }
    @Test public void whatAPostSays() throws Exception {
        Friends f=Friends.read(page(post("workout"),post("ride").put("title","45 min Climb").put("miles",13.94).put("watts",171).put("mine",true),
                post("plan").put("moves",new JSONArray().put("Bench Press").put("Row")).put("app","Swonal")));
        assertEquals(3,f.posts.size());
        assertEquals("42 min · 9,240 lb · 20 sets",f.posts.get(0).facts());
        assertEquals("New best: Bench Press",f.posts.get(0).best());
        assertEquals("From Maya",f.posts.get(0).cheers());
        assertEquals("42 min · 13.9 mi · 171 W",f.posts.get(1).facts());
        assertEquals("2 movements: Bench Press, Row",f.posts.get(2).facts());
        assertTrue(f.posts.get(2).when(NOW),f.posts.get(2).when(NOW).endsWith(" · on Swonal"));
        assertEquals("Push",f.latest().title);
        assertEquals(37,f.qr.size());
        assertEquals("6w6",f.friends.get(0).end().substring(1));
        Friends.Post waits=Friends.read(page(post("workout").put("waiting",true))).posts.get(0);
        assertEquals("worked out · on its way",waits.when(NOW));
    }
    @Test public void aWorkoutWithoutNumbersSaysNothingAboutThem() throws Exception {
        Friends.Post p=Friends.read(page(post("workout").put("seconds",0).put("pounds",0).put("sets",0).put("bests",new JSONArray()))).posts.get(0);
        assertEquals("",p.facts());
        assertEquals("",p.best());
    }
    @Test public void anOddPostCostsOnlyItself() throws Exception {
        Friends f=Friends.read(page(post("dance"),post("workout").put("at","today"),post("workout").put("id","x"),post("ride").put("reactions","none"),new JSONObject(),post("workout")));
        assertEquals(1,f.posts.size());
    }
    @Test public void beforeItIsTurnedOn() throws Exception {
        Friends f=Friends.read(new JSONObject("{on:false,nickname:'',canRide:false,leftovers:true}"));
        assertFalse(f.on);
        assertTrue(f.leftovers && f.friends.isEmpty() && f.empty() && f.latest()==null);
    }
    @Test public void howLongAgo() {
        long min=60000,h=60*min;
        assertEquals("just now",Friends.ago(NOW+5000,NOW));
        assertEquals("5 min ago",Friends.ago(NOW-5*min,NOW));
        assertEquals("3 h ago",Friends.ago(NOW-3*h-min,NOW));
        assertEquals("today",Friends.ago(NOW-13*h,NOW));
        assertEquals("yesterday",Friends.ago(NOW-26*h,NOW));
        assertEquals("Monday",Friends.ago(NOW-3*24*h,NOW));
        assertEquals("Mar 1",Friends.ago(NOW-13*24*h,NOW));
    }
    @Test public void codes() {
        assertTrue(Friends.looksLikeCode(" "+CODE+" "));
        assertTrue(Friends.looksLikeCode(CODE.toUpperCase(java.util.Locale.ROOT)));
        for(String odd:new String[]{"",CODE.substring(1),CODE+"q",CODE.replace('8','b'),"nsec1"+CODE.substring(5)})assertFalse(odd,Friends.looksLikeCode(odd));
        assertEquals(Friends.CODE,CODE.length());
        assertEquals(CODE,Friends.spaced(CODE).replace(" ",""));
    }
}
