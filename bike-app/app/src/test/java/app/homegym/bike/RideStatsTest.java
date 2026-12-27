package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class RideStatsTest {
    private static final double MILE=RideEngine.METERS_PER_MILE;
    @Test public void milesFollowTheHundredthsShown(){
        assertEquals(0,RideStats.hundredths(0));assertEquals(0,RideStats.hundredths(-5));assertEquals(0,RideStats.hundredths(Double.NaN));
        assertEquals(682,RideStats.hundredths(6.82*MILE));
        assertEquals(700,RideStats.hundredths(6.996*MILE)); // reads 7.00, so the mile is already turned
        assertEquals("6.82",RideStats.milesText(682));assertEquals("0.00",RideStats.milesText(0));assertEquals("0.07",RideStats.milesText(7));
        assertEquals("12.30",RideStats.milesText(1230));assertEquals("99.99",RideStats.milesText(9999));assertEquals("104.3",RideStats.milesText(10432));
        // The same figure as Ui.miles everywhere but an exact half-hundredth, where the two may round apart for an instant.
        for(double m:new double[]{0,0.004,0.006,1.234,6.82,9.996,45.678,99.994,104.32})assertEquals(Ui_miles(m*MILE),RideStats.milesText(RideStats.hundredths(m*MILE)));
    }
    /** Ui.miles' own format (Ui itself needs Android to load). */
    private static String Ui_miles(double meters){double mi=Math.max(0,meters)/MILE;return String.format(java.util.Locale.US,mi>=100?"%.1f":"%.2f",mi);}
    @Test public void theBarFillsTowardTheNextMile(){
        assertEquals(0f,RideStats.mileFraction(0),0);assertEquals(.82f,RideStats.mileFraction(682),1e-6);
        assertEquals(.99f,RideStats.mileFraction(699),1e-6);assertEquals(0f,RideStats.mileFraction(700),0);
    }
    @Test public void aMileIsCelebratedOnlyWhenRiddenAcross(){
        assertEquals(7,RideStats.mileCrossed(699,700));assertEquals(7,RideStats.mileCrossed(698,701));assertEquals(1,RideStats.mileCrossed(99,100));
        assertEquals(0,RideStats.mileCrossed(700,701));assertEquals(0,RideStats.mileCrossed(700,700));
        assertEquals(0,RideStats.mileCrossed(-1,700)); // the first reading (a ride restored at 7.00)
        assertEquals(0,RideStats.mileCrossed(701,699)); // never backwards
        assertEquals(0,RideStats.mileCrossed(120,900)); // another ride's figure arriving
        assertEquals(0,RideStats.mileCrossed(680,730));assertEquals(7,RideStats.mileCrossed(680,729));
    }
    @Test public void onlyChangedDigitsRoll(){
        assertEquals(0b1000,RideStats.rolled("6.82","6.83"));assertEquals(0b1100,RideStats.rolled("6.89","6.90"));
        assertEquals(0b1101,RideStats.rolled("6.99","7.00"));assertEquals(0,RideStats.rolled("6.82","6.82"));
        assertEquals(-1,RideStats.rolled("9.99","10.00"));assertEquals(-1,RideStats.rolled(null,"1.00"));assertEquals(-1,RideStats.rolled("—","0.00"));
    }
    @Test public void gaugesClampToTheirScale(){
        assertEquals(.5f,RideStats.fraction(65,0,130),1e-6);assertEquals(0f,RideStats.fraction(-4,0,130),0);assertEquals(1f,RideStats.fraction(400,0,300),0);
        assertEquals(0f,RideStats.fraction(Double.NaN,0,100),0);assertEquals(0f,RideStats.fraction(50,10,10),0);
        assertEquals(300,RideStats.powerScale(0));assertEquals(300,RideStats.powerScale(299));assertEquals(300,RideStats.powerScale(Double.NaN));
        assertEquals(350,RideStats.powerScale(301));assertEquals(450,RideStats.powerScale(450));assertEquals(2500,RideStats.powerScale(9000));
    }
    @Test public void heartZonesLightUpToTheCurrentOne(){
        int[] lit=new int[5];for(int s=1;s<=5;s++)lit[s-1]=RideStats.zoneLit(3,s);
        assertArrayEquals(new int[]{1,1,2,0,0},lit);
        for(int s=1;s<=5;s++){assertEquals(0,RideStats.zoneLit(0,s));assertEquals(s==5?2:1,RideStats.zoneLit(5,s));}
        // The zones themselves: a 185 max puts 147 in zone 3 and 172 in zone 4.
        assertEquals(3,Effort.zone(147,185));assertEquals(4,Effort.zone(172,185));assertEquals(2,Effort.zone(125,185));assertEquals(0,Effort.zone(147,0));
    }
}
