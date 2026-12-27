package app.homegym;

import org.junit.Test;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import static org.junit.Assert.*;

public final class HeartMonitorTest {

    // ---------------------------------------------------------------- HeartMonitor.heartMeasurement

    @Test public void parsesEightBitBpm() {
        assertEquals(72,HeartMonitor.heartMeasurement(new byte[]{0x00,72}));
        assertEquals(30,HeartMonitor.heartMeasurement(new byte[]{0x00,30}));
        assertEquals(240,HeartMonitor.heartMeasurement(new byte[]{0x00,(byte)240}));
        // Extra fields (energy expended / RR intervals) after BPM byte are ignored.
        assertEquals(148,HeartMonitor.heartMeasurement(new byte[]{0x10,(byte)148,0x34,0x02}));
    }

    @Test public void parsesSixteenBitBpm() {
        assertEquals(165,HeartMonitor.heartMeasurement(new byte[]{0x01,(byte)165,0x00}));
        assertEquals(240,HeartMonitor.heartMeasurement(new byte[]{0x01,(byte)240,0x00}));
        // 256 (0x0100) is above 240 -> rejected.
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x01,0x00,0x01}));
    }

    @Test public void respectsSensorContactFlags() {
        // Bit 2 set (contact supported), bit 1 clear (no skin contact) -> 0.
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x04,88}));
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x05,(byte)130,0x00}));
        // Bit 2 set and bit 1 set (skin contact detected) -> valid BPM.
        assertEquals(88,HeartMonitor.heartMeasurement(new byte[]{0x06,88}));
        assertEquals(130,HeartMonitor.heartMeasurement(new byte[]{0x07,(byte)130,0x00}));
    }

    @Test public void rejectsNullTruncatedAndOutOfRangePackets() {
        assertEquals(0,HeartMonitor.heartMeasurement(null));
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[0]));
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x00}));
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x01,90})); // 16-bit needs 3 bytes
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x00,0}));
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x00,29}));
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x00,(byte)241}));
        assertEquals(0,HeartMonitor.heartMeasurement(new byte[]{0x00,(byte)255}));
    }

    // ---------------------------------------------------------------- HeartStraps persistence & routing

    private static final class FakeStore implements HeartStraps.Store {
        final Map<String,String> map=new HashMap<>();
        @Override public String get(String key){String v=map.get(key);return v==null?"":v;}
        @Override public void put(String key,String value){map.put(key,value);}
        @Override public void remove(String key){map.remove(key);}
    }

    private static final class FakeLink implements HeartStraps.Link {
        final HeartMonitor.Listener listener;
        String address="";
        int connects,stops;
        FakeLink(HeartMonitor.Listener listener){this.listener=listener;}
        @Override public void use(String address){this.address=address;connects++;}
        @Override public void stop(){if(!address.isEmpty())stops++;address="";}
        void emitHeart(int bpm){listener.heart(bpm);}
        void emitStatus(String text){listener.strapStatus(text);}
    }

    private static final class FakeClock implements HeartStraps.Clock {
        long elapsed=10_000,wall=1_700_000_000_000L;
        @Override public long elapsed(){return elapsed;}
        @Override public long wall(){return wall;}
    }

    // Made up; put together here so that nobody takes them for the addresses of real devices.
    private static final String ONE=address(1),TWO=address(2);
    private static String address(int n){StringBuilder s=new StringBuilder();for(int i=0;i<5;i++)s.append("02:");return s.append("0"+n).toString();}

    private static final class FakeWatches implements HeartStraps.Watches {
        int linked;
        final List<String> log=new ArrayList<>();
        @Override public int linked(){return linked;}
        @Override public void journal(String line){log.add(line);}
    }

    /** Alice and Bob with a strap each, a workout with a clock moved by hand. */
    private static final class Gym {
        final FakeStore store=new FakeStore();
        final List<FakeLink> links=new ArrayList<>();
        final FakeClock clock=new FakeClock();
        final FakeWatches watches=new FakeWatches();
        final List<String> delivered=new ArrayList<>();
        final HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock,watches);
        Gym() {
            straps.owner((lifter,wallMs,bpm)->delivered.add(lifter+":"+bpm));
            straps.remember("alice",ONE,"Polar H10");
            straps.remember("bob",TWO,"Garmin HRM");
            straps.open();
        }
        void lift(String... who){straps.setActiveLifters(who,new boolean[who.length]);}
        void run(long ms){for(long end=clock.elapsed+ms;clock.elapsed<end;){clock.elapsed+=100;straps.tick();}}
        /** Their watches send a heart rate every second meanwhile. */
        void beats(long ms,int... lifters){for(long end=clock.elapsed+ms;clock.elapsed<end;){for(int l:lifters)straps.watchHeart(l,clock.elapsed);run(1000);}}
        FakeLink of(String address){for(FakeLink l:links)if(l.address.equals(address))return l;return null;}
        /** Addresses that are called or linked. */
        String called(){return (of(ONE)==null?"":"A")+(of(TWO)==null?"":"B");}
    }

    @Test public void remembersAndForgetsPerMember() {
        FakeStore store=new FakeStore();
        List<FakeLink> links=new ArrayList<>();
        FakeClock clock=new FakeClock();
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock,new FakeWatches());

        assertNull(straps.saved("alice"));
        straps.remember("alice",ONE,"Polar H10");
        straps.remember("bob",TWO,"");

        HeartStraps.Saved a=straps.saved("alice");
        HeartStraps.Saved b=straps.saved("bob");
        assertNotNull(a);
        assertEquals(ONE,a.address);
        assertEquals("Polar H10",a.name);
        assertNotNull(b);
        assertEquals(TWO,b.address);
        assertEquals("Heart rate strap",b.name);

        straps.forget("alice");
        assertNull(straps.saved("alice"));
        assertNotNull(straps.saved("bob"));
    }

    @Test public void routesPartnerStrapsAndPreservesConnections() {
        FakeStore store=new FakeStore();
        List<FakeLink> links=new ArrayList<>();
        FakeClock clock=new FakeClock();
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock,new FakeWatches());
        List<String> delivered=new ArrayList<>();
        straps.owner((lifter,wallMs,bpm)->delivered.add(lifter+":"+bpm));

        straps.remember("alice",ONE,"Polar H10");
        straps.remember("bob",TWO,"Garmin HRM");
        straps.open();
        straps.look("alice");

        // On her strap page Alice's strap connects to be tried, but it does not emit workout heart beats.
        assertEquals(ONE,links.get(0).address);
        assertEquals("",links.get(1).address);
        links.get(0).emitHeart(74);
        assertTrue(delivered.isEmpty());
        assertEquals(74,straps.status("alice").bpm);
        assertEquals(1,straps.connected());

        // Start a 2-person partner workout: Alice stays connected without reconnect, Bob connects on slot 1.
        straps.setActiveLifters(new String[]{"alice","bob"},new boolean[]{false,false});
        straps.look("");
        assertEquals(1,links.get(0).connects);
        assertEquals(ONE,links.get(0).address);
        assertEquals(TWO,links.get(1).address);

        clock.elapsed+=1000;
        links.get(0).emitHeart(132);
        links.get(1).emitHeart(149);
        assertEquals(2,delivered.size());
        assertEquals("0:132",delivered.get(0));
        assertEquals("1:149",delivered.get(1));
        assertEquals(2,straps.connected());

        // Close disconnects both straps cleanly.
        straps.close();
        assertEquals("",links.get(0).address);
        assertEquals("",links.get(1).address);
        assertEquals(0,straps.connected());
    }

    @Test public void watchPriorityDefersToFreshAppleWatchThenFallsBackToStrap() {
        FakeStore store=new FakeStore();
        List<FakeLink> links=new ArrayList<>();
        FakeClock clock=new FakeClock();
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock,new FakeWatches());
        List<String> delivered=new ArrayList<>();
        straps.owner((lifter,wallMs,bpm)->delivered.add(lifter+":"+bpm));

        straps.remember("alice",ONE,"Polar H10");
        straps.remember("bob",TWO,"Wahoo TICKR");
        straps.open();
        straps.setActiveLifters(new String[]{"alice","bob"},new boolean[]{false,false});

        // Alice's Apple Watch reports at t=10_000 -> Alice's strap is suppressed within PULSE_MS, Bob's still delivers.
        straps.watchHeart(0,clock.elapsed);
        clock.elapsed+=2000;
        links.get(0).emitHeart(128);
        links.get(1).emitHeart(141);
        assertEquals(1,delivered.size());
        assertEquals("1:141",delivered.get(0));

        // Once PULSE_MS (5000ms) has elapsed since the last watch beat, Alice's strap resumes feeding LiftFlow.
        clock.elapsed+=LiftFlow.PULSE_MS;
        links.get(0).emitHeart(135);
        assertEquals(2,delivered.size());
        assertEquals("0:135",delivered.get(1));
    }

    @Test public void deduplicatesSameAddressAcrossPartners() {
        FakeStore store=new FakeStore();
        List<FakeLink> links=new ArrayList<>();
        FakeClock clock=new FakeClock();
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock,new FakeWatches());

        straps.remember("alice",ONE,"Shared Strap");
        straps.remember("bob",ONE,"Shared Strap");
        straps.open();
        straps.setActiveLifters(new String[]{"alice","bob"},new boolean[]{false,false});

        assertEquals(ONE,links.get(0).address);
        assertEquals("",links.get(1).address);
    }

    // ---------------------------------------------------------------- when a strap may be linked

    @Test public void aStrapIsLinkedOnlyInItsOwnersWorkoutOrOnItsPage() {
        Gym g=new Gym();
        assertEquals("nobody works out","",g.called());
        g.run(60000);
        assertEquals("","",g.called());
        g.straps.look("alice");assertEquals("A",g.called());
        g.straps.look("");assertEquals("",g.called());
        g.lift("bob");assertEquals("only who lifts","B",g.called());
        int connects=g.of(TWO).connects;
        g.straps.look("alice");assertEquals("AB",g.called());
        g.straps.look("");assertEquals("B",g.called());
        assertEquals("undisturbed by it",connects,g.of(TWO).connects);
        g.straps.show(null);assertEquals("the workout is over","",g.called());
    }

    @Test public void aStrapGivesItsLinkBackWhileTheWatchMeasures() {
        Gym g=new Gym();
        g.lift("alice","bob");
        assertEquals("nobody's watch was ever here: at once","AB",g.called());
        g.of(ONE).emitHeart(120);g.of(TWO).emitHeart(110);
        assertEquals(2,HeartStraps.links());
        g.beats(5000,0);
        assertEquals("B",g.called());
        assertEquals(1,HeartStraps.links());
        assertEquals("Your watch is measuring",g.straps.status("alice").status);
        g.beats(60000,0);
        assertEquals("B",g.called());
        g.run(13000);assertEquals("a short silence is nothing","B",g.called());
        g.run(3000);assertEquals("the watch is gone","AB",g.called());
        g.of(ONE).emitHeart(131);
        assertEquals("0:131",g.delivered.get(g.delivered.size()-1));
        g.beats(3000,0);assertEquals("and back","B",g.called());
        g.straps.close();
        assertEquals(0,HeartStraps.links());
    }

    @Test public void aKnownWatchGetsTheFirstSecondsToItself() {
        Gym g=new Gym();
        g.lift("alice","bob");g.beats(3000,0);g.straps.show(null);
        g.run(1000);
        g.lift("alice","bob");
        assertEquals("Alice's watch was here before, Bob has none","B",g.called());
        assertEquals("Waiting for your watch first",g.straps.status("alice").status);
        g.run(18000);assertEquals("B",g.called());
        g.run(3000);assertEquals("it does not come","AB",g.called());
        g.straps.show(null);
        g.lift("alice");g.run(5000);
        g.lift("alice","bob");g.run(16000);
        assertEquals("a partner who joins does not start her wait again","AB",g.called());
    }

    @Test public void strapsAndWatchesNeverNeedMoreThanThreeLinks() {
        Gym g=new Gym();
        g.watches.linked=2;                        // two watches here, both silent
        g.lift("alice","bob");
        assertEquals("A",g.called());
        assertEquals("No free Bluetooth link",g.straps.status("bob").status);
        g.watches.linked=3;g.run(1100);
        assertEquals("",g.called());
        g.watches.linked=1;g.run(1100);
        assertEquals("AB",g.called());
    }

    @Test public void bluetoothOffAndOnCallsTheStrapAgain() {
        Gym g=new Gym();
        g.lift("alice");
        g.of(ONE).emitHeart(120);
        assertEquals(1,HeartStraps.links());
        g.straps.radio(false);
        assertEquals("",g.links.get(0).address);
        assertEquals(0,HeartStraps.links());
        assertEquals("Bluetooth is off",g.straps.status("alice").status);
        int before=g.links.get(0).connects;
        g.straps.radio(true);
        assertEquals(before+1,g.links.get(0).connects);
        assertEquals("A",g.called());
        g.of(ONE).emitHeart(125);
        assertTrue(g.straps.status("alice").connected);
        g.straps.show(null);
        g.straps.radio(false);g.straps.radio(true);
        assertEquals("not without a workout","",g.called());
    }

    @Test public void aStrapNobodyWearsLeavesTheAirToAMissingWatch() {
        Gym g=new Gym();
        g.lift("alice","bob");g.beats(3000,0);g.straps.show(null);
        g.lift("alice","bob");
        g.of(TWO).emitHeart(115);                  // Bob wears his, Alice's lies in the drawer and her watch is not here
        g.run(22000);assertEquals("AB",g.called());
        int called=0;
        for(int i=0;i<300;i++){g.run(1000);if(g.of(ONE)!=null)called++;assertNotNull("Bob's stays",g.of(TWO));}
        assertTrue("called "+called+" of 300 s",called>120 && called<200);
        // Worn at last: linked, and no pause any more.
        while(g.of(ONE)==null)g.run(1000);
        g.of(ONE).emitHeart(99);
        FakeLink hers=g.of(ONE);int connects=hers.connects;
        g.run(300000);
        assertEquals(connects,hers.connects);assertEquals("AB",g.called());
    }

    @Test public void withoutAWatchTheStrapIsCalledAllTheTime() {
        Gym g=new Gym();
        g.lift("alice");
        g.run(600000);
        assertEquals("A",g.called());
        assertEquals(1,g.of(ONE).connects);
    }

    @Test public void theWatchLinkKnowsWhichLinksAreStraps() {
        Gym g=new Gym();
        g.lift("alice","bob");
        assertTrue(HeartStraps.owns(ONE));
        assertTrue(HeartStraps.owns(TWO));
        assertFalse(HeartStraps.owns(address(3)));
        g.straps.show(null);
        assertTrue("its end is told later",HeartStraps.owns(ONE));
    }
}
