package app.homegym.bike;

import org.junit.Test;
import static app.homegym.bike.AutoSource.*;
import static org.junit.Assert.*;

/** Auto follows a game or a class only while it's there, and afterwards the rider can use it again in the same ride. */
public class AutoSourceTest {
    @Test public void aRideOfOnesOwn(){
        for(String mode:new String[]{"free","watch","scenic","class"})for(String screen:new String[]{null,"free","watch","scenic","class"})assertEquals(OWN,of(mode,screen,false,false));
    }
    @Test public void aGameCountsWhileItRuns(){
        assertEquals(TRACK,of("game","game",true,false));
        assertEquals("paused: the screen isn't armed, the game is there",TRACK,of("game",null,true,false));
        assertEquals("before the first ride",TRACK,of("free","game",true,false));
        // The ride keeps the game's name after it: Auto is the rider's own again.
        assertEquals(OWN,of("game","free",false,false));assertEquals(OWN,of("game",null,false,false));
        assertEquals("a game left open behind a class",LESSON,of("class","class",true,true));
    }
    @Test public void aGameThatOnlyReadsTheBikeHasNoAuto(){
        assertEquals(NONE,of("game","game",false,false));assertEquals("and gives it back",OWN,of("game","free",false,false));
    }
    @Test public void aClassCountsWhileItPlaysOnTheFullScreen(){
        assertEquals(LESSON,of("class","class",false,true));assertEquals("paused",LESSON,of("class",null,false,true));
        assertEquals("over, closed or in its box",OWN,of("class","free",false,false));
    }
    @Test public void onlyATrackTakesAutoAlong(){
        for(AutoSource from:values())for(AutoSource to:values())assertEquals(from+" to "+to,from==to || from==OWN && to==TRACK,from.carries(to));
    }
    private static final long LATER=600000;
    private static AutoResistance on(String program){AutoResistance p=new AutoResistance();p.profile=program;p.hold=40;p.ceiling=65;p.enable();step(p,1000,40,5);return p;}
    private static int step(AutoResistance p,long now,int at,int encoder){
        return p.step(now,AutoResistance.CHECKED_VERSION,true,LATER,new BikeHardware.Snapshot(new BikeHardware.Frame(85,18000,at,at,"26:10:16:10:0:0:1",encoder,0,0,0,0,false,false,true),now,1,true),true);
    }
    @Test public void autoGoesWithWhatItFollowed(){
        for(AutoSource from:values())for(AutoSource to:values()){
            AutoResistance p=on("hold");p.profile=from.program("hold");from.handOver(p,to);String says=from+" to "+to;
            assertEquals(says,from.carries(to),p.enabled);assertEquals(says,to.program("hold"),p.profile);
        }
    }
    /** The screen has said "Tap Auto". A game that begins, or a class, changes nothing about that: only a tap turns the motor again. */
    @Test public void theKnobEndsAutoForWhateverComesNext(){
        for(AutoSource to:new AutoSource[]{TRACK,LESSON,NONE}){
            AutoResistance p=on("hold");step(p,1500,47,6);assertEquals(AutoWords.Who.KNOB,AutoWords.who(p));
            OWN.handOver(p,to);assertEquals(to.toString(),AutoWords.Who.MANUAL,AutoWords.who(p));
            for(long now=2000;now<30000;now+=250){p.request(25,35,"straight",now);assertEquals(-1,step(p,now,47,6));}
            assertFalse(to.toString(),p.enabled);assertEquals(0,p.resumes);
        }
        // In one and the same game the knob is only a pause.
        AutoResistance p=on("hold");p.profile="game";p.request(38,42,"straight",1000);step(p,1500,30,6);TRACK.handOver(p,TRACK);assertEquals(AutoWords.Who.KNOB,AutoWords.who(p));
    }
    /** Another app has no Manual, so Auto doesn't go on behind it, and nothing brings it back there. */
    @Test public void autoNeedsOneOfOurScreens(){
        Sight s=new Sight();long now=0;
        for(;now<60000;now+=250)assertFalse(s.lost(true,AutoWords.Who.AUTO,now));
        for(long end=now+Sight.AWAY_MS-250;now<=end;now+=250)assertFalse("from one of our screens to the next",s.lost(false,AutoWords.Who.AUTO,now));
        assertFalse(s.lost(true,AutoWords.Who.AUTO,now));long gone=now+=250;
        for(;now<gone+Sight.AWAY_MS;now+=250)assertFalse("the moment starts anew",s.lost(false,AutoWords.Who.AUTO,now));
        for(AutoWords.Who who:AutoWords.Who.values())assertEquals(who.toString(),who==AutoWords.Who.AUTO || who==AutoWords.Who.KNOB,s.lost(false,who,now));
        assertTrue("and also when it's switched on there",s.lost(false,AutoWords.Who.AUTO,now+60000));assertFalse(s.lost(true,AutoWords.Who.AUTO,now+60250));
    }
    @Test public void aFaultWaitsForATapWhereverTheRiderGoes(){
        for(AutoSource to:new AutoSource[]{OWN,TRACK,LESSON}){AutoResistance p=on("hold");p.fault("Bike connection changed · Auto stopped");OWN.handOver(p,to);assertEquals(to.toString(),AutoWords.Who.STOPPED,AutoWords.who(p));}
    }
    @Test public void theProgramIsTheSourcesOrTheRiders(){
        for(String now:new String[]{"hold","intervals","class","game"}){
            assertEquals("game",TRACK.program(now));assertEquals("class",LESSON.program(now));
            for(AutoSource own:new AutoSource[]{OWN,NONE})assertEquals("intervals".equals(now)?"intervals":"hold",own.program(now));
        }
    }
}
