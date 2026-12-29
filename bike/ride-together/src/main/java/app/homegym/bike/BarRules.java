package app.homegym.bike;

import java.util.Arrays;
import java.util.HashSet;
import java.util.Locale;
import java.util.Set;

/**
 * How the ride bar shares out its room ({@link RideBar}): the pills at the sides never touch the dock, the live figures in them are
 * all of one size with the same space between any two of a pill, and none of them moves because a digit changed. That size is never
 * under 51 px in a ride of up to ten hours and a hundred miles, however hard the sprint. Pure Java, unit-tested.
 */
final class BarRules {
    private BarRules(){}
    /** Mockup px: a page in the dock, with its name under its mark and without; the pills of a ride; what the readings before one may take. */
    static final int NAMED=106, MARK=84, SIDE=529, LOBBY=443;
    static int dock(int pages,boolean names){return names?pages*NAMED+10:pages*MARK+14;}

    /** Mockup px: a live figure, the word under it, and the least space between two figures. */
    static final float FIGURE=52, WORD=22, GAP=20;
    /** From an hour on the clock is two characters longer. Miles have one decimal then ("24.8"), and watts never have their comma here ("1050"). */
    static boolean anHour(long rideMs){return rideMs>=3_600_000;}
    static String miles(double meters,boolean anHour){return anHour?RideText.shortMiles(meters):RideText.miles(RideStats.hundredths(meters));}
    static String watts(double watts){return RideText.sensor(watts);}
    /** The least room of the clock, the miles and the watts. */
    static final String CLOCK="00:00", WATTS="000";
    static String leastMiles(boolean anHour){return anHour?"00.0":"00.00";}
    /** What a figure needs room for: every digit it has, each as wide as a 0, and never less than {@code least} ("00:00"). */
    static String room(String figure,String least){
        StringBuilder b=new StringBuilder(figure.length());
        for(int i=0;i<figure.length();i++){char c=figure.charAt(i);b.append(c>='0' && c<='9'?'0':c);}
        return b.length()>least.length()?b.toString():least;
    }
    /** How long the room for a longer figure stays: watts go over and under 1,000 many times in one sprint. */
    static final long HOLD_MS=10_000;
    /** The room a figure has from now on: more at once, less only when it hasn't needed it for a while. */
    static String keep(String has,String needs,long unusedMs){return needs.length()>=has.length() || unusedMs>=HOLD_MS?needs:has;}
    /** How large a row's figures can be, in parts of their full size, with {@code gap} between any two in {@code room}. */
    static float scale(float room,float gap,float... wide){
        float all=0;for(float w:wide)all+=w;
        return all<=0?1:Math.min(1,(room-gap*(wide.length-1))/all);
    }
    /** Where each of them starts: the first at 0, the end of the last one at {@code room}, the same space between any two. */
    static float[] starts(float room,float... wide){
        float all=0;for(float w:wide)all+=w;
        float gap=wide.length<2?0:(room-all)/(wide.length-1),x=0;float[] at=new float[wide.length];
        for(int i=0;i<wide.length;i++){at[i]=x;x+=wide[i]+gap;}
        return at;
    }

    /** So many characters of a ride's name fit under its clock. */
    static final int NAME=14;
    private static final Set<String> LEADING=new HashSet<>(Arrays.asList("a","after","an","and","at","before","by","for","from","in","into","of","on","or","over","the","through","to","under","vs","with"));
    /** A word that only leads to the next one ("with", "before", "di"): a name doesn't end in it. */
    private static boolean leads(String word){
        String small=word.toLowerCase(Locale.ROOT);
        return !Character.isLetterOrDigit(word.charAt(0)) || LEADING.contains(small) || word.length()<=3 && Character.isLetter(word.charAt(0)) && word.equals(small);
    }
    /**
     * A ride's name in at most {@code most} characters: as many whole words as fit ("Low Impact Sunday" → "Low Impact"). A class that
     * is too long with its minutes goes without them ("30 min Low Impact Ride" → "Low Impact"). "" when not even one word fits.
     */
    static String name(String full,int most){
        String s=full.trim();if(s.length()<=most)return s;
        s=s.replaceFirst("(?i)^\\d+\\s*min(ute)?s?\\s+","");if(s.length()<=most)return s;
        int end=most;while(end>0 && s.charAt(end)!=' ')end--;
        s=s.substring(0,end).replaceFirst("[^\\p{L}\\p{N})!?+]+$","");
        for(int last=s.lastIndexOf(' ');!s.isEmpty() && leads(s.substring(last+1));last=s.lastIndexOf(' '))s=last<0?"":s.substring(0,last).replaceFirst("[^\\p{L}\\p{N})!?+]+$","");
        return s;
    }

    /** Two quick taps on Start Ride: the second one lands on Pause or the ride menu, which stand there the moment the ride starts. */
    static final long SETTLE_MS=400;
    static boolean meant(long sinceStartMs){return sinceStartMs>=SETTLE_MS;}
}
