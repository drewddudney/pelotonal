package app.homegym;

import java.util.Arrays;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

import static org.junit.Assert.*;

/** What Home says about the other machines of the house. */
public class GymWeekTest {
    private static final long MONDAY=16797;                    // December 28, 2015
    private static JSONObject day(int day,int minutes,String... kinds) throws Exception {
        return new JSONObject().put("date",day<4?"2015-12-"+(28+day):"2016-01-0"+(day-3)).put("kinds",new JSONArray(Arrays.asList(kinds))).put("minutes",minutes);
    }
    private static JSONObject session(String kind,String title,String at,int minutes,String... facts) throws Exception {
        return new JSONObject().put("kind",kind).put("id",title).put("title",title).put("at",at).put("minutes",minutes).put("facts",new JSONArray(Arrays.asList(facts)));
    }
    private static JSONObject figure(Object kind,double value,String text,String word) throws Exception {
        JSONObject f=new JSONObject().put("value",value).put("text",text).put("word",word);
        return kind==null?f:f.put("kind",kind);
    }
    private static JSONObject kind(String kind,int sessions,int minutes) throws Exception {
        return new JSONObject().put("kind",kind).put("sessions",sessions).put("minutes",minutes).put("metrics",new JSONObject());
    }
    private static JSONObject week() throws Exception {
        return new JSONObject().put("version",1).put("total",new JSONObject().put("sessions",4).put("minutes",189).put("activeDays",4).put("streakWeeks",3))
                .put("figures",new JSONArray().put(figure("tonal",17840,"17.8K","lb lifted")).put(figure("peloton-bike",96,"96","min ridden")).put(figure(null,4,"4","active days")))
                .put("kinds",new JSONArray().put(kind("tonal",2,93)).put(kind("peloton-bike",2,96)))
                .put("days",new JSONArray().put(day(0,51,"peloton-bike")).put(day(1,44,"tonal")).put(day(2,45,"peloton-bike")).put(day(3,49,"tonal")).put(day(4,0)).put(day(5,0)).put(day(6,0)))
                .put("recent",new JSONArray().put(session("tonal","Daily Lift","2015-12-31T06:00:00-06:00",49,"49 min","9,200 lb"))
                        .put(session("peloton-bike","Coast Road","2015-12-30T18:05:00-06:00",45,"45 min","15.1 mi","174 W")))
                .put("marks",new JSONObject().put("tonal","lift").put("peloton-bike","ride"));
    }

