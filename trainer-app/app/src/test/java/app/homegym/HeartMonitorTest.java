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

    @Test public void remembersAndForgetsPerMember() {
        FakeStore store=new FakeStore();
        List<FakeLink> links=new ArrayList<>();
        FakeClock clock=new FakeClock();
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock);

        assertNull(straps.saved("alice"));
        straps.remember("alice","AA:BB:CC:DD:EE:01","Polar H10");
        straps.remember("bob","AA:BB:CC:DD:EE:02","");

        HeartStraps.Saved a=straps.saved("alice");
        HeartStraps.Saved b=straps.saved("bob");
        assertNotNull(a);
        assertEquals("AA:BB:CC:DD:EE:01",a.address);
        assertEquals("Polar H10",a.name);
        assertNotNull(b);
        assertEquals("AA:BB:CC:DD:EE:02",b.address);
        assertEquals("Heart rate strap",b.name);

        straps.forget("alice");
        assertNull(straps.saved("alice"));
        assertNotNull(straps.saved("bob"));
    }

    @Test public void routesPartnerStrapsAndPreservesConnections() {
        FakeStore store=new FakeStore();
        List<FakeLink> links=new ArrayList<>();
        FakeClock clock=new FakeClock();
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock);
        List<String> delivered=new ArrayList<>();
        straps.owner((lifter,wallMs,bpm)->delivered.add(lifter+":"+bpm));

        straps.remember("alice","AA:BB:CC:DD:EE:01","Polar H10");
        straps.remember("bob","AA:BB:CC:DD:EE:02","Garmin HRM");
        straps.open();
        straps.person("alice");

        // Outside a workout, Alice's strap connects for status preview but does not emit workout heart beats.
        assertEquals("AA:BB:CC:DD:EE:01",links.get(0).address);
        assertEquals("",links.get(1).address);
        links.get(0).emitHeart(74);
        assertTrue(delivered.isEmpty());
        assertEquals(74,straps.status("alice").bpm);
        assertEquals(1,straps.connected());

        // Start a 2-person partner workout: Alice stays connected without reconnect, Bob connects on slot 1.
        straps.setActiveLifters(new String[]{"alice","bob"},new boolean[]{false,false});
        assertEquals(1,links.get(0).connects);
        assertEquals("AA:BB:CC:DD:EE:01",links.get(0).address);
        assertEquals("AA:BB:CC:DD:EE:02",links.get(1).address);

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
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock);
        List<String> delivered=new ArrayList<>();
        straps.owner((lifter,wallMs,bpm)->delivered.add(lifter+":"+bpm));

        straps.remember("alice","AA:BB:CC:DD:EE:01","Polar H10");
        straps.remember("bob","AA:BB:CC:DD:EE:02","Wahoo TICKR");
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
        HeartStraps straps=new HeartStraps(store,l->{FakeLink f=new FakeLink(l);links.add(f);return f;},clock);

        straps.remember("alice","AA:BB:CC:DD:EE:01","Shared Strap");
        straps.remember("bob","AA:BB:CC:DD:EE:01","Shared Strap");
        straps.open();
        straps.setActiveLifters(new String[]{"alice","bob"},new boolean[]{false,false});

        assertEquals("AA:BB:CC:DD:EE:01",links.get(0).address);
        assertEquals("",links.get(1).address);
    }
}
