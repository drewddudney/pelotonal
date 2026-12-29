package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** The panel stands over a game: it draws only when there is something to see. */
public class RacePanelTest {
    @Test public void aBarMovesOnlyForAChangeOneCanSeeAndAtMostEveryTwoSeconds() {
        assertFalse(RacePanel.moves(.99f, 60000));
        assertFalse(RacePanel.moves(400, 1999));
        assertTrue(RacePanel.moves(1, 2000));
    }

    @Test public void aRideOfPointsHardlyMovesTheBars() {
        // Zone 3 for an hour, read once a second, against 1,034.87 points on a bar of 508 px: every hundredth used to be drawn 30 times.
        int moves = 0;
        double shown = 0;
        long moved = 0;
        for (int second = 1; second <= 3600; second++) {
            double px = 508 * (second / 60.0 * 100) / 103487;
            if (RacePanel.moves((float) (px - shown), second * 1000L - moved)) { moves++; shown = px; moved = second * 1000L; }
        }
        assertTrue("" + moves, moves > 20 && moves < 32);
    }
}
