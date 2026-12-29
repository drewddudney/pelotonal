package app.homegym.bike;

import app.homegym.bike.Touch.Choice;
import app.homegym.bike.Touch.Held;
import app.homegym.bike.Touch.Mark;
import app.homegym.bike.Touch.Toggle;
import app.homegym.bike.Touch.Toggle.Said;
import java.util.ArrayDeque;
import org.junit.Test;
import static org.junit.Assert.*;

/** A finger on the resistance controls, against the policy itself where it matters: no tap may turn Auto on against the rider's hand. */
public class TouchTest {
    private static final long VERSION=AutoResistance.CHECKED_VERSION,LATER=600000;
    private static AutoResistance policy(String profile){AutoResistance p=new AutoResistance();p.profile=profile;p.hold=40;p.work=48;p.ceiling=65;assertTrue(p.enable());return p;}
    private static void step(AutoResistance p,long now,int resistance,int encoder){
        BikeHardware.Frame f=new BikeHardware.Frame(80,18000,resistance,resistance,"26:10:16:10:0:0:1",encoder,0,0,0,0,false,false,true);
        p.step(now,VERSION,true,LATER,new BikeHardware.Snapshot(f,now,1,true),true);
    }
    /** The dial over a game: one place for both answers. */
    private static Toggle toggle(boolean on){Toggle t=new Toggle(1000);t.shows(on,0);return t;}

    // ---- A tap means what the button said
    @Test public void aTapDoesWhatTheButtonSays(){
        assertEquals(Said.ON,toggle(true).tap(true,1));assertEquals(Said.OFF,toggle(false).tap(false,1));
    }
    @Test public void aTapOnManualRightAfterTheKnobNeverStartsAuto(){
        // The knob switched Auto off, and the button hasn't been drawn again yet.
        for(long at:new long[]{0,60,150,499})assertEquals(Said.ON,toggle(true).tap(false,5000+at));
        // It says "Start Auto" by now, but the finger was on its way to "Manual".
        for(long at:new long[]{0,60,300,999}){Toggle t=toggle(true);t.shows(false,5000);assertEquals("after "+at,Said.ON,t.tap(false,5000+at));}
        Toggle t=toggle(true);t.shows(false,5000);assertEquals(Said.OFF,t.tap(false,6000));
    }
    @Test public void tappingAndTappingForManualStaysManual(){
        Toggle t=toggle(true);assertEquals(Said.ON,t.tap(true,5000));t.shows(false,5000);
        for(long at=5250;at<12000;at+=350)assertEquals("at "+at,Said.ON,t.tap(false,at));
        // Then a pause, and a tap that means Auto.
        assertEquals(Said.OFF,t.tap(false,13200));
    }
    @Test public void aTapOnAutoThatHasJustComeBackLeavesItOn(){
        Toggle t=toggle(false);assertEquals("on already, not drawn yet",Said.DONE,t.tap(true,5000));
        t.shows(true,5100);assertEquals(Said.DONE,t.tap(true,5200));assertEquals(Said.DONE,t.tap(true,5499));
        assertEquals("Manual is one tap away",Said.ON,t.tap(true,5500));
        t=toggle(false);t.shows(true,5100);assertEquals("the knob again in between",Said.ON,t.tap(false,5200));
    }
    @Test public void twoTouchesOnAutoAreOneTap(){
        Toggle t=toggle(false);assertEquals(Said.OFF,t.tap(false,5000));t.shows(true,5000);assertEquals(Said.DONE,t.tap(true,5180));
        assertEquals(Said.ON,t.tap(true,5600));
    }
    @Test public void aPageOpenedWhileAutoIsOnEndsItAtOnce(){Toggle t=new Toggle(1000);t.shows(true,70);assertEquals(Said.ON,t.tap(true,71));}
    @Test public void drawingTheSameAgainChangesNothing(){
        Toggle t=toggle(true);t.shows(false,5000);t.shows(false,5400);t.shows(false,5900);assertEquals(Said.OFF,t.tap(false,6000));
    }
    /** The switch with two halves: "Auto" stands there before and after, and the other half has its own finger. */
    @Test public void theSwitchTakesAutoAtOnceAfterItsOwnManual(){
        Toggle t=new Toggle(400);t.shows(true,0);t.told(false,5000);assertEquals(Said.OFF,t.tap(false,5001));
        t=new Toggle(400);t.shows(true,0);t.shows(false,5000);assertEquals("the finger was on its way to the lit half",Said.ON,t.tap(false,5200));
        t=new Toggle(400);t.shows(true,0);t.shows(false,5000);assertEquals(Said.OFF,t.tap(false,5400));
    }

