package app.homegym.bike;
import org.junit.Test;import static org.junit.Assert.*;
public class BikeHardwareTest {
 static BikeHardware.Frame frame(String time,int state,int calibration,int errors,int health,boolean nativeAuto){return new BikeHardware.Frame(80,18000,40,40,time,5,calibration,state,health,errors,nativeAuto,false,true);}
 static BikeHardware.Frame normal(int sub){return frame("26:10:16:10:0:0:"+sub,0,0,0,0,false);}
 @Test public void firstReadDoesNotProveTheBoardIsLive(){BikeHardware.Tracker t=new BikeHardware.Tracker();assertFalse(t.observe(normal(1),1000,1).fresh(1000));assertTrue(t.observe(normal(2),1300,1).fresh(1300));}
 @Test public void successfulPollingCannotFreshenACachedPacket(){BikeHardware.Tracker t=new BikeHardware.Tracker();t.observe(normal(1),0,1);t.observe(normal(2),300,1);BikeHardware.Snapshot s=null;for(long now=600;now<=3000;now+=300)s=t.observe(normal(2),now,1);assertNotNull(s);assertFalse(s.fresh(3000));assertEquals(300,s.at);}
 @Test public void backwardsPacketCannotExtendTheFreshnessDeadline(){BikeHardware.Tracker t=new BikeHardware.Tracker();t.observe(normal(10),1000,1);t.observe(normal(11),1300,1);assertFalse(t.observe(normal(9),1400,1).fresh(1400));assertFalse(t.observe(normal(11),1500,1).fresh(1500));assertTrue(t.observe(normal(12),1600,1).fresh(1600));}
 @Test public void resetRequiresASecondNewPacket(){BikeHardware.Tracker t=new BikeHardware.Tracker();t.observe(normal(1),0,1);t.observe(normal(2),300,1);t.reset();assertFalse(t.observe(normal(3),600,2).fresh(600));assertTrue(t.observe(normal(4),900,2).fresh(900));}
 @Test public void faultAndCalibrationStatesAreUnavailableForAuto(){for(int state:new int[]{-1,1,2,3,4,5,6,7,255,999})assertFalse("state="+state,frame("26:10:16:10:0:0:1",state,0,0,0,false).problem().isEmpty());assertFalse(frame("26:10:16:10:0:0:1",0,2,0,0,false).problem().isEmpty());}
 @Test public void activeFaultMapAndHealthFailureWinEvenInNormalOperationState(){assertFalse(frame("26:10:16:10:0:0:1",0,0,1,0,false).problem().isEmpty());assertFalse(frame("26:10:16:10:0:0:1",0,0,0,4,false).problem().isEmpty());assertTrue(frame("26:10:16:10:0:0:1",0,0,0,3,false).problem().isEmpty());}
 @Test public void competingFirmwareControllerCannotBeOverridden(){assertEquals("Peloton Auto Follow is active",frame("26:10:16:10:0:0:1",0,0,0,0,true).problem());}
 @Test public void malformedAndInvalidTimesCannotMasqueradeAsPacketProgress(){for(String value:new String[]{"","26:13:1:0:0:0:1","26:2:30:0:0:0:1","26:10:1:24:0:0:1","26:10:1:0:0:0:-1","26:10:1:0:0:0:65536","nan","26:10:1:0:0:0:1:2"})assertEquals(value,-1,BikeHardware.stamp(value));}
 @Test public void packetTimesAreComparisonKeysNotTheWorkoutClock(){BikeHardware.Tracker t=new BikeHardware.Tracker();t.observe(normal(1),1000,1);BikeHardware.Snapshot s=t.observe(normal(2),1300,1);assertTrue(s.fresh(3799));assertFalse(s.fresh(3800));assertFalse(s.fresh(1299));}
}
