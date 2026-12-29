package app.homegym.bike;

import static org.junit.Assert.*;
import org.junit.Test;

/** On the bike's 1920 px: the box is 576 wide and starts at the lower right (1320 to 1896); the Auto page is 1240 wide, the ride menu 1160, a question 780, a side panel 620, the resistance switch 384. */
public class BoxRoomTest {
    private static int beside(int wide,int left,int right){return BoxRoom.beside(1920,wide,left,right,24);}
    @Test public void aSheetStandsBesideTheBoxWhereItStarts(){
        assertEquals(56,beside(1240,1320,1896));assertEquals(136,beside(1160,1320,1896));assertEquals(516,beside(780,1320,1896));
    }
    @Test public void theSheetsOfWatchFitBesideTheBoxAtBothEnds(){
        for(int wide:new int[]{WatchScreen.Minimum.WIDE,ScenicScreen.BESIDE})for(int box:new int[]{24,1320})assertTrue(wide+" beside "+box,beside(wide,box,box+576)>=24);
    }
    @Test public void withTheBoxAtTheLeftItStandsAtTheRight(){
        assertEquals(624,beside(1240,24,600));assertEquals(624,beside(780,24,600));
    }
    @Test public void itStaysInTheMiddleWhenTheBoxIsNotInItsWay(){
        assertEquals(-1,beside(480,1320,1896));assertEquals(-1,beside(480,24,600));
        assertEquals("no box, or one that has just closed",-1,beside(1240,0,0));
    }
    @Test public void itStaysInTheMiddleWhenNeitherSideHasTheRoom(){
        assertEquals(-1,beside(1240,672,1248));assertEquals(-1,beside(1760,1320,1896));assertEquals(-1,beside(1240,1200,1776));
    }
    private static int spot(int... taken){return BoxRoom.spot(1920,384,64,24,taken);}
    @Test public void theSwitchStandsAtTheRightUnlessSomethingLiesThere(){
        assertEquals(1472,spot());assertEquals(1472,spot(0,0));assertEquals("the race panel is at the left",1472,spot(0,620));
        assertEquals("the video box",64,spot(1320,1896));assertEquals("the music panel",64,spot(1300,1920));
    }
    @Test public void withBothEndsTakenItStandsBetweenThem(){
        assertEquals("the race panel, and the box at the right",644,spot(0,620,1320,1896));
        assertEquals("the music panel, and the box at the left",892,spot(1300,1920,24,600));
        assertEquals("no room at all: where it always is",1472,spot(0,620,900,1476,1470,1920));
    }
    @Test public void whereverTheBoxIsDraggedTheSwitchIsClearOfIt(){
        for(int box=0;box<=1344;box+=4){int x=spot(box,box+576);assertEquals("box at "+box,true,x>=64 && x<=1472 && (x+384+24<=box || x>=box+576+24));}
    }
    @Test public void withAPanelOpenItIsClearOfBothOrWhereItAlwaysIs(){
        for(int box=0;box<=1344;box+=4)for(int[] panel:new int[][]{{0,620},{1300,1920}}){
            int x=spot(panel[0],panel[1],box,box+576);
            assertEquals("box at "+box,true,x==1472 || x>=64 && x<1472 && (x+384+24<=box || x>=box+576+24) && (x+384+24<=panel[0] || x>=panel[1]+24));
        }
    }
    @Test public void nothingEverStandsUnderTheBoxOrOverTheEdge(){
        for(int wide=400;wide<=1800;wide+=20)for(int left=0;left<=1344;left+=8){
            int x=beside(wide,left,left+576);if(x<0)continue;
            assertEquals(wide+" beside "+left,true,x>=24 && x+wide<=1920-24 && (x+wide<=left-24 || x>=left+576+24));
        }
    }
}
