package app.homegym.bike;

import java.util.function.BooleanSupplier;
import java.util.function.ObjLongConsumer;

/**
 * What a finger on the resistance controls means, while Auto comes and goes by itself (a turn of the knob, a fault, the knob back in
 * its range). Nothing here speaks to the ride: the controls ask, and act on the answer. Pure Java, so every way a tap, a choice or a
 * held button can end is tested.
 */
final class Touch {
    private Touch(){}

    /**
     * A button that says whether Auto is on. A tap counts for what the button said when the finger set off, not for what Auto has
     * become since, however long the finger rests: a tap on "Manual" never starts Auto because the knob was turned a moment before.
     */
    static final class Toggle {
        /** What the button said: Auto is on, or off; or it said off, and the Auto the tap was for is on already. */
        enum Said {ON, OFF, DONE}
        /** For so long after Auto took over, a tap was still for the button that said "off". */
        static final long TAKEN_MS=400;
        private final long letGoMs;private boolean on,known,finger,meant;private long since,ago;
        private BooleanSupplier mayStart;
        private int press;
        /** {@code letGoMs}: for so long after Auto let go, a tap still means what the button said before. */
        Toggle(long letGoMs){this.letGoMs=letGoMs;}
        /** The button says from now on that Auto is on, or off. */
        void shows(boolean auto,long now){if(known && auto==on)return;if(known)since=now;else since=now-letGoMs-TAKEN_MS;on=auto;known=true;}
        /** The same when the finger did it on another button: this one means at once what it says. */
        void told(boolean auto,long now){known=false;shows(auto,now);}
        /** A finger comes down on the button: the tap it may become is for what the button says now. */
        void down(long now){down(now,null);}
        void down(long now,BooleanSupplier mayStart){
            press++;this.mayStart=mayStart;finger=true;meant=on;ago=now-since;
        }
        /** The finger is gone, and its tap has been heard, if it was one. */
        void up(){finger=false;mayStart=null;}
        /** Android posts the click first. Its cleanup must leave a newer press alone. */
        Runnable afterClick(){int mine=press;return ()->{if(press==mine)up();};}
        /** What a tap was for. {@code enabled}: whether Auto is really on; the button may be behind by a moment. */
        Said tap(boolean enabled,long now){
            if(!finger){meant=on;ago=now-since;} // without a finger, as a screen reader taps
            BooleanSupplier check=mayStart;up();
            if(meant)return ago>=TAKEN_MS || !enabled?Said.ON:Said.DONE;
            // Every further tap starts the moment again: somebody who taps and taps to get Auto off doesn't switch it back on.
            if(ago<letGoMs){since=now;return Said.ON;}
            return enabled || (check!=null && !check.getAsBoolean())?Said.DONE:Said.OFF;
        }
    }

    /**
     * The Auto a level was chosen for: one ride, one rider, one program and its levels, and on. A choice waits until the finger
     * rests; when any of these has changed by then, it was for something that's over.
     */
    static final class Mark {
        private final AutoResistance policy;
        private final long revision;
        private final String ride,rider,program;private final int hold,work,ceiling;
        Mark(AutoResistance p,String ride,String rider){
            policy=p;revision=p.controlRevision();this.ride=ride;this.rider=rider;
            program=p.profile;hold=p.hold;work=p.work;ceiling=p.ceiling;
        }
        /** Manual and a fresh start can leave every displayed value the same. */
        boolean matches(AutoResistance p,String ride,String rider){
            return p==policy && revision==p.controlRevision() && this.ride.equals(ride) && this.rider.equals(rider)
                && program.equals(p.profile) && hold==p.hold && work==p.work && ceiling==p.ceiling;
        }
        boolean still(AutoResistance p,String ride,String rider){
            return p.enabled && AutoWords.chosen(p) && matches(p,ride,rider);
        }
    }

    /** A level being chosen with − and +, not yet sent. */
    static final class Choice {
        private Mark mark;private int level;private boolean push;
        /** Where Auto is heading, what was just chosen included; a choice that's for something else by now is forgotten here. */
        int goal(AutoResistance p,String ride,String rider,long rideMs){
            if(mark!=null && !mark.still(p,ride,rider))mark=null;
            return mark==null?p.goal(rideMs):level;
        }
        /** True when there's something new to send. */
        boolean by(int points,AutoResistance p,String ride,String rider,long rideMs){
            if(!p.enabled || !AutoWords.chosen(p))return false;
            int from=goal(p,ride,rider,rideMs),to=Math.max(0,Math.min(p.ceiling,from+points));if(to==from)return false;
            // Which half of the intervals it belongs to is settled by the first tap: the row of taps may go past the change.
            if(mark==null){mark=new Mark(p,ride,rider);push=p.pushing(rideMs);}
            level=to;return true;
        }
        /** The page it was chosen on is gone. */
        void drop(){mark=null;}
        /** The levels for the ride as {hold, push}, once; null when there's nothing to send any more. */
        int[] take(AutoResistance p,String ride,String rider){
            boolean good=mark!=null && mark.still(p,ride,rider);mark=null;
            return good?new int[]{push?p.hold:level,push?level:p.work}:null;
        }
    }

    /**
     * A button that goes on while a finger rests on it. {@code rests} is asked before every step but the first, so it ends with the
     * finger, and also when the button has nothing more to give, is hidden or has left the screen: then nobody hears the finger lift.
     */
    static final class Held {
        static final long EVERY_MS=110;
        private final Runnable step;private final BooleanSupplier rests;private final ObjLongConsumer<Runnable> later;private int run;
        Held(Runnable step,BooleanSupplier rests,ObjLongConsumer<Runnable> later){this.step=step;this.rests=rests;this.later=later;}
        void begin(){int mine=++run;step.run();next(mine);}
        void end(){run++;}
        private void next(int mine){later.accept(()->{if(mine!=run || !rests.getAsBoolean())return;step.run();next(mine);},EVERY_MS);}
    }
}
