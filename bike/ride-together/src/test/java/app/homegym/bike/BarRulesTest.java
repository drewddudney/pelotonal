package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class BarRulesTest {
    /** The left pill between its two paddings. */
    private static final float ROOM=475;
    /** About as wide as Inter Display Bold draws it at 52 px, every digit as wide as the next. */
    private static float wide(String figure){float w=0;for(char c:figure.toCharArray())w+=c==':'?12.7f:c=='.' || c==','?13.8f:32.5f;return w;}
    /** What the left pill's three figures need, as the bar writes them: a clock, miles and watts. */
    private static float[] row(String time,double miles,double watts){
        String[] parts=time.split(":");long ms=0;for(String part:parts)ms=ms*60+Integer.parseInt(part);ms*=1000;
        boolean hour=BarRules.anHour(ms);assertEquals(time,RideText.time(ms));
        return new float[]{wide(BarRules.room(time,BarRules.CLOCK)),wide(BarRules.room(miles<0?"—":BarRules.miles(miles*RideEngine.METERS_PER_MILE,hour),BarRules.leastMiles(hour))),
                wide(BarRules.room(watts<0?"—":BarRules.watts(watts),BarRules.WATTS))};
    }
    private static float size(String time,double miles,double watts){return BarRules.FIGURE*BarRules.scale(ROOM,BarRules.GAP,row(time,miles,watts));}

    @Test public void thePillsNeverTouchTheDock(){
        int most=MainActivity.Screen.values().length;
        for(int pages=most-1;pages<=most;pages++){ // Classes are only there with a library
            int riding=(1920-BarRules.dock(pages,false))/2,before=(1920-BarRules.dock(pages,true))/2;
            assertTrue(pages+" marks",Studio.EDGE+BarRules.SIDE+20<=riding);
            assertTrue(pages+" names",Studio.EDGE+BarRules.LOBBY+20<=before);
        }
        assertTrue("a target for a rider in the saddle",BarRules.MARK>=84 && BarRules.FIGURE>=51);
    }

    @Test public void figuresNeverRunTogether(){
        Object[][] rides={{"0:07",.03,95.},{"44:00",14.89,195.},{"59:59",99.99,999.},{"1:02:45",26.1,195.},{"3:50:08",70.21,204.},
                {"44:00",14.89,1050.},{"1:02:45",26.1,1050.},{"12:02:45",101.4,2204.},{"44:00",-1.,-1.}};
        for(Object[] r:rides){
            float[] full=row((String)r[0],(double)r[1],(double)r[2]);float scale=BarRules.scale(ROOM,BarRules.GAP,full);
            for(int i=0;i<3;i++)full[i]*=scale;
            float[] at=BarRules.starts(ROOM,full);float first=at[1]-at[0]-full[0],second=at[2]-at[1]-full[1];
            assertEquals(0,at[0],.01);assertEquals(ROOM,at[2]+full[2],.01);
            String says=java.util.Arrays.toString(r);assertEquals(says,first,second,.01);assertTrue(says+": "+first,first>=BarRules.GAP-.01);
        }
    }

    @Test public void aSprintAfterAnHourLeavesTheFiguresTheirSize(){
        for(String time:new String[]{"0:07","44:00","59:59","1:00:00","1:02:45","9:59:59"})for(double miles:new double[]{0,.03,9.99,24.85,99.9})for(double watts:new double[]{0,95,195,999,999.6,1050,1999})
            assertEquals(time+", "+miles+" miles, "+watts+" W",BarRules.FIGURE,size(time,miles,watts),0);
        assertTrue("a target for the eyes of a rider in the saddle",size("9:59:59",99.9,1999)>=51);
    }

    @Test public void thePillsWriteLessOnceTheClockIsLonger(){
        double mile=RideEngine.METERS_PER_MILE;
        assertFalse(BarRules.anHour(3_599_999));assertTrue(BarRules.anHour(3_600_000));
        assertEquals("24.84",BarRules.miles(24.84*mile,false));assertEquals("24.8",BarRules.miles(24.84*mile,true));
        assertEquals("0.0",BarRules.miles(0,true));assertEquals("101.4",BarRules.miles(101.4*mile,true));assertEquals("101.4",BarRules.miles(101.4*mile,false));
        assertEquals("1050",BarRules.watts(1050));assertEquals("195",BarRules.watts(195.4));
    }

    @Test public void aChangingDigitMovesNothing(){
        assertEquals("00:00",BarRules.room("0:07","00:00"));assertEquals("00:00",BarRules.room("11:11","00:00"));
        assertEquals("0:00:00",BarRules.room("1:02:45","00:00"));assertEquals("00.00",BarRules.room("0.03",BarRules.leastMiles(false)));
        assertEquals("00.0",BarRules.room("8.4",BarRules.leastMiles(true)));assertEquals("00.0",BarRules.room("24.8",BarRules.leastMiles(true)));
        assertEquals("from 100 miles on there's one decimal less: as wide as before","00.00",BarRules.room("101.4","00.00"));assertEquals("000",BarRules.room("95","000"));
        assertEquals("a reading that isn't there keeps its place","000",BarRules.room("—","000"));
        assertEquals("0000",BarRules.room("1050",BarRules.WATTS));
    }

    @Test public void theRoomForFourDigitsStaysThroughASprint(){
        assertEquals("at once","0000",BarRules.keep("000","0000",0));
        assertEquals("990 W a moment later","0000",BarRules.keep("0000","000",1000));
        assertEquals("000",BarRules.keep("0000","000",BarRules.HOLD_MS));
        assertEquals("000",BarRules.keep("000","000",0));
    }

    @Test public void aNameIsCutAtAWord(){
        String[][] names={{"Free Ride","Free Ride"},{"Redwood Forest","Redwood Forest"},{"Low Impact Sunday","Low Impact"},{"Rocky Mountain National Park","Rocky Mountain"},
                {"Hills Before Sunrise","Hills"},{"Climb to the Old Town","Climb"},{"Intervals & Arms","Intervals"},{"Threshold Builder","Threshold"},{"HIIT & Hills Ride","HIIT & Hills"},
                {"Passo di Valparola, Dolomites","Passo"},{"Valparola, Dolomites","Valparola"},{"Coast Road - Big Sur","Coast Road"},
                {"30 min Low Impact Ride","Low Impact"},{"15 min Cool Down","Cool Down"},{"45 min Power Zone Endurance Ride","Power Zone"},{"60 min Endurance Ride with a Very Long Title","Endurance Ride"},
                {"20 min Climb","20 min Climb"},{"Supercalifragilistic Ride",""},{"The Extraordinary",""},{"   ",""}};
        for(String[] n:names){
            assertEquals(n[0],n[1],BarRules.name(n[0],BarRules.NAME));
            assertTrue(BarRules.name(n[0],BarRules.NAME).length()<=BarRules.NAME);
        }
    }

    @Test public void aSecondTapOnStartIsNotAPause(){
        assertFalse(BarRules.meant(0));assertFalse(BarRules.meant(180));assertFalse(BarRules.meant(399));
        assertTrue(BarRules.meant(400));assertTrue(BarRules.meant(3_600_000));
    }
}