    /** The finger rests on the button while Auto changes under it, for as long as it likes. */
    @Test public void aRestingFingerMeansWhatItCameDownOn(){
        for(long rest:new long[]{0,300,600,2500,30000}){
            Toggle t=toggle(true);t.down(5000);t.shows(false,5010);assertEquals("the knob after "+rest,Said.ON,t.tap(false,5010+rest));t.up();
            t=toggle(false);t.down(5000);t.shows(true,5010);assertEquals("Auto came by itself",Said.DONE,t.tap(true,5010+rest));t.up();
            t=toggle(false);t.down(5000);assertEquals(Said.OFF,t.tap(false,5000+rest));
        }
    }
    @Test public void aFingerThatWasOnItsWayWhenTheKnobTurnedMeansTheWordBefore(){
        Toggle t=toggle(true);t.shows(false,5000);t.down(5300);assertEquals("then it rested for two seconds",Said.ON,t.tap(false,7300));
        t=toggle(true);t.shows(false,5000);t.down(6000);assertEquals(Said.OFF,t.tap(false,6100));
    }
    @Test public void aFingerThatSlidAwayLeavesNothingBehind(){
        Toggle t=toggle(true);t.down(5000);t.up();t.shows(false,5100);assertEquals("a screen reader's tap, later",Said.OFF,t.tap(false,9000));
        t=toggle(true);t.down(5000);assertEquals(Said.ON,t.tap(true,5050));t.shows(false,5050);assertEquals("each tap has its own finger",Said.ON,t.tap(false,5400));
    }

    @Test public void aPressOnAutoCannotStartItForAnotherRideOrRider(){
        Toggle t=toggle(false);AutoResistance p=policy("hold");p.manual();
        Mark atDown=new Mark(p,"r1","one");
        t.down(5000,()->atDown.matches(p,"r2","one"));assertEquals(Said.DONE,t.tap(false,5020));
        t.down(5100,()->atDown.matches(p,"r1","two"));assertEquals(Said.DONE,t.tap(false,5120));
        t.down(5200,()->atDown.matches(p,"r1","one"));p.manual();assertEquals(Said.DONE,t.tap(false,5220));
        t.down(5300,()->true);assertEquals(Said.OFF,t.tap(false,5320));
    }
    @Test public void anOldReleaseCannotEraseANewerPressAndManualIsAlwaysAvailable(){
        Toggle t=toggle(false);t.down(5000,()->true);Runnable cleanup=t.afterClick();
        t.down(5100,()->false);cleanup.run();assertEquals(Said.DONE,t.tap(false,5110));
        assertEquals("a later accessibility tap",Said.OFF,t.tap(false,6000));
        t=toggle(true);t.down(7000,()->false);assertEquals(Said.ON,t.tap(true,7100));
    }

