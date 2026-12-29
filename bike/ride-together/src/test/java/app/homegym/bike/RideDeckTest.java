package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class RideDeckTest {
    /** About as wide as Inter Display Bold draws it: 32.5 px for every digit at 52 px, 13.8 px for a comma. */
    private static float wide(String figure,float px){float w=0;for(char c:figure.toCharArray())w+=c==','?13.8f:32.5f;return w*px/52;}

    /** Over a class and under a show, a scenic ride or a game: the last digit of 1,050 W is as much there as the first. */
    @Test public void wattsAreNeverCut(){
        for(int[] deck:new int[][]{{RideDeck.BIG_VIDEO,RideDeck.PLACE_VIDEO},{RideDeck.BIG,RideDeck.WATTS}})for(String watts:new String[]{"—","0","95","999","1,050","2,204"}){
            float px=RideStats.fitted(deck[0],wide(watts,deck[0]),deck[1],RideDeck.LEAST);
            assertTrue(watts+" is "+wide(watts,px)+" px wide in "+deck[1],wide(watts,px)<=deck[1]+.01);
            assertTrue("as large as a rider has to read it",px>=RideDeck.LEAST);
            if(!watts.contains(","))assertEquals("three digits stay as large as the rest",deck[0],px,0);
        }
    }
}
