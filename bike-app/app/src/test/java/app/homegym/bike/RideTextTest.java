package app.homegym.bike;

import java.util.Locale;
import org.junit.Test;
import static org.junit.Assert.*;

public class RideTextTest {
    @Test public void elapsedClocksStillTruncateAndCountPastHours(){
        for(long ms:new long[]{Long.MIN_VALUE,-1000,0,999,1000,9999,10000,59999,60000,599999,600000,
                3599999,3600000,3609999,86400000,Long.MAX_VALUE}){
            long s=Math.max(0,ms/1000);
            assertEquals(s>=3600?String.format(Locale.US,"%d:%02d:%02d",s/3600,s/60%60,s%60)
                               :String.format(Locale.US,"%02d:%02d",s/60,s%60),RideText.clock(ms));
        }
    }

    @Test public void livePowerAndHeartUseTheSameWholeNumbers(){
        for(double n:new double[]{-0.0,0,0.01,0.49,0.5,1.5,74,75.49,75.50,75.51,136.99,199.5,2499.99,2500,2501,
                                   -1,Double.NaN,Double.POSITIVE_INFINITY}){
            assertEquals(String.format(Locale.US,"%.0f",n),RideText.sensor(n));
        }
    }

    @Test public void odometerAndRaceKeepTheSamePrecisionAndRounding(){
        for(long n:new long[]{-1,0,7,10,99,100,105,9999,10000,10004,10005,10015,Long.MAX_VALUE}){
            long h=Math.max(0,n);
            String expected=h>=10000?String.format(Locale.US,"%.1f",h/100.0):String.format(Locale.US,"%d.%02d",h/100,h%100);
            assertEquals(expected,RideStats.milesText(n));
            assertEquals(expected,RaceMath.miles(n));
        }
    }
}
