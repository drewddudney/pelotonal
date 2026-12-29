package app.homegym.bike;

import org.junit.Test;
import static org.junit.Assert.*;

/** Where a weekly challenge stands, in the one line Home and the riding page have for it. */
public class ChallengeViewsTest {
    private static final String COOP=ChallengeRules.COOP,H2H=ChallengeRules.H2H;
    private static ChallengeRules.Progress open(String type,String kind,long target,long first,long second){
        ChallengeRules.Progress p=new ChallengeRules.Progress(new ChallengeRules.Challenge("2026-W52",kind,type,kind,"A challenge","",target));
        p.values.put("one",first);p.values.put("two",second);return p;
    }
    private static String line(ChallengeRules.Progress p){return ChallengeViews.compact(p,id->id.equals("one")?"Alex":"Sam");}

    @Test public void eachOfTheTwoHasTheirNameAndTheGoalStandsOnce(){
        ChallengeRules.Progress p=open("coop-days",COOP,0,1,1);p.challenge.targets.put("one",4L);p.challenge.targets.put("two",4L);
        assertEquals("Alex 1 · Sam 1 of 4 days",line(p));
        p.values.put("one",6L);assertEquals("more days than asked for","Alex 4 · Sam 1 of 4 days",line(p));
    }
    @Test public void whoeverHasAnotherGoalHasItBesideTheirs(){
        ChallengeRules.Progress p=open("coop-days",COOP,0,1,2);p.challenge.targets.put("one",4L);p.challenge.targets.put("two",3L);
        assertEquals("Alex 1 of 4 · Sam 2 of 3 days",line(p));
    }
    @Test public void againstEachOther(){
        ChallengeRules.Progress p=open("h2h-minutes",H2H,0,70*60000,0);p.challenge.baselines.put("one",7_200_000L);p.challenge.baselines.put("two",3_600_000L);
        p.relative.put("one",583L);p.relative.put("two",0L);assertEquals("Alex 58% · Sam 0%",line(p));
        p=open("h2h-days",H2H,0,1,3);p.relative.put("one",1000L);p.relative.put("two",3000L);
        assertEquals("Alex 1 day · Sam 3 days",line(p));
    }
    @Test public void togetherThereIsOneSum(){
        ChallengeRules.Progress p=open("coop-minutes",COOP,85,0,0);p.combined=24;assertEquals("24 of 85 min",line(p));
        p=open("coop-miles",COOP,10800,0,0);p.combined=3433;assertEquals("34.33 of 108 mi",line(p));
        p=open("wild-zone",COOP,40,0,0);p.combined=12;assertEquals("12 of 40 min",line(p));
    }
}
