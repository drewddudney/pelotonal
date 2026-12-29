package app.homegym.bike;

/** Heart-rate zones and calorie estimates. Pure Java so the rules are unit-tested. */
final class Effort {
    private Effort(){}
    /** A heart reading counts for this long; watches and straps report every 1–5 s. */
    static final long HEART_FRESH_MS=10000;
    /** Peloton-style zones as shares of max heart rate: under 65%, 65–75%, 75–85%, 85–95%, 95% and up. */
    static final double[] ZONE_FLOORS={0,.65,.75,.85,.95};
    /** Their colours, the same on every page, on the iPhone, the Watch and the Tonal. Here so that plain rules can name them. */
    static final int[] ZONE_COLORS={0xff50a5ff,0xff38ef97,0xffffd449,0xffffa416,0xffff4d49};
    static final String[] ZONE_NAMES={"Warm up","Endurance","Tempo","Threshold","Max effort"};
    /** Gross efficiency of a rider on a bike: about 24% of food energy becomes work at the pedals. */
    static final double GROSS_EFFICIENCY=0.24;

    static boolean validHeart(double bpm){return Double.isFinite(bpm) && bpm>=30 && bpm<=230;}
    static boolean validMax(int max){return max>=120 && max<=230;}
    /** First bpm of zone 1–5 for a max heart rate. */
    static int zoneFloor(int zone,int maxHeart){return zone<=1?0:(int)Math.ceil(ZONE_FLOORS[Math.min(5,zone)-1]*maxHeart-1e-9);}
    /** Zone 1–5, or 0 when the reading or the max heart rate is unusable. */
    /** A rough guess for somebody who doesn't know their maximum, 220 minus the age; 0 for an age it doesn't fit. */
    static int maxFromAge(int age){return age>=10 && age<=100?220-age:0;}
    static int zone(double bpm,int maxHeart){
        if(!validHeart(bpm) || !validMax(maxHeart))return 0;
        for(int z=5;z>1;z--)if(bpm>=zoneFloor(z,maxHeart))return z;
        return 1;
    }
    /** "121–139 bpm" style range for zone 1–5. */
    static String zoneRange(int zone,int maxHeart){
        if(zone>=5)return zoneFloor(5,maxHeart)+"+ bpm";
        if(zone<=1)return "under "+zoneFloor(2,maxHeart)+" bpm";
        return zoneFloor(zone,maxHeart)+"–"+(zoneFloor(zone+1,maxHeart)-1)+" bpm";
    }
    /** Active calories from measured work: joules ÷ 4,184 per kcal ÷ gross efficiency (about 1 kcal per kJ). */
    static double calories(double workJoules){return Double.isFinite(workJoules) && workJoules>0?workJoules/4184.0/GROSS_EFFICIENCY:0;}
}
