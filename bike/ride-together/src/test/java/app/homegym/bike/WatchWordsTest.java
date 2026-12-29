package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** The Watch page: what it says about pausing a show is what the gate does, what it puts first is what was on last, and it ends above what floats. */
public class WatchWordsTest {
    @Test public void theLimitNamesOnlyWhatCounts(){
        assertEquals("70 rpm",WatchScreen.limit(70,0));
        assertEquals("100 W",WatchScreen.limit(0,100));
        assertEquals("70 rpm + 50 W",WatchScreen.limit(70,50));
        assertEquals("Off",WatchScreen.limit(0,0));
    }

    @Test public void theRuleIsOneSentence(){
        assertEquals("A show pauses after 5 seconds below 70 rpm.",WatchScreen.rule(70,0,5));
        assertEquals("A show pauses after 10 seconds below 90 rpm or 200 W.",WatchScreen.rule(90,200,10));
        assertEquals("A show pauses as soon as you drop below 50 W.",WatchScreen.rule(0,50,0));
        assertEquals("Shows play on, however slowly you ride.",WatchScreen.rule(0,0,5));
    }

    @Test public void aShowIsPlayingOnlyWhileItsPagePlays(){
        for(WatchGate.State gate:WatchGate.State.values())for(int n=0;n<8;n++)
            assertEquals("nothing on the page: it failed, it's slow or no video is open","",WatchScreen.word(gate,(n&1)>0,(n&2)>0,false,(n&4)>0));
        assertEquals("Playing",WatchScreen.word(WatchGate.State.PLAYING,true,true,true,true));
        assertEquals("Pausing",WatchScreen.word(WatchGate.State.WARNING,true,true,true,true));
        assertEquals("Paused",WatchScreen.word(WatchGate.State.PAUSED,true,true,true,false));
        assertEquals("the rider paused it on the page","",WatchScreen.word(WatchGate.State.PLAYING,true,true,true,false));
        assertEquals("the page hasn't stopped yet","Paused",WatchScreen.word(WatchGate.State.PAUSED,true,true,true,true));
        assertEquals("before a ride","Ready",WatchScreen.word(WatchGate.State.PAUSED,false,false,true,false));
        assertEquals("a paused ride","Paused",WatchScreen.word(WatchGate.State.PAUSED,false,true,true,false));
    }

    @Test public void theSheetSaysPlayingOnlyWhileAShowPlays(){
        WatchGate rule=new WatchGate(70,0,5);
        assertEquals("nothing is on","88 rpm · 1,040 W · Above minimum",WatchScreen.reads(rule,true,88,1040,false));
        assertEquals("85 rpm · 212 W · Playing",WatchScreen.reads(rule,true,85,212,true));
        for(boolean plays:new boolean[]{false,true})assertEquals("60 rpm · 90 W · Below minimum",WatchScreen.reads(rule,true,60,90,plays));
        assertEquals("without a minimum there's nothing to compare","60 rpm · 90 W",WatchScreen.reads(new WatchGate(0,0,5),true,60,90,true));
        assertEquals("Waiting for bike readings",WatchScreen.reads(rule,false,0,0,false));
    }

    @Test public void whatWasOnLastStandsFirst(){
        assertEquals("nothing watched yet",-1,WatchResume.newest(0,0,0,0,0));
        assertEquals("a show",2,WatchResume.newest(100,0,300,0,200));
        assertEquals("a scenic ride, which counts with the services",4,WatchResume.newest(100,0,300,0,301));
        assertEquals(1,WatchResume.newest(0,5,0,0,0));
    }

    @Test public void aRememberedRouteHasTheChoosersName(){
        assertEquals("saved with the older spelling","Amsterdam’s historic center",ScenicRules.name("bBicgejbucA","Amsterdam’s historic centre"));
        for(ScenicRules.Category c:ScenicRules.CATEGORIES)for(ScenicRules.Video v:c.videos)assertEquals(v.title,ScenicRules.name(v.id,null));
        assertEquals("any other video keeps its own","A ride somewhere",ScenicRules.name("aaaaaaaaaaa","A ride somewhere"));
        assertEquals("",ScenicRules.name("aaaaaaaaaaa",null));
    }

    @Test public void aRouteHalfRiddenMarksItsKind(){
        ScenicRules.Video stelvio=ScenicRules.CATEGORIES[0].videos[1];
        assertTrue(new ScenicScreen.Memory(stelvio.id,"",3600,stelvio.seconds,1).in(stelvio));
        assertFalse("another route",new ScenicScreen.Memory("aaaaaaaaaaa","",3600,stelvio.seconds,1).in(stelvio));
        for(double at:new double[]{-1,0,5,stelvio.seconds-10})assertFalse("it starts again from its beginning",new ScenicScreen.Memory(stelvio.id,"",at,stelvio.seconds,1).in(stelvio));
    }

    /** During a ride Manual and Auto begin at y 858, before one the dock at 956; the page stands in the same place both times. */
    @Test public void theLastNamesStandClearOfWhatFloats(){
        int names=Studio.TOP+WatchScreen.ROADS+WatchScreen.ROAD+14+34;
        assertTrue("they end at "+names,names<=846);
        assertTrue("the name and the button end above the roads",WatchScreen.NAME+WatchScreen.ROW<WatchScreen.ROADS);
        assertTrue("so do the services with their shows' names",2*(WatchScreen.TILE+WatchScreen.UNDER)<=WatchScreen.ROADS);
        for(int target:new int[]{WatchScreen.ROW,WatchScreen.TILE,WatchScreen.ROAD})assertTrue(target>=84);
    }

    /** "Below 70 rpm or 50 W": one of the two is enough to pause, both together are needed to play. */
    @Test public void theRuleAgreesWithTheGate(){
        for(int rpm:WatchScreen.RPM)for(int watts:WatchScreen.WATTS)for(int grace:WatchScreen.GRACE){
            WatchGate gate=new WatchGate(rpm,watts,grace);String says=WatchScreen.rule(rpm,watts,grace);
            assertEquals(gate.off(),says.startsWith("Shows play on"));
            if(gate.off())continue;
            assertTrue(gate.meets(true,rpm,watts));
            if(rpm>0){assertFalse(gate.meets(true,rpm-1,watts));assertTrue(says.contains("below "+rpm+" rpm"));}
            if(watts>0){assertFalse(gate.meets(true,rpm,watts-1));assertTrue(says.contains((rpm>0?" or ":" below ")+watts+" W"));}
            assertFalse(gate.meets(false,rpm,watts)); // no fresh reading holds a show too
            assertEquals(grace==0,says.contains("as soon as"));
        }
    }
}