    @Test public void aRideIsARingAndALiftIsNotToldHere() throws Exception {
        GymWeek w=GymWeek.read(week());
        boolean[] rode={true,false,true,false,false,false,false};
        for(int i=0;i<7;i++) {
            assertEquals("day "+i,rode[i],w.ring(MONDAY+i));
            assertFalse("day "+i,w.dot(MONDAY+i));
        }
        assertFalse(w.ring(MONDAY-1) || w.ring(MONDAY+7));
    }
    @Test public void aPastDayWithOnlyARide() throws Exception {
        GymWeek w=GymWeek.read(week());
        assertEquals("Rode 45 min",w.did(MONDAY+2));
        assertEquals("Coast Road · 15.1 mi · 174 W",w.about(MONDAY+2));
        assertEquals("the ten newest do not reach back to it","Rode 51 min",w.did(MONDAY));
        assertEquals("",w.about(MONDAY));
        assertEquals("a lift","",w.did(MONDAY+1));
        assertEquals("nothing","",w.did(MONDAY+5));
    }
    @Test public void severalRidesOnADayAndDaysBeforeMonday() throws Exception {
        JSONObject from=week();
        from.getJSONArray("days").put(2,day(2,75,"peloton-bike"));
        from.getJSONArray("recent").put(session("peloton-bike","Alpine Pass","2015-12-30T06:40:00-06:00",30,"30 min","9.8 mi"))
                .put(session("peloton-bike","Free Ride","2015-12-27T23:50:00-06:00",20,"20 min"));
        GymWeek w=GymWeek.read(from);
        assertEquals("Rode 75 min",w.did(MONDAY+2));
        assertEquals("from the morning on","Alpine Pass · Coast Road",w.about(MONDAY+2));
        assertTrue("the strip shows Sunday too, by the clock of this home",w.ring(MONDAY-1));
        assertEquals("Rode 20 min",w.did(MONDAY-1));
        assertEquals("Free Ride",w.about(MONDAY-1));
    }
    @Test public void aLiftAndARideOnOneDay() throws Exception {
        JSONObject from=week();
        from.getJSONArray("days").put(2,day(2,94,"tonal","peloton-bike"));
        GymWeek w=GymWeek.read(from);
        assertTrue(w.ring(MONDAY+2));
        assertEquals("not the minutes of both","Rode 45 min",w.did(MONDAY+2));
        from.put("recent",new JSONArray());
        assertEquals("nobody knows how long","",GymWeek.read(from).did(MONDAY+2));
    }
    @Test public void theLineUnderTheTotals() throws Exception {
        assertEquals("96 min ridden this week",GymWeek.read(week()).line(MONDAY));
        assertTrue(GymWeek.read(week()).onlyRides());
        assertEquals("an answer from last week","",GymWeek.read(week()).line(MONDAY+7));
        JSONObject none=week().put("kinds",new JSONArray().put(kind("tonal",2,93)).put(kind("peloton-bike",0,0)));
        none.getJSONArray("figures").put(1,figure("peloton-bike",0,"0","min ridden"));
        assertEquals("",GymWeek.read(none).line(MONDAY));
        assertEquals("only lifts","",GymWeek.read(week().put("kinds",new JSONArray().put(kind("tonal",2,93)))).line(MONDAY));
    }
    @Test public void aMachineThatComesLater() throws Exception {
        JSONObject from=week();
        from.getJSONObject("marks").put("walking-pad","walk").put("pool","swim");
        from.getJSONArray("kinds").put(kind("walking-pad",1,1025)).put(kind("pool",1,20));
        from.getJSONArray("days").put(0,day(0,76,"peloton-bike","walking-pad")).put(4,day(4,20,"pool"));
        from.getJSONArray("recent").put(session("walking-pad","Walk","2015-12-28T12:00:00-06:00",25,"25 min","1.2 mi")).put(session("peloton-bike","Free Ride","2015-12-28T07:00:00-06:00",51,"51 min"));
        GymWeek w=GymWeek.read(from);
        assertTrue("both side by side",w.ring(MONDAY) && w.dot(MONDAY));
        assertEquals("Rode 51 min · Walked 25 min",w.did(MONDAY));
        assertEquals("Free Ride · Walk",w.about(MONDAY));
        assertTrue("a mark this app does not know is a dot",w.dot(MONDAY+4) && !w.ring(MONDAY+4));
        assertEquals("Trained 20 min",w.did(MONDAY+4));
        assertEquals("96 min ridden · 1,025 min walked · 20 min trained this week",w.line(MONDAY));
        assertFalse(w.onlyRides());
    }
    @Test public void twoMachinesForTheSameThing() throws Exception {
        JSONObject from=week();
        from.getJSONObject("marks").put("old-bike","ride");
        from.getJSONArray("kinds").put(kind("old-bike",1,30));
        assertEquals("126 min ridden this week",GymWeek.read(from).line(MONDAY));
        assertTrue(GymWeek.read(from).onlyRides());
    }
    @Test public void anOddWeekIsNone() throws Exception {
        JSONObject six=week(),noDate=week(),noMarks=week();
        six.getJSONArray("days").remove(6);
        noDate.getJSONArray("days").getJSONObject(3).put("kinds",new JSONArray().put("peloton-bike")).put("date","Thursday");
        noMarks.remove("marks");
        for(JSONObject odd:new JSONObject[]{new JSONObject(),week().put("version",2),six,noDate,noMarks,week().put("recent","none")})assertNull(odd.toString(),GymWeek.read(odd));
    }
    @Test public void theSameAnswerAgainIsNoNews() throws Exception {
        assertEquals(GymWeek.read(week()).text,GymWeek.read(new JSONObject(week().toString())).text);
    }
}
