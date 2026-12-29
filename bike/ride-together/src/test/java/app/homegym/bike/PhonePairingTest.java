package app.homegym.bike;

import java.security.SecureRandom;
import java.util.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class PhonePairingTest {
    private static final String A="10.0.0.20",B="10.0.0.21";
    private static String wrong(String code){return code.equals("000000")?"000001":"000000";}
    /** Wrong codes from {@code source} until a lockout starts; returns that verdict. */
    private static PhonePairing.Verdict missBatch(PhonePairing p,String source,long now){
        PhonePairing.Verdict v=null;
        for(int i=0;i<PhonePairing.SOURCE_BATCH;i++){v=p.attempt(source,wrong(p.code(now)),"Alex’s iPhone",now);assertEquals(PhonePairing.Result.WRONG,v.result);}
        return v;
    }

    @Test public void codesAreSixRandomDigitsThatChangeEveryFiveMinutes(){
        PhonePairing p=new PhonePairing(new SecureRandom(),0);
        String first=p.code(0);assertTrue(first.matches("[0-9]{6}"));
        assertEquals(first,p.code(PhonePairing.CODE_LIFETIME_MS-1));
        String next=p.code(PhonePairing.CODE_LIFETIME_MS);assertTrue(next.matches("[0-9]{6}"));assertNotEquals(first,next);
        assertEquals(2*PhonePairing.CODE_LIFETIME_MS,p.codeExpiresAt(PhonePairing.CODE_LIFETIME_MS));
        HashSet<String> seen=new HashSet<>();for(int i=0;i<200;i++){p.rotate(i);seen.add(p.code(i));}
        assertTrue("codes should not repeat in a short run",seen.size()>190);
    }

    @Test public void anExpiredCodeNoLongerPairs(){
        PhonePairing p=new PhonePairing(new Random(7),0);String old=p.code(0);
        PhonePairing.Verdict v=p.attempt(A,old,"Alex’s iPhone",PhonePairing.CODE_LIFETIME_MS+1);
        assertEquals(PhonePairing.Result.WRONG,v.result);assertNull(p.pending(PhonePairing.CODE_LIFETIME_MS+1));
    }

    @Test public void theRightCodeOnlyAsksTheBikeAndIsUsedOnce(){
        PhonePairing p=new PhonePairing(new Random(1),0);String code=p.code(0);
        PhonePairing.Verdict v=p.attempt(A,code,"Alex’s iPhone",1000);
        assertEquals(PhonePairing.Result.MATCH,v.result);assertNotNull(v.pending);
        assertEquals("Alex’s iPhone",v.pending.label);assertEquals(A,v.pending.source);assertEquals(1000+PhonePairing.APPROVAL_MS,v.pending.expiresAt);
        assertNotEquals("a used code is retired at once",code,p.code(1000));
        assertEquals("one question at a time",PhonePairing.Result.BUSY,p.attempt(B,p.code(1000),"Sam’s iPhone",2000).result);
        assertSame(v.pending,p.decline(v.pending.id));
        assertEquals("the used code can't start another request",PhonePairing.Result.WRONG,p.attempt(B,code,"Sam’s iPhone",3000).result);
    }

    @Test public void onlyPairOnTheBikeWithinTheMinuteApproves(){
        PhonePairing p=new PhonePairing(new Random(2),0);
        PhonePairing.Pending request=p.attempt(A,p.code(0),"Alex’s iPhone",0).pending;
        assertNull("another id can't approve it",p.approve("not-it",10));
        assertNull(p.expire(PhonePairing.APPROVAL_MS-1));
        assertNull("too late to approve",p.approve(request.id,PhonePairing.APPROVAL_MS));
        assertSame("an unanswered request is reported once",request,p.expire(PhonePairing.APPROVAL_MS));
        assertNull(p.expire(PhonePairing.APPROVAL_MS+1));assertNull(p.pending(PhonePairing.APPROVAL_MS+1));

        PhonePairing q=new PhonePairing(new Random(3),0);
        PhonePairing.Pending asked=q.attempt(A,q.code(0),"Alex’s iPhone",0).pending;
        assertSame(asked,q.approve(asked.id,PhonePairing.APPROVAL_MS-1));
        assertNull("approved once",q.approve(asked.id,PhonePairing.APPROVAL_MS-1));
        assertNull(q.expire(PhonePairing.APPROVAL_MS+5));
    }

    @Test public void wrongCodesLockAnAddressForLongerEachTimeUpToAnHour(){
        PhonePairing p=new PhonePairing(new Random(4),0);long now=0;
        String before=p.code(now);
        PhonePairing.Verdict v=missBatch(p,A,now);
        assertEquals(30_000,v.waitMs);assertNotEquals("a lockout retires the code being guessed",before,p.code(now));
        PhonePairing.Verdict locked=p.attempt(A,p.code(now),"Alex’s iPhone",now+1000);
        assertEquals("even the right code waits out a lockout",PhonePairing.Result.LOCKED,locked.result);assertEquals(29_000,locked.waitMs);
        assertNull(p.pending(now+1000));
        long[] expected={60_000,120_000,240_000,480_000,960_000,1_920_000,3_600_000,3_600_000};
        for(long lock:expected){now+=PhonePairing.lockMs(0)*200;v=missBatch(p,A,now);assertEquals(lock,v.waitMs);now+=v.waitMs;}
        assertEquals(PhonePairing.MAX_LOCK_MS,PhonePairing.lockMs(40));
    }

    @Test public void lockoutsCountEveryoneTogetherToo(){
        PhonePairing p=new PhonePairing(new Random(5),0);
        for(int i=0;i<PhonePairing.GLOBAL_BATCH-1;i++)assertEquals(PhonePairing.Result.WRONG,p.attempt("10.0.0."+(100+i),wrong(p.code(0)),"x",0).result);
        PhonePairing.Verdict last=p.attempt("10.0.0.200",wrong(p.code(0)),"x",0);
        assertEquals(PhonePairing.Result.WRONG,last.result);assertEquals(30_000,last.waitMs);
        assertEquals(30_000,p.globalWait(0));
        assertEquals("a new address is locked out as well",PhonePairing.Result.LOCKED,p.attempt("10.0.0.250",p.code(1),"x",1).result);
        assertEquals(PhonePairing.Result.MATCH,p.attempt("10.0.0.250",p.code(30_000),"x",30_000).result);
    }

    @Test public void approvalAndADayOfQuietForgiveLockouts(){
        PhonePairing p=new PhonePairing(new Random(6),0);long now=0;
        missBatch(p,A,now);now+=30_000;missBatch(p,A,now);now+=60_000;
        PhonePairing.Pending request=p.attempt(A,p.code(now),"Alex’s iPhone",now).pending;assertNotNull(request);
        assertNotNull(p.approve(request.id,now+1));
        assertEquals("approval starts the address clean",30_000,missBatch(p,A,now+2).waitMs);

        PhonePairing q=new PhonePairing(new Random(8),0);
        missBatch(q,B,0);missBatch(q,B,30_000);
        assertEquals(120_000,missBatch(q,B,90_000).waitMs);
        assertEquals("a day without wrong codes forgives",30_000,missBatch(q,B,90_000+PhonePairing.FORGIVE_MS+PhonePairing.MAX_LOCK_MS).waitMs);
    }

    @Test public void malformedCodesAreJustWrong(){
        PhonePairing p=new PhonePairing(new Random(9),0);String code=p.code(0);
        for(String bad:new String[]{code.substring(0,4),code+"0"," "+code.substring(1),"１２３４５６",null})
            assertEquals(PhonePairing.Result.WRONG,p.attempt(A,bad,"x",0).result);
    }

    @Test public void waitsReadInPlainWords(){
        assertEquals("30 seconds",PhonePairing.waitWords(29_001));
        assertEquals("1 second",PhonePairing.waitWords(1));
        assertEquals("1 minute",PhonePairing.waitWords(60_000));
        assertEquals("2 minutes",PhonePairing.waitWords(61_000));
        assertEquals("1 hour",PhonePairing.waitWords(3_600_000));
        assertTrue(PhonePairing.lockedText(120_000).contains("2 minutes"));
    }

    @Test public void phonesAreNamedByDeviceThenOwnerThenGenerically(){
        assertEquals("Alex’s iPhone 16",PhonePairing.label("Alex’s iPhone 16","Alex’s iPhone"));
        assertEquals("iOS hides real names: fall back to the owner's","Sam’s iPhone",PhonePairing.label("iPhone","Sam’s iPhone"));
        assertEquals("an iPhone",PhonePairing.label("",null));
        assertEquals("an iPhone",PhonePairing.label("iPhone","iPhone"));
        assertEquals("Bad Name",PhonePairing.label("  Bad\n‮Name\u0000 ",""));
        assertEquals(40,PhonePairing.label("x".repeat(200),"").length());
    }

    @Test public void aLongNameEndsAtAWholeWord(){
        assertEquals("Alex’s iPhone 17 Pro Max in the living",PhonePairing.label("Alex’s iPhone 17 Pro Max in the living room upstairs",""));
        String forty="Alex’s iPhone 17 Pro Max in the big room";assertEquals(40,forty.length());
        assertEquals("40 characters fit",forty,PhonePairing.label(forty,""));
        assertEquals("a word that ends at 40 stays whole",forty,PhonePairing.label(forty+" upstairs",""));
        assertEquals("spaces at the end aren't a longer name",forty,PhonePairing.label(forty+"   ",""));
        assertEquals("one long word takes more than the first letters with it","Sam’s Donaudampfschifffahrtsgesellschaft",PhonePairing.label("Sam’s DonaudampfschifffahrtsgesellschaftskapitänsiPhone",""));
        assertEquals("the same again changes nothing",PhonePairing.clean("a phone name that goes on for a very long while"),PhonePairing.clean(PhonePairing.clean("a phone name that goes on for a very long while")));
        String emoji=PhonePairing.label("x".repeat(39)+"\uD83D\uDE00\uD83D\uDE00","");
        assertEquals("never half an emoji","x".repeat(39),emoji);
        // The Mac's name and the paired phones go through the same rule.
        PhonePairing.PairedPhones phones=new PhonePairing.PairedPhones(Collections.emptySet(),null);
        phones.add("h","Alex’s iPhone 17 Pro Max in the living room upstairs",1);
        assertEquals("Alex’s iPhone 17 Pro Max in the living",PhonePairing.PairedPhones.name(phones.list().get(0)));
    }

    @Test public void pairedPhonesKeepEarlierKeysAndAddNamesAndDates(){
        PhonePairing.PairedPhones phones=new PhonePairing.PairedPhones(new HashSet<>(Arrays.asList("old")),"");
        assertTrue("a phone paired before names were kept still pairs",phones.contains("old"));
        PhonePairing.PairedPhones.Phone legacy=phones.list().get(0);
        assertEquals("iPhone",PhonePairing.PairedPhones.name(legacy));assertEquals(0,legacy.pairedAt);
        assertTrue(phones.named("old","Alex’s iPhone"));assertFalse(phones.named("old","Alex’s iPhone"));assertFalse(phones.named("nobody","Sam"));
        assertTrue(phones.add("new","Sam’s iPhone",1_760_000_000_000L).isEmpty());
        PhonePairing.PairedPhones again=new PhonePairing.PairedPhones(phones.hashes(),phones.json());
        assertEquals(Arrays.asList("new","old"),Arrays.asList(again.list().get(0).hash,again.list().get(1).hash));
        assertEquals("Sam’s iPhone",again.list().get(0).name);assertEquals(1_760_000_000_000L,again.list().get(0).pairedAt);
        assertEquals("Alex’s iPhone",again.list().get(1).name);
        PhonePairing.PairedPhones revoked=new PhonePairing.PairedPhones(new HashSet<>(Arrays.asList("new")),phones.json());
        assertFalse("the hash set decides who's paired, not the names",revoked.contains("old"));
        assertTrue(again.remove("old"));assertFalse(again.contains("old"));assertFalse(again.remove("old"));
        again.clear();assertTrue(again.list().isEmpty());assertTrue(again.hashes().isEmpty());
    }

    @Test public void aNinthPhonePushesOutOnlyTheOldest(){
        PhonePairing.PairedPhones phones=new PhonePairing.PairedPhones(new HashSet<>(Arrays.asList("legacy")),null);
        for(int i=1;i<PhonePairing.PairedPhones.MAX;i++)assertTrue(phones.add("p"+i,"Phone "+i,1000L*i).isEmpty());
        assertEquals(Collections.singletonList("legacy"),phones.add("p8","Phone 8",9000));
        assertEquals(Collections.singletonList("p1"),phones.add("p9","Phone 9",10_000));
        assertEquals(PhonePairing.PairedPhones.MAX,phones.hashes().size());assertTrue(phones.contains("p9"));
    }

    @Test public void unreadableNamesNeverLoseKeys(){
        for(String junk:new String[]{"{","[]","{\"phones\":7}","{\"phones\":[1,{\"hash\":3},{\"hash\":\"a\",\"paired_at\":\"x\"}]}"}){
            PhonePairing.PairedPhones phones=new PhonePairing.PairedPhones(new HashSet<>(Arrays.asList("a","b")),junk);
            assertEquals(new HashSet<>(Arrays.asList("a","b")),phones.hashes());
        }
    }
}
