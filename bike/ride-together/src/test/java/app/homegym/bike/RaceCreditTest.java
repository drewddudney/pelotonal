package app.homegym.bike;

import java.time.Instant;
import java.util.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class RaceCreditTest {
    private static final long END = Instant.parse("2026-12-05T15:00:00Z").toEpochMilli();
    private static final String CREDIT = "{\"estimatedRacePointsHundredths\":523}";
    private final Map<String,Object> local = new HashMap<>(Map.of(
            "id","a", "rider","first", "duration_ms",628_000, "completed_at_ms",END));
    private final Map<String,Object> remote = new HashMap<>(Map.of(
            "source","bike","rider","first","durationMs",628_000L,"completedAt",END,
            "deleted",0,"heart",CREDIT));

    @Test public void syncOnlyChangesAnExplicitCreditOnTheSameUnmonitoredRide() {
        assertEquals(Long.valueOf(523), RaceCredit.change(local::get,"a",remote::get));
        assertNull(RaceCredit.change(local::get,"b",remote::get));
        assertNull(ChartZones.matching(local::get,"a",remote::get));
        for(String key:List.of("heart_ms","average_heart","max_heart","zone_ms","zone_max_heart")){
            local.put(key,100);
            assertNull(RaceCredit.change(local::get,"a",remote::get));
            local.remove(key);
        }
        for(String key:List.of("rider","completedAt","durationMs","deleted","source")){
            Object original=remote.put(key,1);
            assertNull(RaceCredit.change(local::get,"a",remote::get));
            remote.put(key,original);
        }
        local.put(RaceCredit.LOCAL,523);
        assertEquals(523,RaceCredit.stored(local::get));
        assertNull(RaceCredit.change(local::get,"a",remote::get));
        remote.remove("heart");
        assertEquals(Long.valueOf(0),RaceCredit.change(local::get,"a",remote::get));
        local.put("zone_ms",List.of(0,0,0,0,1000));
        assertEquals(0,RaceCredit.stored(local::get));
    }

    @Test public void rejectsMalformedMixedAndImpossibleCredits() {
        assertEquals(0,RaceCredit.fromCloud("",628_000));
        assertEquals(0,RaceCredit.fromCloud(CREDIT,60_000));
        assertEquals(0,RaceCredit.fromCloud("{\"estimatedRacePointsHundredths\":200,\"avg\":120}",60_000));
        for(String raw:List.of("true","null","-1","0","3.5","9223372036854775807","bad")){
            assertEquals(0,RaceCredit.fromCloud("{\"estimatedRacePointsHundredths\":"+raw+"}",60_000));
        }
        assertEquals(0,ZoneScore.racePoints(null,60_000,0));
        assertEquals(75,ZoneScore.racePoints(new long[]{0,60_000,0,0,0},60_000,55));
    }

    @Test public void leaderboardPrizeAndEventsCountTheCreditOnceWithoutAddingHeartRate() {
        List<String> riders=List.of("first","second");
        long estimate=RaceCredit.fromCloud(CREDIT,628_000);
        EventRules.Ride e=new EventRules.Ride("a","first","Watching",628_000,620_000,45_000,
                2200,0,0,END,false).estimate(estimate);
        Leaderboard.Ride second=new Leaderboard.Ride("b","second",600_000,0,0,END,0,new long[]{600_000,0,0,0,0});
        List<Leaderboard.Ride> rides=List.of(second,e.score(),e.score());
        assertNull(e.score().zoneMs);
        assertFalse(EventRules.ride(e).body.contains("bpm"));
        Prize.Month month=Prize.current(rides,riders,END+1,new Race(Leaderboard.Metric.POINTS,false),null,null);
        assertEquals(523,month.total("first"));
        assertEquals(23,month.lead());
        List<Leaderboard.Entry> board=Leaderboard.calculate(rides,riders,Leaderboard.Metric.POINTS,
                Leaderboard.Period.MONTH,END+1);
        assertEquals(523,board.get(0).points);
        assertEquals(1,board.get(0).rideCount);
        assertEquals(2200,board.get(0).distanceMeters,0);
    }
}
