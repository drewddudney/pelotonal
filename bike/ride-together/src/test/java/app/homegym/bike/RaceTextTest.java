package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** Points as every page shows them: always two decimals, so that a running figure keeps its length. */
public class RaceTextTest {
    @Test public void pointsAlwaysHaveTwoDecimals() {
        assertEquals("0.00", RaceText.points(0));
        assertEquals("0.05", RaceText.points(5));
        assertEquals("0.70", RaceText.points(70));
        assertEquals("207.00", RaceText.points(20700));
        assertEquals("206.50", RaceText.points(20650));
        assertEquals("999.99", RaceText.points(99999));
        assertEquals("1,000.00", RaceText.points(100000));
        assertEquals("1,034.87", RaceText.points(103487));
        assertEquals("12,345.60", RaceText.points(1234560));
        assertEquals("0.00", RaceText.points(-5));
    }

    @Test public void aFigureKeepsItsLengthWhileItGrows() {
        for (long score = 20600; score <= 20800; score++) assertEquals(6, RaceText.points(score).length());
    }

    @Test public void onlyPointsHaveDecimalsOfTheirOwn() {
        assertEquals("206.50 pts", RaceText.words(Leaderboard.Metric.POINTS, 20650));
        assertEquals("7,431 cal", RaceText.words(Leaderboard.Metric.CALORIES, 7431));
        assertEquals("40.27 mi", RaceText.words(Leaderboard.Metric.DISTANCE, 4027));
        assertEquals("7,431", RaceText.figure(Leaderboard.Metric.CALORIES, 7431));
        assertEquals("1,236 cal", RaceText.words(Leaderboard.Metric.BURNED, 1236));
        assertEquals("a time has its units in it", "12 h 8 min", RaceText.words(Leaderboard.Metric.TIME, 43_685));
        assertEquals("1 ride", RaceText.words(Leaderboard.Metric.RIDES, 1));
        assertEquals("1,002 rides", RaceText.words(Leaderboard.Metric.RIDES, 1002));
    }

    @Test public void theRaceHasOneName() {
        long december = Homes.at("2026-12-28T18:00");
        assertEquals("December Race", RaceText.title(true, december));
        assertEquals("who isn't in it", "December Distance", RaceText.title(false, december));
    }
}
