package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** What may take a ride over: a class or a game that isn't finished never turns into "Watching a show" by itself. */
public class RiderRulesTest {
    private static final String CLASS="Finish your class first.",GAME="Finish your game first.",URL="ridelibrary://class/0123";

    @Test public void aClassIsFinishedFirst(){
        for(String next:new String[]{"watch","scenic","game"}){
            assertEquals(CLASS,RiderRules.finishFirst(true,"class","",URL,false,next,"Castles"));
            assertEquals("a class known only by its link",CLASS,RiderRules.finishFirst(true,"free","",URL,false,next,"Castles"));
            assertEquals("a class known only by its kind",CLASS,RiderRules.finishFirst(true,"class","","",false,next,"Castles"));
        }
    }
    @Test public void aClassWaitsForAGameAndForAnotherClass(){
        String other="ridelibrary://class/4567";
        assertEquals(GAME,RiderRules.finishFirst(true,"game","Castles","",false,"class",URL));
        assertEquals("another class",CLASS,RiderRules.finishFirst(true,"class","",other,false,"class",URL));
        assertEquals("a class known only by its kind",CLASS,RiderRules.finishFirst(true,"class","","",false,"class",URL));
        assertEquals("the class of the ride goes on","",RiderRules.finishFirst(true,"class","",URL,false,"class",URL));
        for(String mode:new String[]{"free","watch","scenic"})assertEquals(mode+" becomes the class","",RiderRules.finishFirst(true,mode,"Watching a show","",false,"class",URL));
        for(String mode:new String[]{"free","watch","scenic","class","game"})assertEquals("no ride","",RiderRules.finishFirst(false,mode,"Castles",other,false,"class",URL));
    }
    /** The class is done; what's missing is the ride's own end. */
    @Test public void afterAClassHasPlayedToItsEndOnlyTheRideHasToEnd(){
        for(String next:new String[]{"watch","scenic","game"})assertEquals("End your ride first.",RiderRules.finishFirst(true,"class","",URL,true,next,"Castles"));
        assertEquals("a cool-down class","End your ride first.",RiderRules.finishFirst(true,"class","",URL,true,"class","ridelibrary://class/4567"));
        assertEquals("the same class once more","",RiderRules.finishFirst(true,"class","",URL,true,"class",URL));
        assertEquals("the ride is over, too","",RiderRules.finishFirst(false,"free","",URL,true,"watch",""));
    }
    @Test public void aGameIsFinishedFirstAndGoesOnAsItself(){
        assertEquals(GAME,RiderRules.finishFirst(true,"game","Lap Race","",false,"watch",""));
        assertEquals(GAME,RiderRules.finishFirst(true,"game","Lap Race","",false,"scenic",""));
        assertEquals("another game",GAME,RiderRules.finishFirst(true,"game","Lap Race","",false,"game","Castles"));
        assertEquals("",RiderRules.finishFirst(true,"game","Lap Race","",false,"game","Lap Race"));
    }
    @Test public void aFreeRideAShowAndAScenicRouteMayBeTakenOver(){
        for(String mode:new String[]{"free","watch","scenic"})for(String next:new String[]{"watch","scenic","game"})
            assertEquals(mode+" to "+next,"",RiderRules.finishFirst(true,mode,"Watching a show","",false,next,"Castles"));
    }
    @Test public void withoutARideNothingIsInTheWay(){
        for(String mode:new String[]{"free","watch","scenic","class","game"})for(String next:new String[]{"watch","scenic","game"})
            assertEquals("",RiderRules.finishFirst(false,mode,"Lap Race",URL,false,next,"Castles"));
    }
    @Test public void aClassOpenForUnderAMinuteDoesntNameTheRide(){
        assertTrue(RiderRules.onlyLooked(0,0));
        assertTrue(RiderRules.onlyLooked(754000,756500)); // looked in for 2.5 s of a free ride
        assertTrue(RiderRules.onlyLooked(0,59999));
        assertFalse(RiderRules.onlyLooked(0,60000));
        assertFalse(RiderRules.onlyLooked(754000,900000));
        assertFalse("after a restart nobody knows what it was before",RiderRules.onlyLooked(-1,2000));
    }
    @Test public void aClosedPlayerTakesOnlyItsOwnClassAway(){
        String other="ridelibrary://class/4567";
        assertTrue("looked at without a ride: the next ride isn't this class's",RiderRules.classGoes(URL,URL,false,false,false,-1,0));
        assertTrue("looked at for a moment during a ride, and closed",RiderRules.classGoes(URL,URL,false,true,true,754000,756500));
        assertFalse("another class has begun since (this one was still in its Mini Player)",RiderRules.classGoes(URL,other,false,true,true,754000,756500));
        assertFalse("and nobody rides yet",RiderRules.classGoes(URL,other,false,false,true,-1,0));
        assertFalse("the same class is open in another player",RiderRules.classGoes(URL,URL,true,true,true,754000,756500));
        assertFalse("only covered: the screen went dark",RiderRules.classGoes(URL,URL,false,true,false,754000,756500));
        assertFalse("ridden for over a minute",RiderRules.classGoes(URL,URL,false,true,true,754000,820000));
        assertFalse("the ride began in this class",RiderRules.classGoes(URL,URL,false,true,true,-1,2000));
        assertFalse("a ride without a class",RiderRules.classGoes("","",false,false,true,-1,0));
    }
}
