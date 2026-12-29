package app.homegym;

import static org.junit.Assert.*;

import java.util.HashSet;
import java.util.Set;
import org.junit.Test;

public class PicturesHeldTest {
    private static final int PICTURE=180*320*4;
    private final Set<Integer> sight=new HashSet<>(),shown=new HashSet<>();
    private final PicturesHeld<Integer> held=new PicturesHeld<>(8<<20,new PicturesHeld.Shelf<Integer>() {
        @Override public boolean inSight(Integer tile){return sight.contains(tile);}
        @Override public void release(Integer tile){assertTrue(shown.remove(tile));}
    });
    private void show(int tile){shown.add(tile);held.hold(tile,PICTURE);}

    /** A home with 388 movements, scrolled to the end and up again, 24 tiles on the screen at a time. */
    @Test public void aLongShelfNeverHoldsMoreThanItsShare() {
        for(int row=0;row<388-24;row+=4)look(row);
        for(int row=388-24;row>=0;row-=4)look(row);
    }
    private void look(int first) {
        sight.clear();
        for(int i=first;i<first+24;i++)sight.add(i);
        for(int i:sight)if(!shown.contains(i))show(i);
        assertTrue("what is on the screen keeps its picture",shown.containsAll(sight));
        assertTrue(held.bytes()<=8<<20);
        assertEquals(shown.size()*(long)PICTURE,held.bytes());
    }
    @Test public void aFullScreenStaysEvenAboveTheLimit() {
        for(int i=0;i<60;i++){sight.add(i);show(i);}
        assertEquals(60,shown.size());
        sight.clear();
        show(60);
        assertTrue("the next one makes room",held.bytes()<=8<<20);
        assertTrue(shown.contains(60));
    }
    @Test public void aBetterPictureAndAClosedPageCountOnce() {
        held.hold(1,1000);held.hold(1,300);
        assertEquals(300,held.bytes());
        held.forget(1);held.forget(1);
        assertEquals(0,held.bytes());
    }
}
