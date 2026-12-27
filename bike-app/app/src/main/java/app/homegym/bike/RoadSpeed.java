package app.homegym.bike;

/**
 * How fast the measured power would move a bicycle on a flat road without wind. The Bike+ has no wheel to measure, so speed and
 * distance are worked out, not read.
 *
 * At a steady speed the rider's power goes into two things: pushing air aside, which grows with the cube of the speed, and
 * rolling the tires, which grows with the speed itself:
 *
 *     power = AIR/2 · DRAG_AREA · v³ + ROLLING · MASS · GRAVITY · v
 *
 * The right side only ever grows, so each power has one speed. The numbers are textbook values for an ordinary rider.
 */
final class RoadSpeed {
    private RoadSpeed(){}
    /** Density of air at sea level and 15 °C, kg/m³. */
    static final double AIR=1.225;
    /** Drag coefficient times frontal area of a rider with the hands on the hoods, m². */
    static final double DRAG_AREA=0.32;
    /** Rolling resistance of road tires on asphalt. */
    static final double ROLLING=0.004;
    /** Rider and bicycle, kg. */
    static final double MASS=85;
    /** m/s². */
    static final double GRAVITY=9.81;
    /** The speed at the highest power reading the app accepts. */
    static final double FASTEST=metersPerSecond(2500);
    private static final double MPH=3600/RideEngine.METERS_PER_MILE;

    /** Watts needed to hold a speed in m/s. */
    static double power(double speed){return AIR/2*DRAG_AREA*speed*speed*speed+ROLLING*MASS*GRAVITY*speed;}

    /** The speed that takes this much power, m/s. Nothing, or an impossible reading, is standing still. */
    static double metersPerSecond(double watts){
        if(!Double.isFinite(watts) || watts<=0)return 0;
        double air=AIR/2*DRAG_AREA,rolling=ROLLING*MASS*GRAVITY;
        // Newton's method from the speed air drag alone would allow. That is never too slow, so every step only comes down.
        double v=Math.cbrt(watts/air);
        for(int i=0;i<50;i++){
            double next=v-(power(v)-watts)/(3*air*v*v+rolling);
            if(v-next<1e-9)return next;
            v=next;
        }
        return v;
    }
    static double mph(double watts){return metersPerSecond(watts)*MPH;}
}
