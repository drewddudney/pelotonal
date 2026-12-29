package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** What the screens say about Auto, checked against the policy itself: none of its log lines may reach the rider as they are. */
public class AutoWordsTest {
    private static final long VERSION=AutoResistance.CHECKED_VERSION,LATER=600000; // ten minutes into the ride
    private static AutoResistance policy(String profile){AutoResistance p=new AutoResistance();p.profile=profile;p.hold=40;p.work=48;p.ceiling=65;assertTrue(p.enable());return p;}
    private static BikeHardware.Snapshot bike(long now,int resistance,int encoder,int cadence){
        BikeHardware.Frame f=new BikeHardware.Frame(cadence,18000,resistance,resistance,"26:10:16:10:0:0:1",encoder,0,0,0,0,false,false,true);
        return new BikeHardware.Snapshot(f,now,1,true);
    }
    private static int step(AutoResistance p,long now,long rideMs,int resistance,int encoder,int cadence){return p.step(now,VERSION,true,rideMs,bike(now,resistance,encoder,cadence),true);}
    private static String line(AutoResistance p,long rideMs,int reading,long cadence){return AutoWords.line(p,rideMs,reading,cadence,p.goal(rideMs),false);}
    private static String foot(AutoResistance p,long rideMs,int reading,long cadence){return AutoWords.foot(p,reading,cadence,p.goal(rideMs),false);}

