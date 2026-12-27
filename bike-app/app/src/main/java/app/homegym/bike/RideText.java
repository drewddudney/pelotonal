package app.homegym.bike;

import java.util.Locale;

/** The live displays use ASCII digits, including on a bike with a different system locale. */
final class RideText {
    private RideText(){}

    /** Ride clocks: 00:07, 59:59, 1:00:00. Do not wrap long rides at 24 hours. */
    static String clock(long millis){
        long seconds=Math.max(0,millis/1000);
        String minutesAndSeconds=twoDigits(seconds/60%60)+":"+twoDigits(seconds%60);
        return seconds<3600?minutesAndSeconds:(seconds/3600)+":"+minutesAndSeconds;
    }

    /** The bike reports nonnegative hundredths of watts; heart readings are in bpm. */
    static String sensor(double value){
        if(Double.compare(value,0.0)>=0 && value<=2500)return Long.toString(Math.round(value));
        return String.format(Locale.US,"%.0f",value);
    }

    /** The odometer and race already rounded to hundredths. One decimal from 100 miles on. */
    static String miles(long hundredths){
        long h=Math.max(0,hundredths);
        if(h>=10000)return String.format(Locale.US,"%.1f",h/100.0);
        return (h/100)+"."+twoDigits(h%100);
    }

    private static String twoDigits(long n){return n<10?"0"+n:Long.toString(n);}
}
