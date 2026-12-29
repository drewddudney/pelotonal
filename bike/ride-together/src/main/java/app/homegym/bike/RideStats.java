package app.homegym.bike;

/**
 * The arithmetic behind the ride's live figures (RideDeck, the game's bar, the resistance gear): the odometer's digits and
 * the mile it is filling, where a reading sits on its gauge, and the cool-to-hot colour ramp. Pure Java so it is unit-tested.
 */
final class RideStats {
    private RideStats(){}
    /** Easy to hard: blue, green, gold, orange, red. The heart zones' colours, and the resistance scale's. */
    static final int[] RAMP=Effort.ZONE_COLORS;
    /** The gauges' full scales: cadence in rpm, and power's floor in watts (it grows with the ride's best, {@link #powerScale}). */
    static final int CADENCE_SCALE=130,POWER_SCALE=300;
    /** The gear's dial: 270° from the bottom left (135°) clockwise to the bottom right, for resistance 0–100. */
    static final float GEAR_START=135,GEAR_SWEEP=270;

    /** {@code value} between {@code lo} and {@code hi} as 0–1 (0 for anything that isn't a number or a real range). */
    static float fraction(double value,double lo,double hi){
        if(!Double.isFinite(value) || !(hi>lo))return 0;
        return (float)Math.max(0,Math.min(1,(value-lo)/(hi-lo)));
    }
    /** The ramp's colour at 0–1, blended between its five stops. */
    static int ramp(float t){
        if(!(t>0))return RAMP[0];if(t>=1)return RAMP[RAMP.length-1];
        float at=t*(RAMP.length-1);int i=(int)at;return blend(RAMP[i],RAMP[i+1],at-i);
    }
    /** {@code a} to {@code b} at 0–1, opaque. */
    static int blend(int a,int b,float t){
        t=Math.max(0,Math.min(1,t));
        int r=Math.round(((a>>16)&255)*(1-t)+((b>>16)&255)*t),g=Math.round(((a>>8)&255)*(1-t)+((b>>8)&255)*t),bl=Math.round((a&255)*(1-t)+(b&255)*t);
        return 0xff000000|(r<<16)|(g<<8)|bl;
    }

    // ---- Miles: everything follows the hundredths the rider reads, so the bar empties as the figure turns to a whole mile ----
    /** The ride's distance in hundredths of a mile, rounded as the figure shows it. */
    static long hundredths(double meters){return !Double.isFinite(meters)?0:RaceMath.hundredths(meters);} // the Race tab's own rounding
    /** "6.82"; one decimal from 100 miles ("104.3"), like Ui.miles. */
    static String milesText(long hundredths){return RideText.miles(hundredths);}
    /** How far through the current mile, 0–1. */
    static float mileFraction(long hundredths){return Math.max(0,hundredths)%100/100f;}
    /**
     * The whole mile just reached going from one reading to the next, or 0. Only a ride moving forward counts: a first
     * reading, a restored ride or a jump of half a mile or more (another rider's ride) never celebrates.
     */
    static int mileCrossed(long before,long now){
        if(before<0 || now<=before || now-before>=50)return 0;
        return now/100>before/100?(int)(now/100):0;
    }
    /** Which characters differ between two figures of the same length (bit i for position i); -1 when the lengths differ. */
    static int rolled(String before,String now){
        if(before==null || now==null || before.length()!=now.length() || now.length()>31)return -1;
        int mask=0;for(int i=0;i<now.length();i++)if(before.charAt(i)!=now.charAt(i))mask|=1<<i;
        return mask;
    }

    // ---- Gauges ----
    /** Power's full scale: 300 W, or the ride's best rounded up to the next 50 W once it passes that. */
    static int powerScale(double rideMaxWatts){
        if(!Double.isFinite(rideMaxWatts) || rideMaxWatts<=POWER_SCALE)return POWER_SCALE;
        return (int)Math.min(2500,Math.ceil(rideMaxWatts/50)*50);
    }
    /**
     * Where a target's line stands under a gauge {@code width} wide, from its left to its right end. It is never shorter than
     * {@code least} (what a class asks for is often only ten rpm wide) and never reaches past the gauge.
     */
    static float[] mark(float lo,float hi,float width,float least){
        float from=width*lo,to=width*hi;least=Math.min(least,width);
        if(to-from<least){from=Math.max(0,Math.min(width-least,(from+to-least)/2));to=from+least;}
        return new float[]{from,to};
    }
    /** The size at which a figure {@code wide} at its own {@code size} still fits its place: smaller only as far as it must be, never under {@code least}. */
    static float fitted(float size,float wide,float place,float least){return wide<=place || wide<=0?size:Math.max(Math.min(size,least),size*place/wide);}
    /** The dial's angle in degrees for a resistance of 0–100 (out-of-range readings stop at the ends). */
    static float gearAngle(int resistance){return GEAR_START+GEAR_SWEEP*fraction(resistance,0,100);}
    /** How a heart-zone segment (1–5) is lit when the rider is in {@code zone}: 2 the zone itself, 1 the zones under it, 0 dark. */
    static int zoneLit(int zone,int segment){return zone<1 || zone>5 || segment>zone?0:segment==zone?2:1;}
}
