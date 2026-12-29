package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class RideMenuTest {
    private static final long VERSION=AutoResistance.CHECKED_VERSION,LATER=600000; // ten minutes into the ride
    private static AutoResistance policy(String profile){AutoResistance p=new AutoResistance();p.profile=profile;p.hold=38;p.work=48;p.ceiling=65;assertTrue(p.enable());return p;}
    private static void step(AutoResistance p,long now,int resistance,int encoder){
        BikeHardware.Frame f=new BikeHardware.Frame(80,18000,resistance,resistance,"26:10:16:10:0:0:1",encoder,0,0,0,0,false,false,true);
        p.step(now,VERSION,true,LATER,new BikeHardware.Snapshot(f,now,1,true),true);
    }

    /** The name beside it says Auto already: never "Auto resistance: Auto · 38", and never "Manual" where it says who turns the knob. */
    @Test public void autoIsSaidOnce(){
        AutoResistance off=new AutoResistance(),on=policy("hold");step(on,1000,38,5);
        AutoResistance coach=policy("class");coach.request(40,45,"instructor",900);step(coach,1000,42,5);
        AutoResistance waits=policy("class"),knob=policy("hold");step(knob,1000,38,5);step(knob,1500,43,6);
        AutoResistance stopped=policy("hold");stopped.fault(AutoWords.AWAY);
        assertEquals("Off",said(off));assertEquals("On · 38",said(on));assertEquals("On · 40–45",said(coach));assertEquals("On · waiting",said(waits));
        assertEquals("Knob",said(knob));assertEquals("Stopped",said(stopped));
        for(AutoResistance p:new AutoResistance[]{off,on,coach,waits,knob,stopped})assertFalse(said(p),said(p).contains("Auto") || said(p).contains("Manual"));
    }
    private static String said(AutoResistance p){return RideMenu.auto(p,p.goal(LATER));}
}