    @Test public void theRidersOwnHandNeedsNoWords(){
        for(AutoResistance p:new AutoResistance[]{null,new AutoResistance()}){
            assertEquals(AutoWords.Who.MANUAL,AutoWords.who(p));assertEquals("",AutoWords.line(p,LATER,40,80,40,false));
            assertEquals("",AutoWords.foot(p,40,80,40,false));assertEquals("Manual",AutoWords.brief(p,40));
        }
        AutoResistance p=policy("hold");p.manual();assertEquals(AutoWords.Who.MANUAL,AutoWords.who(p));assertEquals("",line(p,LATER,40,80));
    }
    @Test public void holdingSaysTheLevelAndGoingSaysWhere(){
        AutoResistance p=policy("hold");step(p,1000,LATER,40,5,80);
        assertEquals("Holding 40",line(p,LATER,40,80));assertEquals("",foot(p,LATER,40,80));assertEquals("Auto · 40",AutoWords.brief(p,p.goal(LATER)));
        p.hold=44;step(p,1100,LATER,40,5,80);assertEquals("Going to 44",line(p,LATER,41,80));assertEquals("To 44",foot(p,LATER,41,80));
        p.hold=36;step(p,1200,LATER,40,5,80);assertEquals("Going to 36",line(p,LATER,40,80));assertEquals("To 36",foot(p,LATER,40,80));
        assertEquals("Without a reading it says what it holds","Holding 36",line(p,LATER,-1,80));
        p.hold=90;step(p,1300,LATER,40,5,80);assertEquals("Going to 65 · your limit",line(p,LATER,40,80));assertEquals("Holding 65 · your limit",line(p,LATER,65,80));
    }
    @Test public void whatHoldsAnIncreaseBackIsSaid(){
        AutoResistance p=policy("hold");p.hold=60;step(p,1000,30000,40,5,80);assertTrue(p.why.startsWith("Warmup"));
        assertEquals("Goes up to 60 after 2:00",line(p,30000,40,80));assertEquals("After 2:00",foot(p,30000,40,80));
        p=policy("hold");p.hold=60;step(p,1000,LATER,40,5,44);assertTrue(p.why.startsWith("Holding · pedal"));
        assertEquals("Goes up to 60 at a steady 50 rpm",line(p,LATER,40,44));assertEquals("50+ rpm",foot(p,LATER,40,44));
        // Every + starts the policy's 1.5 s wait again; a rider who already pedals fast enough isn't told to.
        step(p,1100,LATER,40,5,80);assertTrue(p.why.startsWith("Holding · pedal"));assertEquals("Going to 60",line(p,LATER,40,80));assertEquals("To 60",foot(p,LATER,40,80));
    }
    @Test public void autoWaitingSaysForWhat(){
        AutoResistance p=policy("hold");p.step(1000,VERSION,false,LATER,bike(1000,40,5,80),true);
        assertEquals("Auto waits while the ride is paused",line(p,LATER,40,80));assertEquals("Waiting",foot(p,LATER,40,80));
        step(p,2000,LATER,40,5,10);assertEquals("Auto goes on when you pedal",line(p,LATER,40,10));assertEquals("Waiting",foot(p,LATER,40,10));
        p.ceiling=35;step(p,3000,LATER,40,5,80);assertEquals("Above your limit of 35. Turn the knob down.",line(p,LATER,40,80));assertEquals("Too high",foot(p,LATER,40,80));assertEquals("on every page","Too high",AutoWords.brief(p,p.goal(LATER)));
    }
    @Test public void aTurnOfTheKnobSaysHowAutoComesBack(){
        AutoResistance p=policy("hold");step(p,1000,LATER,40,5,80);step(p,1500,LATER,43,6,80);
        assertEquals(AutoWords.Who.KNOB,AutoWords.who(p));assertEquals("You turned the knob. Tap Auto to hold it here.",line(p,LATER,43,80));
        assertEquals("Knob",foot(p,LATER,43,80));assertEquals("Manual · knob",AutoWords.brief(p,p.goal(LATER)));
        p=policy("intervals");step(p,1000,LATER,40,5,80);step(p,1500,LATER,43,6,80);assertEquals("You turned the knob. Tap Auto to go on.",line(p,LATER,43,80));
        p=policy("game");p.request(30,40,"flat",0);step(p,1000,LATER,40,5,80);step(p,1500,LATER,50,6,80);assertEquals("You turned the knob. Auto picks up from here.",line(p,LATER,50,80));
        p=policy("class");p.request(30,40,"instructor",900);step(p,1000,LATER,40,5,80);step(p,1500,LATER,50,6,80);
        assertEquals("You turned the knob. Turn it back to 30–40, or tap Auto.",line(p,LATER,50,80));
        p.withdraw();assertEquals("You turned the knob. Tap Auto to go on.",line(p,LATER,50,80));
    }
    /** The class comes to where the knob stands: Auto waits for a tap, and nobody is sent to where they are. */
    @Test public void nobodyIsSentWhereTheKnobIsAlready(){
        AutoResistance p=policy("class");p.request(40,45,"instructor",900);step(p,1000,LATER,42,5,80);step(p,1500,LATER,33,6,80);
        assertEquals("You turned the knob. Turn it back to 40–45, or tap Auto.",line(p,LATER,33,80));
        for(long now=2000;now<30000;now+=250){p.request(30,35,"instructor",now);step(p,now,LATER,33,6,80);}
        assertFalse("the range came to the knob, not the knob to the range",p.enabled);assertEquals("You turned the knob. Tap Auto to go on.",line(p,LATER,33,80));
        p.ceiling=32;assertEquals("You turned the knob. Turn it back to 30–32, or tap Auto.",line(p,LATER,33,80));
        // Turned back by hand: the sentence stays until Auto has it, a moment later.
        p=policy("class");p.request(40,45,"instructor",900);step(p,1000,LATER,42,5,80);step(p,1500,LATER,33,6,80);
        p.request(40,45,"instructor",2000);step(p,2000,LATER,41,7,80);assertFalse(p.enabled);assertTrue(p.comingBack());assertEquals("You turned the knob. Turn it back to 40–45, or tap Auto.",line(p,LATER,41,80));
        p.request(40,45,"instructor",3000);step(p,3000,LATER,41,7,80);assertTrue(p.enabled);assertFalse(p.comingBack());
    }
    @Test public void autoThatStoppedWhilePelotonalWasAwaySaysSo(){
        AutoResistance p=policy("hold");p.fault(AutoWords.AWAY);assertEquals(AutoWords.AWAY_SAID,line(p,LATER,40,80));assertEquals("Auto stopped",AutoWords.brief(p,40));assertEquals("Stopped",foot(p,LATER,40,80));
    }
    /** Nobody is sent to a level above their own limit, or promised one there. */
    @Test public void theKnobsSentencesKnowTheLimit(){
        AutoResistance p=policy("class");p.ceiling=36;p.request(30,40,"instructor",900);step(p,1000,LATER,34,5,80);step(p,1500,LATER,28,6,80);
        assertEquals("You turned the knob. Turn it back to 30–36, or tap Auto.",line(p,LATER,28,80));
        p.ceiling=30;assertEquals("You turned the knob. Turn it back to 30, or tap Auto.",line(p,LATER,28,80));
        p.ceiling=29;assertEquals("You turned the knob. Tap Auto to go on.",line(p,LATER,28,80));
        for(String program:new String[]{"hold","intervals"}){
            p=policy(program);step(p,1000,LATER,40,5,80);step(p,1500,LATER,66,6,80);assertEquals(AutoWords.Who.KNOB,AutoWords.who(p));
            assertEquals("You turned the knob. That’s above your limit of 65.",line(p,LATER,66,80));assertFalse(line(p,LATER,65,80).contains("limit"));
        }
    }
    @Test public void beforeTheRideAutoWaitsForItsStart(){
        AutoResistance p=policy("hold");p.step(1000,VERSION,false,0,bike(1000,40,5,0),true);assertEquals("Auto starts with the ride",line(p,0,40,0));
        p.step(2000,VERSION,false,1,bike(2000,40,5,0),true);assertEquals("Auto waits while the ride is paused",line(p,1,40,0));
    }
    @Test public void aFaultIsOneSentenceAndItsReasonStaysInTheLog(){
        AutoResistance p=policy("hold");step(p,1000,LATER,40,5,80);p.step(5000,VERSION,true,LATER,bike(1000,40,5,80),true);
        assertEquals(AutoWords.Who.STOPPED,AutoWords.who(p));assertEquals("Waiting for fresh bike packets · Auto stopped",p.why);assertEquals("Auto stopped. Tap Auto to try again.",line(p,LATER,40,80));
        assertEquals("Stopped",foot(p,LATER,40,80));assertEquals("Auto stopped",AutoWords.brief(p,p.goal(LATER)));
        for(String why:new String[]{"Motor target was not confirmed · Auto stopped","Bike hardware state changed · Auto stopped","Unexpected motor command · Auto stopped","Motor connection unavailable · Auto stopped","Bike connection changed · Auto stopped","Bike data unavailable · Auto stopped"}){
            p=policy("hold");p.fault(why);assertEquals(AutoWords.AGAIN,line(p,LATER,40,80));
        }
    }
    @Test public void aNewPelotonVersionIsNotForTryingAgain(){
        AutoResistance p=policy("hold");step(p,1000,LATER,40,5,80);p.step(1100,VERSION+1,true,LATER,bike(1100,40,5,80),true);
        assertFalse(p.enabled);assertEquals(AutoWords.Who.STOPPED,AutoWords.who(p));assertEquals(AutoWords.UPDATED,line(p,LATER,40,80));
    }
    /** What Auto waits for is said in the rider's words, or in none; the policy's own never get through. */
    @Test public void noReasonOfThePolicyReachesTheRider(){
        for(String program:new String[]{"hold","intervals","class","game"})for(String why:new String[]{"Waiting for playback target","Waiting for game target","Waiting for advancing class video","Ride paused · no commands","Pedal to resume Auto resistance","Verified class cues are not available · use Manual","Something new"}){
            AutoResistance p=policy(program);p.suspend(why);assertNotEquals(program,why,line(p,LATER,40,80));assertFalse(line(p,LATER,40,80).isEmpty());
        }
        AutoResistance p=policy("hold");p.suspend("Something new");assertEquals("Auto is waiting",line(p,LATER,40,80));
    }
    @Test public void intervalsCountDownTheirHalves(){
        AutoResistance p=policy("intervals");step(p,1000,60000,40,5,80);assertEquals("First push after 2:00 · 48",line(p,60000,40,80));assertFalse(p.pushing(60000));assertEquals(40,p.goal(60000));
        p=policy("intervals");step(p,1000,130000,40,5,80);assertTrue(p.pushing(130000));assertEquals("Push · 48 for 1:50",line(p,130000,48,80));
        assertEquals("Push · 48 for 0:01",line(p,239000,48,80));
        assertFalse(p.pushing(240000));assertEquals("Easy · 40 for 2:00",line(p,240000,48,80));assertTrue(p.pushing(360000));
        step(p,1100,130000,40,5,44);assertEquals("Goes up to 48 at a steady 50 rpm",line(p,130000,40,44));
        p=policy("intervals");step(p,1000,250000,20,5,44);assertEquals("the easy half waits for the same","Goes up to 40 at a steady 50 rpm",line(p,250000,20,44));assertEquals("Easy · 40 for 1:50",line(p,250000,40,44));
        p=policy("intervals");step(p,1100,130000,40,5,80);
        p.ceiling=45;assertEquals("The rider's limit counts here too",45,p.goal(130000));
    }
    @Test public void aTrackAndAnInstructorNameTheirRange(){
        AutoResistance p=policy("game");assertFalse(AutoWords.chosen(p));assertEquals(-1,p.goal(LATER));assertEquals("Waiting for the track",line(p,LATER,40,80));assertEquals("Auto · waiting",AutoWords.brief(p,-1));
        p.request(40,45,"straight",900);step(p,1000,LATER,40,5,80);assertEquals("With the track · 40–45",line(p,LATER,42,80));assertEquals("Auto · 40–45",AutoWords.brief(p,p.goal(LATER)));assertEquals("",foot(p,LATER,42,80));
        step(p,20000,LATER,40,5,80);assertEquals("An old range is no range","Waiting for the track",line(p,LATER,42,80));
        p=policy("class");p.request(50,50,"instructor",900);step(p,1000,LATER,40,5,80);assertEquals("With the instructor · 50",line(p,LATER,42,80).replace(" at a steady 50 rpm",""));
        p.ceiling=45;assertTrue(line(p,LATER,42,80).endsWith("your limit 45"));
        step(p,4000,LATER,40,5,80);assertEquals("Waiting for the class",line(p,LATER,42,80));
        p=policy("class");p.request(50,55,"instructor",900);step(p,1000,30000,40,5,80);assertEquals("With the instructor · 50–55 after 2:00",line(p,30000,40,80));
    }
    @Test public void autoTakingOverAgainIsSaid(){
        AutoResistance p=policy("hold");step(p,1000,LATER,40,5,80);
        assertEquals("Auto is back · Holding 40",AutoWords.line(p,LATER,40,80,40,true));assertEquals("Resumed",AutoWords.foot(p,40,80,40,true));
    }
    /** The mark on the dial is where the motor really ends up: the policy is run until it asks for nothing more. */
    @Test public void theGoalIsWhereThePolicyArrives(){
        for(String profile:new String[]{"hold","intervals"})for(int hold:new int[]{22,40,71})for(int limit:new int[]{45,65,100})for(long ride:new long[]{130000,250000}){
            AutoResistance p=policy(profile);p.hold=hold;p.ceiling=limit;int at=Math.min(limit,40);
            for(long now=1000;now<60000;now+=250){int c=step(p,now,ride,at,5,80);if(c>=0){p.commandSent(c,now);at=c;}}
            assertTrue(p.why,p.enabled);assertEquals(profile+" "+hold+" limit "+limit+" at "+ride,p.goal(ride),at);
        }
        for(int start:new int[]{20,41,60}){
            AutoResistance p=policy("game");p.request(38,46,"straight",0);p.choosePosition(start,LATER);int at=start;
            for(long now=1000;now<12000;now+=100){int c=step(p,now,LATER,at,5,80);if(c>=0){p.commandSent(c,now);at=c;}}
            assertEquals("from "+start,p.goal(LATER),at);
        }
    }
    @Test public void theNextRiderDoesNotBeginWithTheseIntervals(){AutoResistance p=policy("intervals");p.reset();assertEquals("hold",p.profile);assertFalse(p.enabled);assertFalse(p.pushing(130000));}
}
