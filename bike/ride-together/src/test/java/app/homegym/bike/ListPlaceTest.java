package app.homegym.bike;

import static org.junit.Assert.*;

import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import org.junit.Test;

public class ListPlaceTest {
    private static final List<String> RIDES = Arrays.asList("e", "d", "c", "b", "a");

    @Test public void theSameRidesStandWhereTheyStood() {
        ListPlace place = new ListPlace(RIDES, 3, -40);
        assertEquals(3, place.in(RIDES));
        assertEquals(-40, place.offset);
    }

    @Test public void aRideFromElsewhereDoesNotMoveTheList() {
        assertEquals(4, new ListPlace(RIDES, 3, -40).in(Arrays.asList("f", "e", "d", "c", "b", "a")));
        assertEquals(3, new ListPlace(RIDES, 3, 0).in(Arrays.asList("e", "d", "c", "b", "older", "a")));
    }

    @Test public void aNewRideIsSeenWhenTheListIsAtItsTop() {
        List<String> more = Arrays.asList("f", "e", "d", "c", "b", "a");
        assertEquals(0, new ListPlace(RIDES, 0, 0).in(more));
        assertEquals(1, new ListPlace(RIDES, 0, -1).in(more));
    }

    @Test public void aDeletedRideLeavesItsPlaceToTheNext() {
        assertEquals(2, new ListPlace(RIDES, 2, -40).in(Arrays.asList("e", "d", "b", "a")));
        assertEquals(3, new ListPlace(RIDES, 4, -40).in(Arrays.asList("e", "d", "c", "b")));
    }

    @Test public void somebodyElsesRidesBeginAtTheirTop() {
        assertEquals(0, new ListPlace(RIDES, 3, -40).in(Arrays.asList("x", "y", "z", "w", "v")));
        assertEquals(0, new ListPlace(RIDES, 3, -40).in(Collections.emptyList()));
    }

    @Test public void ridesWithoutAnIdAreNotTakenForOneAnother() {
        ListPlace place = new ListPlace(Arrays.asList("c", "", "", "a"), 2, -40);
        assertEquals(2, place.in(Arrays.asList("c", "", "", "a")));
        assertEquals(4, place.in(Arrays.asList("d", "c", "", "", "a")));
    }
}
