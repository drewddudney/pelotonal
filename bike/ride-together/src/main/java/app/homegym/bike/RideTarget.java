package app.homegym.bike;

import android.view.View;

/** The ride and action a button showed. A Watch command can change either before Android delivers the click. */
final class RideTarget {
    private final RideService service;
    private final String session,rider;
    private final boolean active,started;

    RideTarget(RideService ride){
        service=ride;session=ride.sessionId;rider=ride.rider;
        active=ride.engine.active;started=active || ride.engine.durationMs>0;
    }
    /** End Ride still means this ride if it was paused or resumed while the menu closed. */
    boolean sameRide(RideService ride){return service==ride && same(session,rider,ride.sessionId,ride.rider);}
    boolean matches(RideService ride){return sameRide(ride) && still(active,started,ride.engine.active,ride.engine.durationMs);}
    /** Another ride has another session, even one begun by the same person with the same name. */
    static boolean same(String session,String rider,String nowSession,String nowRider){return session.equals(nowSession) && rider.equals(nowRider);}
    /** Start, Pause and Resume mean what they said: a ride that hadn't begun, went, or was paused then still does. */
    static boolean still(boolean active,boolean started,boolean nowActive,long nowMs){return active==nowActive && started==(nowActive || nowMs>0);}
    /** The bar and the video controls reuse the same views. Cancel both a held press and an already posted click. */
    static void cancel(View button){
        button.cancelPendingInputEvents();
        button.setPressed(false);
    }
}
