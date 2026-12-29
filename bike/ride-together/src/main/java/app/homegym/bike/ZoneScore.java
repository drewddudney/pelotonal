package app.homegym.bike;

import java.util.Locale;

/**
 * Heart-zone points, for the months a race goes by them. Each minute in a heart zone is worth 0.5, 0.75, 1, 2 or 3 points for zones
 * 1–5. Zones come from the max heart rate of Household.zoneMaxHeart.
 * Whole-number arithmetic in hundredths of a point; the phone app's RideCore (Swift) uses the same rules.
 */
final class ZoneScore {
    private ZoneScore(){}
    /** Quarter-points per minute in zones 1–5. */
    static final long[] QUARTERS={2,3,4,8,12};
    /** Weekly challenge bonus is kept in hundredths of a mile (ChallengeRules); in a points month 1.0 mi is 10 pts. */
    static final long BONUS_PER_HUNDREDTH_MILE=10;

    /**
     * Weight every recorded millisecond, then round the ride once to hundredths of a point.
     * A missing, damaged or impossible record (more zone time than the ride lasted)
     * earns no measured points. An explicit estimate is separate from the zone record.
     */
    static long points(long[] zoneMs,long durationMs){
        if(zoneMs==null || zoneMs.length!=5)return 0;
        long sum=0,weighted=0;
        try{
            for(int i=0;i<5;i++){
                if(zoneMs[i]<0)return 0;
                sum=Math.addExact(sum,zoneMs[i]);
                weighted=Math.addExact(weighted,Math.multiplyExact(zoneMs[i],QUARTERS[i]));
            }
        }catch(ArithmeticException e){return 0;}
        if(sum>durationMs+2000)return 0;
        return (weighted+1200)/2400; // 60,000 ms × 4 quarters per point, in hundredths
    }

    /** One explicit estimate in hundredths, never more than the ride could earn in zone 5. */
    static long validEstimate(long credit,long durationMs){
        if(credit<=0 || durationMs<1000 || durationMs>86_400_000)return 0;
        return credit<=points(new long[]{0,0,0,0,durationMs},durationMs)?credit:0;
    }

    static long racePoints(long[] zoneMs,long durationMs,long estimated){
        return zoneMs==null?validEstimate(estimated,durationMs):points(zoneMs,durationMs);
    }

    /** Show the same hundredths that decide the race, including small changes during a ride. */
    static String text(long hundredths){
        long h=Math.max(0,hundredths);
        String whole=h<100_000?Long.toString(h/100):String.format(Locale.US,"%,d",h/100);
        long fraction=h%100;
        if(fraction==0)return whole;
        if(fraction%10==0)return whole+"."+(fraction/10);
        return whole+(fraction<10?".0":".")+fraction;
    }
    /** A challenge bonus (hundredths of a mile) as whole points: "5", "10", "1,000" (bonuses are always whole points). */
    static String bonusText(long hundredthsMile){return String.format(Locale.US,"%,d",(Math.max(0,hundredthsMile)*BONUS_PER_HUNDREDTH_MILE+50)/100);}
}
