package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

public class RideRecoveryTest {
    private RideEngine recorded(){
        RideEngine e=new RideEngine();e.restore(60000,30000,20000,6000,2400,300,1000);
        e.restoreHeart(25000,30000,135,new long[]{5000,20000,0,0,0});return e;
    }
    @Test public void shortProcessCrashKeepsTheClockButDoesNotInventBikeOrHeartReadings(){
        RideEngine e=recorded();
        assertTrue(RideRecovery.resumeIfRecent(e,true,false,7,100000,7,105000));
        assertTrue(e.active);assertEquals(65000,e.durationMs);assertEquals(30000,e.measuredMs);assertEquals(6000,e.workJoules,.001);
        assertEquals(25000,e.heartMs);assertEquals(1000,e.distanceMeters,.001);
        e.advance(106000);assertEquals(66000,e.durationMs);assertEquals(6000,e.workJoules,.001);
        e.sample(106000,100,60);e.advance(107000);assertEquals(6100,e.workJoules,.001);
    }
    @Test public void aManualPauseSurvivesAProcessRestart(){
        RideEngine e=recorded();assertFalse(RideRecovery.resumeIfRecent(e,true,true,7,100000,7,105000));
        e.advance(106000);assertFalse(e.active);assertEquals(60000,e.durationMs);
    }
    @Test public void anAlreadyPausedWorkoutDoesNotRestart(){
        RideEngine e=recorded();assertFalse(RideRecovery.resumeIfRecent(e,false,false,7,100000,7,105000));assertFalse(e.active);
    }
    @Test public void rebootOrUnknownBootIdentityRequiresExplicitResume(){
        for(int[] boots:new int[][]{{7,8},{-1,7},{7,-1},{-1,-1}}){RideEngine e=recorded();assertFalse(RideRecovery.resumeIfRecent(e,true,false,boots[0],100000,boots[1],105000));assertEquals(60000,e.durationMs);}
    }
    @Test public void overnightOrClockRollbackCannotAddUnobservedHours(){
        for(long now:new long[]{99999,100000+RideRecovery.MAX_RESUME_GAP_MS+1,Long.MAX_VALUE}){
            RideEngine e=recorded();assertFalse(RideRecovery.resumeIfRecent(e,true,false,7,100000,7,now));assertEquals(60000,e.durationMs);
        }
    }
    @Test public void oldCheckpointsWithoutATimestampStayPaused(){
        RideEngine e=recorded();assertFalse(RideRecovery.resumeIfRecent(e,true,false,7,-1,7,105000));assertFalse(e.active);
    }
    @Test public void recoveryCanOnlyApplyItsGapOnce(){
        RideEngine e=recorded();assertTrue(RideRecovery.resumeIfRecent(e,true,false,7,100000,7,105000));
        assertFalse(RideRecovery.resumeIfRecent(e,true,false,7,100000,7,106000));assertEquals(65000,e.durationMs);
    }
    @Test public void aSavedRideWinsOverItsStaleUnfinishedCheckpoint(){
        assertTrue(RideRecovery.wasSaved("ride-a","[{\"id\":\"ride-other\"},{\"id\":\"ride-a\",\"duration_ms\":60000}]"));
        assertFalse(RideRecovery.wasSaved("ride-a","[{\"id\":\"ride-other\"}]"));
        assertFalse(RideRecovery.wasSaved("","[{\"id\":\"\"}]"));
    }
    @Test public void fastMissCannotHideEscapedIdsOrMistakeMetadataForASave(){
        String id="f4a81c6c-6ca5-4c72-84c0-a6826730dc71";
        assertFalse(RideRecovery.wasSaved(id,null));
        assertFalse(RideRecovery.wasSaved(id,"[{\"id\":\"other\",\"class_url\":\"https:\\/\\/example.test\"}]"));
        assertTrue(RideRecovery.wasSaved(id,"[{\"\\u0069d\":\"\\u0066"+id.substring(1)+"\"}]"));
        assertTrue(RideRecovery.wasSaved("old/id","[{\"id\":\"old\\/id\"}]"));
        assertTrue(RideRecovery.wasSaved("line\nbreak","[{\"id\":\"line\\nbreak\"}]"));
        assertFalse(RideRecovery.wasSaved(id,"[{\"title\":\""+id+"\",\"details\":{\"id\":\""+id+"\"}}]"));
        assertFalse(RideRecovery.wasSaved(id,"[{\"id\":\""+id+"-suffix\"}]"));
        assertFalse(RideRecovery.wasSaved(id,"[{\"id\":\""+id+"\"},broken]"));
        assertFalse(RideRecovery.wasSaved(id,"[{\"id\":\""+id+"\",\"id\":\"other\"}]"));
    }
    @Test public void unreadableHistoryDoesNotDiscardARecoverableWorkout(){
        assertFalse(RideRecovery.wasSaved("ride-a","broken"));assertFalse(RideRecovery.wasSaved("ride-a","{}"));
    }
}
