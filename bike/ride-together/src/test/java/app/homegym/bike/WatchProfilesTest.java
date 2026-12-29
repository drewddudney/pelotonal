package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** Separate profiles on the watch link: only the bike's rider's own watch drives the ride, the music and the heart rate. */
public class WatchProfilesTest {
    private static final int ALEX=0,SAM=1;

    @Test public void downloadedAndLegacyRidesUseTheClassModeOnTheWatch(){
        assertEquals(1,BlePackets.rideMode("class",false));
        assertEquals(1,BlePackets.rideMode("well",false));
        assertEquals(1,BlePackets.rideMode("free",true));
        assertEquals(0,BlePackets.rideMode("free",false));
    }

    @Test public void commandsNameTheirWearer(){
        assertArrayEquals(new int[]{BlePackets.CMD_END_SAVE,SAM},BlePackets.watchCommand(new byte[]{3,3,1}));
        assertArrayEquals(new int[]{BlePackets.CMD_PAUSE,ALEX},BlePackets.watchCommand(new byte[]{3,1,0}));
        assertArrayEquals(new int[]{BlePackets.CMD_MUSIC_NEXT,ALEX},BlePackets.watchCommand(new byte[]{3,11,0}));
        assertArrayEquals(new int[]{BlePackets.CMD_END_DISCARD,SAM},BlePackets.watchCommand(new byte[]{3,4,1}));
        assertTrue(BlePackets.knownCommand(BlePackets.CMD_END_DISCARD));
    }
    @Test public void olderWatchesDontSayWhoseTheyAre(){
        assertArrayEquals(new int[]{BlePackets.CMD_END_SAVE,-1},BlePackets.watchCommand(new byte[]{3,3}));
    }
    @Test public void malformedCommandsAreRefused(){
        assertNull(BlePackets.watchCommand(null));
        assertNull(BlePackets.watchCommand(new byte[]{}));
        assertNull(BlePackets.watchCommand(new byte[]{3}));
        assertNull(BlePackets.watchCommand(new byte[]{2,3,0}));
        assertNull(BlePackets.watchCommand(new byte[]{3,3,2}));
        assertNull(BlePackets.watchCommand(new byte[]{3,3,(byte)0xff}));
        assertNull(BlePackets.watchCommand(new byte[]{3,3,0,0}));
    }
    @Test public void theWatchSendsItsWearersMaxHeartRate(){
        assertArrayEquals(new int[]{ALEX,186},BlePackets.watchProfile(new byte[]{4,0,(byte)186}));
        assertArrayEquals(new int[]{SAM,120},BlePackets.watchProfile(new byte[]{4,1,120}));
        assertArrayEquals(new int[]{SAM,230},BlePackets.watchProfile(new byte[]{4,1,(byte)230}));
        assertNull(BlePackets.watchProfile(null));
        assertNull("not a profile packet",BlePackets.watchProfile(new byte[]{1,0,(byte)186}));
        assertNull("no wearer",BlePackets.watchProfile(new byte[]{4,2,(byte)186}));
        assertNull("implausible max",BlePackets.watchProfile(new byte[]{4,0,119}));
        assertNull(BlePackets.watchProfile(new byte[]{4,0,(byte)231}));
        assertNull(BlePackets.watchProfile(new byte[]{4,0,(byte)186,0}));
    }
    @Test public void onlyTheRidersOwnWatchCounts(){
        assertTrue(BlePackets.watchBelongsToRider(ALEX,ALEX));
        assertTrue(BlePackets.watchBelongsToRider(SAM,SAM));
        assertFalse("Sam's watch can't end Alex's ride",BlePackets.watchBelongsToRider(SAM,ALEX));
        assertFalse(BlePackets.watchBelongsToRider(ALEX,SAM));
        assertFalse("a watch that doesn't say whose it is stays out",BlePackets.watchBelongsToRider(-1,ALEX));
        assertFalse(BlePackets.watchBelongsToRider(-1,SAM));
    }
}
