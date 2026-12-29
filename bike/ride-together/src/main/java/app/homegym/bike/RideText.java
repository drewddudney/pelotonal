package app.homegym.bike;

import java.util.Locale;

/** The live displays use ASCII digits, including on a bike with a different system locale. */
final class RideText {
    private RideText(){}

    /** The clocks on every page: 0:07, 59:59, 1:00:00. */
    static String time(long millis){
        String all=clock(millis);
        return all.length()==5 && all.charAt(0)=='0'?all.substring(1):all;
    }

    /** The same with two digits for the minutes: 00:07. Do not wrap long rides at 24 hours. */
    static String clock(long millis){
        long seconds=Math.max(0,millis/1000);
        String minutesAndSeconds=twoDigits(seconds/60%60)+":"+twoDigits(seconds%60);
        return seconds<3600?minutesAndSeconds:(seconds/3600)+":"+minutesAndSeconds;
    }

    /** Class cues show total minutes without a leading zero, even beyond the hour. */
    static String countdown(long seconds){
        long s=Math.max(0,seconds);
        return (s/60)+":"+twoDigits(s%60);
    }

    /** The bike reports nonnegative hundredths of watts; heart readings are in bpm. */
    static String sensor(double value){
        if(Double.compare(value,0.0)>=0 && value<=2500)return Long.toString(Math.round(value));
        return String.format(Locale.US,"%.0f",value);
    }

    /** Live power in whole watts, with a comma from a thousand on like every other figure. */
    static String power(double watts){
        String w=sensor(watts);
        return w.length()==4 && w.charAt(0)!='-'?w.charAt(0)+","+w.substring(1):w;
    }

    /** The odometer and race already rounded to hundredths, written like Ui.miles: one decimal from 100 miles on, whole ones with their comma from 1,000 on. */
    static String miles(long hundredths){
        long h=Math.max(0,hundredths);
        if(h>=10000)return String.format(Locale.US,h>=99995?"%,.0f":"%.1f",h/100.0);
        return (h/100)+"."+twoDigits(h%100);
    }

    /** Miles where one decimal is enough or all there's room for: "24.8", "101.4", "1,371". */
    static String shortMiles(double meters){
        double mi=Math.max(0,meters)/RideEngine.METERS_PER_MILE;
        return String.format(Locale.US,mi>=999.95?"%,.0f":"%.1f",mi);
    }

    /** A count of anything, with its comma from 1,000 on. */
    static String count(long n){return n<1000?Long.toString(n):String.format(Locale.US,"%,d",n);}

    /** What several rides come to, or one of them in a sentence: "19 h 2 min", "3 h", "45 min", "40 s". A ride's own time is a clock. */
    static String hours(long millis){
        long s=Math.max(0,millis/1000),m=s/60;
        if(m<60)return m>0?m+" min":s+" s";
        return count(m/60)+" h"+(m%60>0?" "+m%60+" min":"");
    }

    /**
     * Whether the figures in these words may all be as wide as each other, so that a running number stands still. Inter makes a
     * hyphen that wide with them, so not where one stands in a word: "Auto - Pause · 70 rpm", "5 - second samples".
     */
    static boolean evenFigures(CharSequence words){
        for(int i=1;i<words.length();i++)if(words.charAt(i)=='-' && Character.isLetterOrDigit(words.charAt(i-1)))return false;
        return true;
    }

    /** A ride's miles, or "—" until the bike has measured any of it: a ride without a reading has no distance, not a distance of 0. */
    static String distance(RideEngine ride){return ride.measuredMs>0?RideStats.milesText(RideStats.hundredths(ride.distanceMeters)):"—";}

    /** The two names the app gives a ride itself, as a page shows them; they were saved, and are looked for elsewhere, in small letters. */
    static String title(String saved){return "Free ride".equals(saved)?"Free Ride":"Scenic ride".equals(saved)?"Scenic Ride":saved;}

    /** What a figure says aloud: "Cadence 85 rpm", "Heart rate 147", and "Cadence unavailable" without a reading, as the dial does. */
    static String spoken(String name,String value,String unit){
        return name+("—".equals(value)?" unavailable":" "+value+(unit.isEmpty()?"":" "+unit));
    }

    /**
     * What a saved ride is missing, in one line: "Heart rate for 32 of 45 min". Only from two whole minutes up (a strap that took
     * a moment to answer is nothing to read about), and nothing about what the ride never had: its figures say "—" themselves.
     */
    static String missing(long rideMs,double heartMs,double bikeMs){
        String heart=part("Heart rate",rideMs,heartMs),bike=part("Bike readings",rideMs,bikeMs);
        return heart.isEmpty()?bike:bike.isEmpty()?heart:heart+" · "+bike;
    }
    private static String part(String what,long rideMs,double knownMs){
        long all=Math.round(rideMs/60000.0),known=Math.max(1,Math.round(knownMs/60000));
        return !(knownMs>0) || all-known<2?"":what+" for "+known+" of "+all+" min";
    }

    /** Why a saved ride has no points, or no effort score. */
    static String noScore(String what,boolean heard,boolean zoned){return (zoned?"No zone time counted":heard?"No max heart rate":"No heart rate")+", so no "+what;}

    private static String twoDigits(long n){return n<10?"0"+n:Long.toString(n);}
}
