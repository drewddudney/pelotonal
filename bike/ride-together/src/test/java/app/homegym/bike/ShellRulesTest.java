package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class ShellRulesTest {
    private static final int NONE=ShellRules.NONE,GOING=ShellRules.GOING,PAUSED=ShellRules.PAUSED;

    @Test public void howTheRideIs(){
        assertEquals(NONE,ShellRules.ride(false,0));assertEquals(GOING,ShellRules.ride(true,0));
        assertEquals(GOING,ShellRules.ride(true,5000));assertEquals(PAUSED,ShellRules.ride(false,5000));
    }
    @Test public void onlyAStartAndAnEndMakeThePageAnew(){
        assertTrue(ShellRules.turned(NONE,GOING));assertTrue(ShellRules.turned(GOING,NONE));assertTrue(ShellRules.turned(PAUSED,NONE));
        assertTrue("a ride that comes back paused",ShellRules.turned(NONE,PAUSED));
        assertFalse("Pause",ShellRules.turned(GOING,PAUSED));assertFalse("Resume",ShellRules.turned(PAUSED,GOING));
        for(int same:new int[]{NONE,GOING,PAUSED})assertFalse(ShellRules.turned(same,same));
    }
    @Test public void newCaloriesShowOnTheBoardDuringARideToo(){
        assertTrue(ShellRules.showsCalories(MainActivity.Screen.BOARD,true));assertTrue(ShellRules.showsCalories(MainActivity.Screen.BOARD,false));
        assertTrue(ShellRules.showsCalories(MainActivity.Screen.HOME,false));
        assertFalse("the riding page follows by itself",ShellRules.showsCalories(MainActivity.Screen.HOME,true));
        for(MainActivity.Screen page:MainActivity.Screen.values())if(page!=MainActivity.Screen.BOARD && page!=MainActivity.Screen.HOME)
            assertFalse(page.name(),ShellRules.showsCalories(page,false) || ShellRules.showsCalories(page,true));
    }
    @Test public void twoTapsAtOnceOpenOneScreen(){
        ShellRules.Once once=new ShellRules.Once();
        assertTrue(once.may("player",50));
        for(long at:new long[]{50,60,300,1049})assertFalse(at+" ms",once.may("player",at));
        assertTrue("a second later it's meant",once.may("player",1050));
    }
    @Test public void anotherKindOfScreenOpensAtOnce(){
        ShellRules.Once once=new ShellRules.Once();
        assertTrue(once.may("player",5000));assertTrue(once.may("watch",5200));
        assertFalse(once.may("watch",5300));assertTrue(once.may("player",5400));
    }
}
