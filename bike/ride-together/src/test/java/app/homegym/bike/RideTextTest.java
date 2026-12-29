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
            assertEquals((s/60)+":"+String.format(Locale.US,"%02d",s%60),RideText.countdown(s));
        }
        assertEquals("0:00",RideText.countdown(-10));
    }

    @Test public void clocksOnThePagesHaveNoLeadingZero(){
        String[][] all={{"-5","0:00"},{"7999","0:07"},{"59000","0:59"},{"75000","1:15"},{"599999","9:59"},{"600000","10:00"},{"3599999","59:59"},{"3600000","1:00:00"},{"4170000","1:09:30"},{"36000000","10:00:00"},{"86400000","24:00:00"}};
        for(String[] one:all)assertEquals(one[1],RideText.time(Long.parseLong(one[0])));
    }

    @Test public void aHyphenInAWordIsNeverAsWideAsAFigure(){
        for(String words:new String[]{"Auto-Pause · 70 rpm","30 min Low-Impact Ride","5-second samples","Wi-Fi","bike/tools/bike-link.py pair 22628005","2026-12-28"})assertFalse(words,RideText.evenFigures(words));
        for(String words:new String[]{"","—","12:34","1,204 kJ","-5","+8 · -5","1–3 of 6","Alex - 12:34"})assertTrue(words,RideText.evenFigures(words));
    }

    @Test public void theAppsOwnRidesHaveNamesLikeAnyOther(){
        assertEquals("Free Ride",RideText.title("Free ride"));assertEquals("Scenic Ride",RideText.title("Scenic ride"));
        assertEquals("Scenic · Stelvio Pass, Italian Alps",RideText.title("Scenic · Stelvio Pass, Italian Alps"));
        assertEquals("the name while a video's isn't known","Scenic Ride",RideText.title(ScenicRules.rideTitle("")));
    }

    @Test public void aFigureIsReadOutWithItsNameAndItsUnit(){
        assertEquals("Cadence 85 rpm",RideText.spoken("Cadence","85","rpm"));
        assertEquals("Power 195 watts",RideText.spoken("Power","195","watts"));
        assertEquals("Heart rate 147",RideText.spoken("Heart rate","147",""));
        assertEquals("Heart rate unavailable",RideText.spoken("Heart rate","—",""));
        assertEquals("Distance unavailable",RideText.spoken("Distance","—","mi"));
    }

    @Test public void aRideWithoutAReadingHasNoMiles(){
        RideEngine ride=new RideEngine();assertEquals("—",RideText.distance(ride));
        ride.restore(600000,0,0,0,0,0,0);assertEquals("ridden for ten minutes, never measured","—",RideText.distance(ride));
        ride.restore(600000,1000,0,0,0,0,0);assertEquals("measured, and standing still","0.00",RideText.distance(ride));
        ride.restore(600000,600000,600000,90000,49800,200,5.04*RideEngine.METERS_PER_MILE);assertEquals("5.04",RideText.distance(ride));
    }

    @Test public void aSavedRideSaysOnlyWhatIsMissing(){
        long ride=45*60000;
        assertEquals("a whole ride",  "",RideText.missing(ride,ride,ride));
        assertEquals("a strap that took a moment","",RideText.missing(ride,ride-85000,ride-20000));
        assertEquals("nothing at all: its figures are dashes","",RideText.missing(ride,0,0));
        assertEquals("Heart rate for 32 of 45 min",RideText.missing(ride,32*60000,ride));
        assertEquals("Bike readings for 41 of 45 min",RideText.missing(ride,0,41*60000));
        assertEquals("Heart rate for 32 of 45 min · Bike readings for 41 of 45 min",RideText.missing(ride,32*60000,41*60000));
        assertEquals("a few seconds are a minute, not none","Heart rate for 1 of 45 min",RideText.missing(ride,9000,ride));
        assertEquals("damaged","",RideText.missing(ride,Double.NaN,-5));
    }

    @Test public void aRideWithoutPointsSaysWhy(){
        assertEquals("No heart rate, so no points",RideText.noScore("points",false,false));
        assertEquals("No max heart rate, so no points",RideText.noScore("points",true,false));
        assertEquals("No zone time counted, so no points",RideText.noScore("points",true,true));
        assertEquals("No heart rate, so no effort score",RideText.noScore("effort score",false,false));
    }

    @Test public void livePowerAndHeartUseTheSameWholeNumbers(){
        for(double n:new double[]{-0.0,0,0.01,0.49,0.5,1.5,74,75.49,75.50,75.51,136.99,199.5,2499.99,2500,2501,
                                   -1,Double.NaN,Double.POSITIVE_INFINITY}){
            assertEquals(String.format(Locale.US,"%.0f",n),RideText.sensor(n));
        }
    }

    @Test public void powerHasACommaFromAThousandWattsOn(){
        String[][] all={{"0","0"},{"195.4","195"},{"999.4","999"},{"999.5","1,000"},{"1040","1,040"},{"2500","2,500"},{"-100","-100"}};
        for(String[] one:all)assertEquals(one[1],RideText.power(Double.parseDouble(one[0])));
    }

    @Test public void odometerAndRaceKeepTheSamePrecisionAndRounding(){
        for(long n:new long[]{-1,0,7,10,99,100,105,9999,10000,10004,10005,10015,99994,99995,137100,Long.MAX_VALUE}){
            long h=Math.max(0,n);
            String expected=h>=10000?String.format(Locale.US,h>=99995?"%,.0f":"%.1f",h/100.0):String.format(Locale.US,"%d.%02d",h/100,h%100);
            assertEquals(expected,RideStats.milesText(n));
            assertEquals(expected,RaceMath.miles(n));
        }
    }

    @Test public void milesHaveACommaFromAThousandOn(){
        String[][] all={{"0","0.00","0.0"},{"2484","24.84","24.8"},{"9994","99.94","99.9"},{"10140","101.4","101.4"},{"99994","999.9","999.9"},{"99996","1,000","1,000"},{"137100","1,371","1,371"},{"1234560","12,346","12,346"}};
        for(String[] one:all){
            long hundredths=Long.parseLong(one[0]);double meters=hundredths/100.0*RideEngine.METERS_PER_MILE;
            assertEquals(one[1],RideText.miles(hundredths));assertEquals("as on every other page",Ui.miles(meters),RideText.miles(hundredths));
            assertEquals(one[2],RideText.shortMiles(meters));
        }
        assertEquals("a lead in a month that counts miles","1,371 mi",RaceText.words(Leaderboard.Metric.DISTANCE,137100));
    }

    @Test public void whatRidesComeToIsInHoursAndMinutes(){
        String[][] all={{"-5","0 s"},{"40000","40 s"},{"59999","59 s"},{"60000","1 min"},{"2700000","45 min"},{"3599999","59 min"},{"3600000","1 h"},{"3900000","1 h 5 min"},{"10800000","3 h"},{"68520000","19 h 2 min"},{"4443900000","1,234 h 25 min"}};
        for(String[] one:all)assertEquals(one[1],RideText.hours(Long.parseLong(one[0])));
    }

    @Test public void aCountHasACommaFromAThousandOn(){
        String[][] all={{"0","0"},{"999","999"},{"1000","1,000"},{"10080","10,080"}};
        for(String[] one:all)assertEquals(one[1],RideText.count(Long.parseLong(one[0])));
    }
}
