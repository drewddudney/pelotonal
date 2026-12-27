package app.homegym.bike;

import java.util.Locale;

/**
 * Heart-zone points: each minute in a heart zone is worth 0.5, 0.75, 1, 2 or 3 points for zones 1–5. The zones follow the
 * rider's max heart rate (Household.zoneMaxHeart). Whole-number arithmetic in hundredths of a point.
 */
final class ZoneScore {
    private ZoneScore(){}
    /** Quarter-points per minute in zones 1–5. */
    static final long[] QUARTERS={2,3,4,8,12};

    /**
     * Weight every recorded millisecond, then round the ride once to hundredths of a point. A missing, damaged or impossible
     * record (more zone time than the ride lasted) earns nothing.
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

    /** Show the same hundredths that decide the race, including small changes during a ride. */
    static String text(long hundredths){
        long h=Math.max(0,hundredths);
        String whole=h<100_000?Long.toString(h/100):String.format(Locale.US,"%,d",h/100);
        long fraction=h%100;
        if(fraction==0)return whole;
        if(fraction%10==0)return whole+"."+(fraction/10);
        return whole+(fraction<10?".0":".")+fraction;
    }
}
