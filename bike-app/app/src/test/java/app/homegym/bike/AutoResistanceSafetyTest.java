package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class AutoResistanceSafetyTest {
 static BikeHardware.Snapshot data(long now,int target,int encoder){return data(now,target,encoder,0,0,0,1);}
 static BikeHardware.Snapshot data(long now,int target,int encoder,int state,int calibration,int errors,long epoch){BikeHardware.Frame f=new BikeHardware.Frame(80,18000,target,target,"30:1:1:10:0:0:1",encoder,calibration,state,0,errors,false,false,true);return new BikeHardware.Snapshot(f,now,epoch,true);}
 static AutoResistance policy(){AutoResistance p=new AutoResistance();p.hold=60;assertTrue(p.enable());return p;}
 static int tick(AutoResistance p,long now,BikeHardware.Snapshot s){return p.step(now,3002001,true,120000+now,s);}
 static int pending(AutoResistance p){assertEquals(-1,tick(p,1000,data(1000,40,5)));int command=tick(p,2500,data(2500,40,5));assertEquals(42,command);p.commandSent(command,2500);return command;}
 @Test public void regressionOnePointKnobReductionWinsOverAuto(){AutoResistance p=policy();pending(p);assertEquals(-1,tick(p,3000,data(3000,41,347)));assertFalse(p.enabled);assertEquals("manual_override",p.mode);}
 @Test public void encoderMovementWinsBeforeTheResistanceTargetChanges(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));assertEquals(-1,tick(p,2500,data(2500,40,359)));assertFalse(p.enabled);}
 @Test public void encoderWinsEvenIfTargetMatchesOurPendingCommand(){AutoResistance p=policy();pending(p);assertEquals(-1,tick(p,2800,data(2800,42,6)));assertFalse(p.enabled);assertEquals("manual_override",p.mode);}
 @Test public void onePointUnexplainedTargetChangeAlsoLatchesManual(){AutoResistance p=policy();pending(p);assertEquals(-1,tick(p,2800,data(2800,41,5)));assertEquals("manual_override",p.mode);}
 @Test public void ownDelayedReadbackDoesNotLookLikeKnobMovement(){AutoResistance p=policy();pending(p);assertEquals(-1,tick(p,2800,data(2800,40,5)));assertTrue(p.enabled);assertEquals("waiting_ack",p.mode);assertEquals(-1,tick(p,2900,data(2900,42,5)));assertTrue(p.enabled);assertEquals(43,tick(p,3000,data(3000,42,5)));}
 @Test public void noFurtherCommandIsIssuedWithoutAcknowledgement(){AutoResistance p=policy();pending(p);for(long now=2600;now<4000;now+=100)assertEquals(-1,tick(p,now,data(now,40,5)));assertEquals(-1,tick(p,4000,data(4000,40,5)));assertFalse(p.enabled);assertTrue(p.why.contains("not confirmed"));}
 @Test public void onlyExplicitEnableCanResumeAfterTheKnob(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));tick(p,2000,data(2000,41,6));assertTrue(p.enable());assertEquals(-1,tick(p,3000,data(3000,41,6)));assertTrue(p.enabled);}
 @Test public void knobMovementWhilePausedRemainsManualOnResume(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));assertEquals(-1,p.step(2000,3002001,false,122000,data(2000,41,6)));assertEquals(-1,tick(p,4000,data(4000,41,6)));assertFalse(p.enabled);}
 @Test public void faultsAndUnknownReadinessStopAutoUntilExplicitlyEnabled(){for(int state:new int[]{1,2,3,4,5,6,7,255}){AutoResistance p=policy();tick(p,1000,data(1000,40,5));assertEquals(-1,tick(p,2000,data(2000,40,5,state,0,0,1)));assertFalse(p.enabled);assertEquals(-1,tick(p,3000,data(3000,40,5)));assertTrue(p.locked());}}
 @Test public void stalePacketsStopAutoEvenIfRpcIsResponsive(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));assertEquals(-1,tick(p,4000,data(1000,40,5)));assertFalse(p.enabled);}
 @Test public void connectionEpochChangesCannotSilentlyRearmAuto(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));assertEquals(-1,tick(p,2000,data(2000,40,5,0,0,0,2)));assertFalse(p.enabled);}
 @Test public void pauseAndFirmwareMismatchNeverIssueCommands(){AutoResistance p=policy();assertEquals(-1,p.step(1000,3002001,false,121000,data(1000,40,5)));assertEquals(-1,p.step(2000,3002002,true,122000,data(2000,40,5)));assertFalse(p.enabled);}
 @Test public void successfulSubmissionIsStillNotAnAcknowledgement(){AutoResistance p=policy();pending(p);assertEquals(-1,tick(p,3000,data(3000,40,5)));assertEquals("waiting_ack",p.mode);p.commandFailed();assertFalse(p.enabled);}
 @Test public void manualButtonRequiresAnExplicitAutoTapButNotANewRide(){AutoResistance p=policy();p.manual();assertEquals(-1,tick(p,3000,data(3000,40,8)));assertFalse(p.enabled);assertTrue(p.enable());assertFalse(p.manualForRide);}
 @Test public void rateAndCeilingHoldAcrossDelayedTimerTicks(){AutoResistance p=policy();p.ceiling=48;int actual=40;long last=-1;for(long now=1000;now<=20000;now+=125){int next=tick(p,now,data(now,actual,5));if(next>=0){assertTrue(next<=48);assertTrue(next-actual<=2);if(last>=0)assertTrue(next-actual<=(now-last)/500);p.commandSent(next,now);actual=next;last=now;}}assertEquals(48,actual);}
 @Test public void aQuickKnobTurnAndReturnSurvivesADroppedUiCallback(){AutoResistance p=policy();BikeHardware.Tracker tracker=new BikeHardware.Tracker();tracker.observe(BikeHardwareTest.normal(1),1000,1);tick(p,1300,tracker.observe(BikeHardwareTest.normal(2),1300,1));tracker.observe(new BikeHardware.Frame(80,18000,40,40,"30:1:1:10:0:0:3",359,0,0,0,0,false,false,true),1450,1);BikeHardware.Snapshot back=tracker.observe(BikeHardwareTest.normal(4),1600,1);assertEquals(5,back.frame.encoder);assertEquals(-1,tick(p,1600,back));assertFalse(p.enabled);assertEquals("manual_override",p.mode);}
 @Test public void aBriefFaultCannotBeHiddenByALaterHealthyCallback(){AutoResistance p=policy();BikeHardware.Tracker tracker=new BikeHardware.Tracker();tracker.observe(BikeHardwareTest.normal(1),1000,1);tick(p,1300,tracker.observe(BikeHardwareTest.normal(2),1300,1));tracker.observe(BikeHardwareTest.frame("30:1:1:10:0:0:3",4,0,1,0,false),1450,1);BikeHardware.Snapshot healthy=tracker.observe(BikeHardwareTest.normal(4),1600,1);assertEquals("",healthy.problem(1600));assertEquals(-1,tick(p,1600,healthy));assertFalse(p.enabled);assertEquals("fault",p.mode);}

 @Test public void warmupCannotRaiseResistance(){AutoResistance p=policy();assertEquals(-1,p.step(1000,3002001,true,1000,data(1000,40,5)));assertEquals(-1,p.step(4000,3002001,true,119999,data(4000,40,5)));assertTrue(p.enabled);}
 @Test public void stoppingCadencePreventsAnotherIncrease(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));BikeHardware.Frame stopped=new BikeHardware.Frame(0,0,40,40,"30:1:1:10:0:0:1",5,0,0,0,0,false,false,true);assertEquals(-1,tick(p,3000,new BikeHardware.Snapshot(stopped,3000,1,true)));assertTrue(p.enabled);}
 @Test public void aRiderLimitBelowTheCurrentTargetDoesNotCauseAnAutomaticJump(){AutoResistance p=policy();p.ceiling=35;assertEquals(-1,tick(p,1000,data(1000,40,5)));assertEquals(-1,tick(p,3000,data(3000,40,5)));assertTrue(p.why.contains("Above rider limit"));}

 @Test public void supersededUnsentCommandCannotInventAnAcknowledgedTarget(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));assertEquals(42,tick(p,2500,data(2500,40,5)));p.commandSuperseded(2500);assertEquals(-1,tick(p,2600,data(2600,40,5)));assertTrue(p.enabled);assertEquals(41,tick(p,3000,data(3000,40,5)));}

 // ---- After a knob turn. The target is 60 for the hold plan; the knob is at 40 when Auto starts.
 static AutoResistance turned(int to,long at){AutoResistance p=policy();tick(p,1000,data(1000,40,5));assertEquals(-1,tick(p,at,data(at,to,6)));assertEquals("manual_override",p.mode);assertFalse(p.enabled);return p;}
 @Test public void aKnobLeftOffTheTargetKeepsAutoOff(){AutoResistance p=turned(44,2000);for(long now=2300;now<=20000;now+=300)assertEquals(-1,tick(p,now,data(now,44,6)));assertFalse(p.enabled);assertEquals(0,p.resumes);}
 @Test public void turningTheKnobBackOntoTheTargetResumesWithoutAJolt(){AutoResistance p=turned(44,2000);assertEquals(-1,tick(p,3000,data(3000,60,7)));assertEquals(-1,tick(p,3800,data(3800,60,7)));assertFalse(p.enabled);assertEquals(-1,tick(p,3900,data(3900,60,7)));assertTrue(p.enabled);assertEquals(1,p.resumes);for(long now=4000;now<=8000;now+=250)assertEquals(-1,tick(p,now,data(now,60,7)));assertTrue(p.enabled);}
 @Test public void sweepingPastTheTargetDoesNotResume(){AutoResistance p=turned(55,2000);tick(p,2300,data(2300,60,7));tick(p,2600,data(2600,66,8));for(long now=2900;now<=8000;now+=300)assertEquals(-1,tick(p,now,data(now,66,8)));assertFalse(p.enabled);}
 @Test public void aKnobStillTurningOnTheTargetWaitsUntilItIsStill(){AutoResistance p=turned(55,2000);tick(p,2500,data(2500,60,7));tick(p,3200,data(3200,60,8));assertEquals(-1,tick(p,3900,data(3900,60,8)));assertFalse(p.enabled);tick(p,4100,data(4100,60,8));assertTrue(p.enabled);}
 @Test public void aTargetAboveTheRidersLimitCannotBeResumed(){AutoResistance p=policy();p.ceiling=50;tick(p,1000,data(1000,40,5));tick(p,2000,data(2000,44,6));tick(p,2500,data(2500,60,7));for(long now=2800;now<=6000;now+=300)assertEquals(-1,tick(p,now,data(now,60,7)));assertFalse(p.enabled);}
 @Test public void anIntervalThatMovesOntoTheKnobsSettingCannotStartTheMotor(){AutoResistance p=policy();p.profile="intervals";p.hold=30;p.work=50;
  // The first work block (50) runs from 2:00 to 4:00 of the ride. The rider sets 30, which is the recovery target that follows.
  assertEquals(-1,p.step(1000,3002001,true,230000,data(1000,50,5)));assertEquals(-1,p.step(2000,3002001,true,231000,data(2000,30,6)));assertFalse(p.enabled);
  for(long now=2250;now<=20000;now+=250)assertEquals(-1,p.step(now,3002001,true,229000+now,data(now,30,6)));
  assertFalse(p.enabled);assertEquals("manual_override",p.mode);}
 @Test public void aFaultDuringManualOverrideCannotAutoResumeOnTheTarget(){AutoResistance p=turned(60,2000);tick(p,2500,data(2500,60,6,4,0,1,1));for(long now=3000;now<=6000;now+=300)tick(p,now,data(now,60,6));assertFalse(p.enabled);assertEquals("fault",p.mode);}
 @Test public void anUnexplainedTargetChangeNeedsTheKnobOrAnExplicitAutoTap(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));tick(p,2000,data(2000,60,5));tick(p,3500,data(3500,60,5));assertFalse(p.enabled);assertEquals("manual_override",p.mode);tick(p,4000,data(4000,60,6));tick(p,4900,data(4900,60,6));assertTrue(p.enabled);}
 @Test public void aReturnToTheTargetCannotResumeWhilePaused(){AutoResistance p=turned(60,2000);assertEquals(-1,p.step(3500,3002001,false,123500,data(3500,60,6)));assertFalse(p.enabled);assertEquals(-1,tick(p,4000,data(4000,60,6)));assertTrue(p.enabled);}
 @Test public void aReturnToTheTargetCannotResumeWithoutPedaling(){AutoResistance p=turned(60,2000);BikeHardware.Frame still=new BikeHardware.Frame(0,0,60,60,"30:1:1:10:0:0:1",6,0,0,0,0,false,false,true);assertEquals(-1,tick(p,4000,new BikeHardware.Snapshot(still,4000,1,true)));assertFalse(p.enabled);}

 // A resume takes its baselines from the packet it decided on, so the very next packet's knob turn or reconnect still stops Auto.
 @Test public void aKnobTurnInThePacketRightAfterAResumeStillWins(){AutoResistance p=turned(60,2000);assertEquals(-1,tick(p,2900,data(2900,60,6)));assertTrue(p.enabled);assertEquals(1,p.resumes);assertEquals(-1,tick(p,3000,data(3000,58,7)));assertFalse(p.enabled);assertEquals("manual_override",p.mode);for(long now=3100;now<=3700;now+=100)assertEquals(-1,tick(p,now,data(now,58,7)));}
 @Test public void aReconnectRightAfterAResumeStopsAuto(){AutoResistance p=turned(60,2000);tick(p,2900,data(2900,60,6));assertTrue(p.enabled);assertEquals(-1,tick(p,3000,data(3000,60,6,0,0,0,2)));assertFalse(p.enabled);assertTrue(p.locked());}

 // ---- The two plans
 @Test public void autoIsOffUntilTheRiderTurnsItOn(){AutoResistance p=new AutoResistance();p.hold=60;for(long now=1000;now<=20000;now+=250)assertEquals(-1,tick(p,now,data(now,40,5)));assertFalse(p.enabled);}
 @Test public void aNewRideStartsWithAutoOff(){AutoResistance p=policy();tick(p,1000,data(1000,40,5));p.reset();for(long now=1250;now<=20000;now+=250)assertEquals(-1,tick(p,now,data(now,40,5)));assertFalse(p.enabled);assertFalse(p.locked());}
 @Test public void loweringIsAllowedDuringTheWarmupButNeverFasterThanTwoPointsASecond(){AutoResistance p=policy();p.hold=30;int actual=40;long last=1000;assertEquals(-1,p.step(1000,3002001,true,1000,data(1000,40,5)));for(long now=1250;now<=20000;now+=250){int next=p.step(now,3002001,true,now,data(now,actual,5));if(next>=0){assertTrue(actual-next<=(now-last)/500 && next<actual);p.commandSent(next,now);actual=next;last=now;}}assertEquals(30,actual);}
 @Test public void intervalsAlternateWorkAndRecoveryAfterTheWarmup(){AutoResistance p=policy();p.profile="intervals";p.hold=30;p.work=34;int actual=30;boolean work=false,recovery=false;
  for(long now=1000;now<=480000;now+=250){int next=p.step(now,3002001,true,now,data(now,actual,5));if(next>=0){p.commandSent(next,now);actual=next;}
   if(now<120000)assertEquals(30,actual);
   if(now>130000 && now<240000){assertEquals(34,actual);work=true;}
   if(now>250000 && now<360000){assertEquals(30,actual);recovery=true;}}
  assertTrue(work && recovery && p.enabled);}
 @Test public void anUnsteadyCadenceNeverRaisesResistance(){AutoResistance p=policy();for(long now=1000;now<=20000;now+=250){long rpm=now/250%2==0?60:90;BikeHardware.Frame f=new BikeHardware.Frame(rpm,18000,40,40,"30:1:1:10:0:0:1",5,0,0,0,0,false,false,true);assertEquals(-1,tick(p,now,new BikeHardware.Snapshot(f,now,1,true)));}assertTrue(p.enabled);}
}