    // ---- A level that waits for the finger to rest
    @Test public void aRowOfTapsIsOneChange(){
        AutoResistance p=policy("hold");Choice c=new Choice();
        for(int n=1;n<=5;n++){assertTrue(c.by(1,p,"r1","Alex",LATER));assertEquals(40+n,c.goal(p,"r1","Alex",LATER));}
        assertEquals("The ride hears of it once",40,p.hold);assertArrayEquals(new int[]{45,48},c.take(p,"r1","Alex"));assertNull(c.take(p,"r1","Alex"));
    }
    @Test public void aChoiceStopsAtTheLimitAndAtZero(){
        AutoResistance p=policy("hold");p.hold=64;Choice c=new Choice();assertTrue(c.by(1,p,"r1","Alex",LATER));assertFalse("nothing more to send",c.by(1,p,"r1","Alex",LATER));
        assertArrayEquals(new int[]{65,48},c.take(p,"r1","Alex"));
        p.hold=0;c=new Choice();assertFalse(c.by(-1,p,"r1","Alex",LATER));assertNull(c.take(p,"r1","Alex"));
    }
    @Test public void aChoiceIsForOneRideRiderAndProgram(){
        for(int n=0;n<6;n++){
            AutoResistance p=policy("hold");Choice c=new Choice();assertTrue(c.by(3,p,"r1","Alex",LATER));String ride="r1",rider="Alex";
            switch(n){
                case 0:ride="r2";break;                               // the next ride
                case 1:rider="Sam";break;                           // handed to the other rider
                case 2:p.manual();break;                              // Manual
                case 3:p.profile="intervals";break;                   // another program
                case 4:p.fault("Bike connection changed · Auto stopped");break;
                default:p.hold=37;                                    // Auto was started again, at what the knob says now
            }
            assertNull("case "+n,c.take(p,ride,rider));
            assertEquals("case "+n+": the page shows the ride's own level again",p.goal(LATER),c.goal(p,ride,rider,LATER));
        }
    }
    @Test public void theKnobEndsAChoiceEvenWhenAutoComesBack(){
        AutoResistance p=policy("hold");step(p,1000,40,5);Choice c=new Choice();assertTrue(c.by(9,p,"r1","Alex",LATER));
        step(p,1100,33,6);assertFalse(p.enabled);assertEquals(40,c.goal(p,"r1","Alex",LATER)); // the page is drawn with every reading
        p.hold=40;p.enable();assertNull(c.take(p,"r1","Alex"));
    }
    @Test public void aChoiceCannotCrossAStopWithoutARedraw(){
        // No goal() call in between. The settings sheet or another screen can get there before the delayed send.
        for(int n=0;n<5;n++){
            AutoResistance p=policy("hold");Choice c=new Choice();assertTrue(c.by(3,p,"r1","one",LATER));
            Mark sheet=new Mark(p,"r1","one");
            switch(n){
                case 0:p.manual();p.enable();break;
                case 1:p.fault("Disconnected");p.enable();break;
                case 2:p.stopSource("Class closed");p.enable();break;
                case 3:p=policy("hold");break;
                default:p.ceiling=41;
            }
            assertFalse("settings, case "+n,sheet.still(p,"r1","one"));
            assertNull("level, case "+n,c.take(p,"r1","one"));
        }
    }
    @Test public void aNewTapAfterManualStartsAtTheActualLevel(){
        AutoResistance p=policy("hold");Choice c=new Choice();assertTrue(c.by(3,p,"r1","one",LATER));
        p.manual();p.enable();
        assertTrue(c.by(-1,p,"r1","one",LATER));
        assertArrayEquals(new int[]{39,48},c.take(p,"r1","one"));
    }
    @Test public void aChoiceBelongsToItsHalfOfTheIntervals(){
        AutoResistance p=policy("intervals");Choice c=new Choice();assertTrue(p.pushing(239900));assertTrue(c.by(2,p,"r1","Alex",239900));
        assertFalse("the push is over, the finger still taps",p.pushing(240000));assertTrue(c.by(1,p,"r1","Alex",240000));
        assertArrayEquals(new int[]{40,51},c.take(p,"r1","Alex"));
        assertTrue(c.by(-1,p,"r1","Alex",240100));assertArrayEquals(new int[]{39,48},c.take(p,"r1","Alex"));
    }
    @Test public void aChoiceGoesWithItsPage(){
        AutoResistance p=policy("hold");Choice c=new Choice();assertTrue(c.by(4,p,"r1","Alex",LATER));c.drop();
        assertNull(c.take(p,"r1","Alex"));assertEquals(40,c.goal(p,"r1","Alex",LATER));
    }
    @Test public void nothingIsChosenForAClassATrackOrTheRidersOwnHand(){
        for(String program:new String[]{"class","game"}){AutoResistance p=policy(program);p.request(30,40,"x",0);assertFalse(new Choice().by(1,p,"r1","Alex",LATER));}
        AutoResistance p=policy("hold");p.manual();assertFalse(new Choice().by(1,p,"r1","Alex",LATER));assertFalse(new Mark(p,"r1","Alex").still(p,"r1","Alex"));
    }

    // ---- A button that goes on while a finger rests on it
    /** A button at 40 with an end at 45, on a clock that runs only when it's told to. */
    private static final class Button {
        int level=40,end=45,steps;boolean pressed=true,enabled=true,there=true;final ArrayDeque<Runnable> clock=new ArrayDeque<>();
        final Held held=new Held(()->{steps++;if(level<end)level++;enabled=level<end;},()->pressed && enabled && there,(r,ms)->{assertEquals(Held.EVERY_MS,ms);clock.add(r);});
        void run(int ticks){for(int n=0;n<ticks && !clock.isEmpty();n++)clock.poll().run();}
    }
    @Test public void aHeldButtonStepsWhileTheFingerRests(){
        Button b=new Button();b.end=100;b.held.begin();assertEquals("the first step comes at once",41,b.level);b.run(6);assertEquals(47,b.level);
        b.held.end();b.run(9);assertEquals("the finger lifted",47,b.level);assertTrue(b.clock.isEmpty());
    }
    /** Android doesn't tell a switched-off button that the finger lifted: it has to end by itself at its end. */
    @Test public void aHeldButtonEndsAtItsEnd(){
        Button b=new Button();b.held.begin();b.run(50);assertEquals(45,b.level);assertEquals(5,b.steps);assertTrue("nothing waits any more",b.clock.isEmpty());
        b.level=43;b.enabled=true;b.run(50);assertEquals("a tap on the other button stays",43,b.level);
    }
    @Test public void aHeldButtonEndsWithACancelAndWhenItLeavesTheScreen(){
        Button b=new Button();b.end=100;b.held.begin();b.run(2);b.pressed=false;b.run(9);assertEquals("the page took the finger",43,b.level);assertTrue(b.clock.isEmpty());
        b=new Button();b.end=100;b.held.begin();b.run(2);b.there=false;b.run(9);assertEquals("the sheet closed under it",43,b.level);assertTrue(b.clock.isEmpty());
        b.there=true;b.run(9);assertEquals(43,b.level);
    }
    @Test public void aSecondHoldDoesNotRunTwice(){
        Button b=new Button();b.end=100;b.held.begin();b.held.end();b.held.begin();assertEquals(42,b.level);b.run(1);assertEquals("the first one's last tick does nothing",42,b.level);b.run(1);assertEquals(43,b.level);
        assertEquals(1,b.clock.size());
    }
}
