package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class UpdateRulesTest {
    /** Key bytes 00..1f; the signatures below were computed with Python's hmac (bike-link.py's way), so both sides agree. */
    private static final String KEY="000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f";
    private static final long T=1_700_000_000_000L;

    private static UpdateRules.Request signed(String method,String target,String key,long time,String nonce,String bodySha){
        String sig=UpdateRules.sign(UpdateRules.unhex(key),UpdateRules.canonical(method,target,Long.toString(time),nonce,bodySha));
        return UpdateRules.request(method+" "+target+" HTTP/1.1\r\nHost: bike\r\nX-Ride-Time: "+time+"\r\nX-Ride-Nonce: "+nonce
            +"\r\nX-Ride-Body-Sha256: "+bodySha+"\r\nX-Ride-Signature: "+sig+"\r\n\r\n");
    }
    private static UpdateRules.Request get(String target,long time,String nonce){return signed("GET",target,KEY,time,nonce,UpdateRules.EMPTY_SHA256);}

    @Test public void signaturesMatchTheMacScript(){
        assertEquals(UpdateRules.EMPTY_SHA256,UpdateRules.sha256(new byte[0]));
        assertEquals("a2f01f90a519e7be980b35c953b3629733e38107429fb9bbe5533fc37e4cb497",
            UpdateRules.sign(UpdateRules.unhex(KEY),UpdateRules.canonical("GET","/status","1700000000000","abcdefghijklmnop",UpdateRules.EMPTY_SHA256)));
        String apk=UpdateRules.sha256("apk".getBytes(StandardCharsets.US_ASCII));
        assertEquals("dd37c2d7274f7ea982cb83390c36918fee9ce8889073c44b68cdc00bdb8c3e04",apk);
        assertEquals("c6ce9c7b9ae607e2b8f2e6d94acbfbbf2e3852769fb279fc5a0969fb510652ae",
            UpdateRules.sign(UpdateRules.unhex(KEY),UpdateRules.canonical("POST","/update","1700000000000","nonce-0123456789ab",apk)));
    }

    @Test public void aSignedRequestPassesOnceAndOnlyWithThePairedKey(){
        UpdateRules.Nonces nonces=new UpdateRules.Nonces();
        UpdateRules.Request r=get("/status",T,"abcdefghijklmnop");
        assertTrue(UpdateRules.authenticate(KEY,r,T+500,0,nonces).ok());
        UpdateRules.Verdict replay=UpdateRules.authenticate(KEY,r,T+600,10,nonces);
        assertEquals(401,replay.status);assertTrue(replay.why.contains("replay"));
        String other="ff"+KEY.substring(2);
        assertEquals("another key's signature",401,UpdateRules.authenticate(other,get("/status",T,"qrstuvwxyz012345"),T,20,nonces).status);
        UpdateRules.Verdict none=UpdateRules.authenticate(null,get("/status",T,"qrstuvwxyz012346"),T,20,nonces);
        assertEquals("not paired yet",401,none.status);assertEquals("This bike isn’t paired with a Mac. Pair from Apps → Updates.",none.why);
        assertFalse("bike-link.py adds how to pair to an answer that says nothing of a code",none.why.contains("code"));
        assertEquals("a refused request doesn't use up its nonce",200,UpdateRules.authenticate(KEY,get("/status",T,"qrstuvwxyz012345"),T,30,nonces).status);
    }

    @Test public void theSignatureCoversMethodPathQueryTimeNonceAndBody(){
        UpdateRules.Nonces nonces=new UpdateRules.Nonces();
        UpdateRules.Request good=get("/logs?lines=200",T,"nonce-aaaaaaaaaaaa");
        String sig=good.header("X-Ride-Signature");
        String[][] tampered={{"GET","/logs?lines=5000",""+T,"nonce-aaaaaaaaaaab",UpdateRules.EMPTY_SHA256},{"GET","/screen",""+T,"nonce-aaaaaaaaaaac",UpdateRules.EMPTY_SHA256},
            {"POST","/logs?lines=200",""+T,"nonce-aaaaaaaaaaad",UpdateRules.EMPTY_SHA256},{"GET","/logs?lines=200",""+(T+1),"nonce-aaaaaaaaaaae",UpdateRules.EMPTY_SHA256},
            {"GET","/logs?lines=200",""+T,"nonce-aaaaaaaaaaaf","00"+UpdateRules.EMPTY_SHA256.substring(2)}};
        for(String[] t:tampered){
            UpdateRules.Request r=UpdateRules.request(t[0]+" "+t[1]+" HTTP/1.1\nX-Ride-Time: "+t[2]+"\nX-Ride-Nonce: "+t[3]+"\nX-Ride-Body-Sha256: "+t[4]+"\nX-Ride-Signature: "+sig+"\n\n");
            UpdateRules.Verdict v=UpdateRules.authenticate(KEY,r,T,0,nonces);
            assertEquals(Arrays.toString(t),401,v.status);assertTrue(v.why.contains("signature"));
        }
        assertTrue(UpdateRules.authenticate(KEY,good,T,0,nonces).ok());
        assertEquals("upper-case hex is the same signature",401,UpdateRules.authenticate(KEY,
            UpdateRules.request("GET /logs?lines=200 HTTP/1.1\nX-Ride-Time: "+T+"\nX-Ride-Nonce: nonce-aaaaaaaaaaaa\nX-Ride-Body-Sha256: "+UpdateRules.EMPTY_SHA256.toUpperCase(Locale.ROOT)+"\nX-Ride-Signature: "+sig.toUpperCase(Locale.ROOT)+"\n\n"),T,1,nonces).status);
    }

    @Test public void theClockMayBeTwoMinutesOffAtMost(){
        UpdateRules.Nonces nonces=new UpdateRules.Nonces();
        assertTrue(UpdateRules.authenticate(KEY,get("/status",T,"clock-aaaaaaaaaaa1"),T+UpdateRules.CLOCK_SKEW_MS,0,nonces).ok());
        assertTrue(UpdateRules.authenticate(KEY,get("/status",T,"clock-aaaaaaaaaaa2"),T-UpdateRules.CLOCK_SKEW_MS,0,nonces).ok());
        UpdateRules.Verdict late=UpdateRules.authenticate(KEY,get("/status",T,"clock-aaaaaaaaaaa3"),T+UpdateRules.CLOCK_SKEW_MS+1,0,nonces);
        assertEquals(401,late.status);assertTrue(late.why.contains("clock"));
        assertEquals(401,UpdateRules.authenticate(KEY,get("/status",T,"clock-aaaaaaaaaaa4"),T-UpdateRules.CLOCK_SKEW_MS-1,0,nonces).status);
    }

    /** Invariant check (Dec 2026): a forgotten nonce can't be replayed by setting the bike's wall clock back to its signed time. */
    @Test public void aForgottenRequestCannotBeReplayedAfterTheBikeClockIsSetBack(){
        UpdateRules.Nonces nonces=new UpdateRules.Nonces();
        UpdateRules.Request r=get("/status",T,"setback-aaaaaaaaa");
        assertTrue(UpdateRules.authenticate(KEY,r,T,0,nonces).ok());
        UpdateRules.Verdict replay=UpdateRules.authenticate(KEY,r,T+30_000,UpdateRules.NONCE_WINDOW_MS+1,nonces);
        assertEquals(401,replay.status);assertTrue(replay.why.contains("replay"));
        assertTrue("a newer request still passes",UpdateRules.authenticate(KEY,get("/status",T+31_000,"setback-bbbbbbbbb"),T+31_000,UpdateRules.NONCE_WINDOW_MS+2,nonces).ok());
    }

    @Test public void noncesAreRememberedForTenMinutesAndTheListIsBounded(){
        UpdateRules.Nonces nonces=new UpdateRules.Nonces();
        UpdateRules.Request r=get("/status",T,"window-aaaaaaaaaa");
        assertTrue(UpdateRules.authenticate(KEY,r,T,0,nonces).ok());
        assertEquals(401,UpdateRules.authenticate(KEY,r,T,UpdateRules.NONCE_WINDOW_MS-1,nonces).status);
        // Ten minutes on, the nonce is forgotten, but by then its time is far outside the 2-minute window anyway.
        assertFalse(nonces.seen("window-aaaaaaaaaa",UpdateRules.NONCE_WINDOW_MS));assertEquals(0,nonces.size());
        assertEquals(401,UpdateRules.authenticate(KEY,r,T+UpdateRules.NONCE_WINDOW_MS,UpdateRules.NONCE_WINDOW_MS,nonces).status);

        UpdateRules.Nonces full=new UpdateRules.Nonces();
        for(int i=0;i<UpdateRules.MAX_NONCES;i++)full.remember("n"+i,i/10);
        UpdateRules.Verdict busy=UpdateRules.authenticate(KEY,get("/status",T,"one-more-aaaaaaaa"),T,1000,full);
        assertEquals("never forgets a nonce early to make room",503,busy.status);
        assertTrue(UpdateRules.authenticate(KEY,get("/status",T,"one-more-aaaaaaab"),T,UpdateRules.NONCE_WINDOW_MS+1000,full).ok());
    }

    @Test public void unsignedOrMalformedHeadersAreRefused(){
        UpdateRules.Nonces nonces=new UpdateRules.Nonces();
        assertEquals(401,UpdateRules.authenticate(KEY,UpdateRules.request("GET /status HTTP/1.1\r\n\r\n"),T,0,nonces).status);
        String sig=get("/status",T,"short").header("x-ride-signature");
        UpdateRules.Verdict v=UpdateRules.authenticate(KEY,UpdateRules.request("GET /status HTTP/1.1\nX-Ride-Time: "+T+"\nX-Ride-Nonce: short\nX-Ride-Body-Sha256: "+UpdateRules.EMPTY_SHA256+"\nX-Ride-Signature: "+sig+"\n\n"),T,0,nonces);
        assertEquals(401,v.status);assertTrue(v.why.contains("malformed"));
        assertEquals(0,nonces.size());
    }

    @Test public void aBikeShortOfRoomSaysHowMuchToFree(){
        for(String why:new String[]{UpdateRules.shortOfRoom(900L<<20,600L<<20),EngineRules.shortOfRoom(900L<<20,600L<<20)}){
            assertTrue(why,why.contains("900 MB free") && why.contains("has 600 MB") && why.contains("Free about 300 MB more") && why.endsWith(", then send it again"));
            assertEquals(why,!BuildFlags.EXTRAS.roomTip().isEmpty(),why.contains("("));
        }
    }

    @Test public void requestsAreParsedStrictly(){
        UpdateRules.Request r=UpdateRules.request("POST /update HTTP/1.1\r\nContent-Length: 1234\r\nExpect: 100-continue\r\nX-Ride-Nonce: abc\r\n\r\n");
        assertEquals("POST",r.method);assertEquals("/update",r.path);assertEquals("",r.query);assertEquals(1234,r.length);assertTrue(r.expectsContinue());
        assertEquals("abc",r.header("x-ride-nonce"));
        UpdateRules.Request q=UpdateRules.request("GET /logs?lines=20 HTTP/1.1\n\n");
        assertEquals("/logs",q.path);assertEquals("lines=20",q.query);assertEquals("/logs?lines=20",q.target);assertEquals(-1,q.length);assertFalse(q.expectsContinue());
        String[] bad={"GET /status\r\n\r\n","GET status HTTP/1.1\r\n\r\n","get /status HTTP/1.1\r\n\r\n","POST /update HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n",
            "POST /update HTTP/1.1\r\nContent-Length: 4\r\nContent-Length: 5\r\n\r\n","POST /update HTTP/1.1\r\nContent-Length: -1\r\n\r\n",
            "GET /status HTTP/1.1\r\nX-Ride-Nonce: a\r\nX-Ride-Nonce: b\r\n\r\n","GET /stétus HTTP/1.1\r\n\r\n","GET /"+"a".repeat(UpdateRules.MAX_TARGET)+" HTTP/1.1\r\n\r\n"};
        for(String b:bad){try{UpdateRules.request(b);fail(b);}catch(IllegalArgumentException expected){}}
        assertEquals(500,UpdateRules.logLines(""));assertEquals(20,UpdateRules.logLines("lines=20"));assertEquals(5000,UpdateRules.logLines("lines=99999"));
        assertEquals(-1,UpdateRules.logLines("lines=0"));assertEquals(-1,UpdateRules.logLines("lines=abc"));assertEquals(300,UpdateRules.logLines("x=1&lines=300"));
    }

    @Test public void theBodyHashIsCheckedAfterStreaming(){
        UpdateRules.Request r=signed("POST","/update",KEY,T,"body-aaaaaaaaaaaa",UpdateRules.sha256("apk".getBytes(StandardCharsets.US_ASCII)));
        assertTrue(UpdateRules.bodyMatches(r,UpdateRules.sha256("apk".getBytes(StandardCharsets.US_ASCII))));
        assertFalse(UpdateRules.bodyMatches(r,UpdateRules.sha256("apK".getBytes(StandardCharsets.US_ASCII))));
        assertFalse(UpdateRules.bodyMatches(UpdateRules.request("POST /update HTTP/1.1\n\n"),UpdateRules.EMPTY_SHA256));
    }

    // ---------------------------------------------------------------- pairing
    private static String wrong(String code){return code.equals("00000000")?"00000001":"00000000";}

    @Test public void aCodeOnlyWorksWhileTheSheetIsOpenForFiveMinutesAndOnce(){
        UpdateRules.Pairing p=new UpdateRules.Pairing(new SecureRandom());
        assertNull(p.code(0));assertEquals(UpdateRules.Pairing.Result.CLOSED,p.attempt("12345678",0).result);
        p.open(1000);String code=p.code(1000);assertTrue(code.matches("[0-9]{8}"));
        assertEquals(1000+UpdateRules.Pairing.CODE_MS,p.expiresAt());
        assertEquals("1234 5678",UpdateRules.spaced("12345678"));
        assertEquals(UpdateRules.Pairing.Result.MATCH,p.attempt(code,2000).result);
        assertNull("single use",p.code(2000));assertEquals(UpdateRules.Pairing.Result.CLOSED,p.attempt(code,2001).result);

        p.open(10_000);String next=p.code(10_000);
        assertEquals(UpdateRules.Pairing.Result.CLOSED,p.attempt(next,10_000+UpdateRules.Pairing.CODE_MS).result);
        assertFalse("five minutes, then it's gone",p.isOpen(10_000+UpdateRules.Pairing.CODE_MS));
        p.open(20_000_000);String again=p.code(20_000_000);p.close();
        assertEquals("closing the sheet retires the code",UpdateRules.Pairing.Result.CLOSED,p.attempt(again,20_000_001).result);
        HashSet<String> seen=new HashSet<>();for(int i=0;i<200;i++){p.open(i);seen.add(p.code(i));}
        assertTrue("codes should not repeat in a short run",seen.size()>195);
    }

    @Test public void wrongCodesLockPairingForLongerEachTime(){
        UpdateRules.Pairing p=new UpdateRules.Pairing(new Random(3));long now=0;
        p.open(now);String code=p.code(now);
        for(int i=0;i<UpdateRules.Pairing.BATCH-1;i++){UpdateRules.Pairing.Attempt a=p.attempt(wrong(code),now);assertEquals(UpdateRules.Pairing.Result.WRONG,a.result);assertEquals(0,a.waitMs);}
        UpdateRules.Pairing.Attempt locking=p.attempt(wrong(code),now);
        assertEquals(UpdateRules.Pairing.Result.WRONG,locking.result);assertEquals(30_000,locking.waitMs);
        assertNull("no code shows during a lockout",p.code(now+1000));
        assertEquals("even the right code waits",UpdateRules.Pairing.Result.LOCKED,p.attempt(code,now+1000).result);
        String fresh=p.code(now+30_000);assertNotNull(fresh);assertNotEquals("a lockout retires the guessed code",code,fresh);
        assertEquals("the new code gets its full five minutes",now+30_000+UpdateRules.Pairing.CODE_MS,p.expiresAt());
        assertEquals(UpdateRules.Pairing.Result.WRONG,p.attempt(code,now+30_000).result);
        now+=30_000;
        long[] ladder={60_000,120_000,240_000};
        for(long lock:ladder){
            UpdateRules.Pairing.Attempt a=null;
            for(int i=0;i<UpdateRules.Pairing.BATCH-(lock==60_000?1:0);i++)a=p.attempt(wrong(p.code(now)),now);
            assertEquals(lock,a.waitMs);now+=lock;
        }
        assertEquals(UpdateRules.Pairing.Result.MATCH,p.attempt(p.code(now),now).result);
        p.open(now+1);String c=p.code(now+1);
        for(int i=0;i<UpdateRules.Pairing.BATCH;i++)p.attempt(wrong(c),now+1);
        assertEquals("pairing forgives earlier lockouts",30_000,p.lockLeft(now+1));
    }

    // ---------------------------------------------------------------- may this APK be offered?
    private static final List<String> SIGNER=Collections.singletonList("AB".repeat(32));
    private static UpdateRules.Apk apk(String pkg,long code,List<String> signers){return new UpdateRules.Apk(pkg,code,"0.26.0",signers);}
    private static final long MB=1024L*1024;

    @Test public void onlyANewerBuildOfThisAppSignedTheSameWayIsOffered(){
        String own="app.homegym.bike";
        assertTrue(UpdateRules.judge(own,41,"0.25.1",SIGNER,apk(own,42,SIGNER),200*MB,82*MB,380*MB).ok());
        assertTrue("signers compare without case",UpdateRules.judge(own,41,"0.25.1",Collections.singletonList("ab".repeat(32)),apk(own,42,SIGNER),200*MB,82*MB,380*MB).ok());
        UpdateRules.Verdict same=UpdateRules.judge(own,41,"0.25.1",SIGNER,apk(own,41,SIGNER),200*MB,82*MB,380*MB);
        assertEquals(409,same.status);assertTrue(same.why,same.why.contains("not newer"));
        assertEquals(409,UpdateRules.judge(own,41,"0.25.1",SIGNER,apk(own,40,SIGNER),200*MB,82*MB,380*MB).status);
        UpdateRules.Verdict pkg=UpdateRules.judge(own,41,"0.25.1",SIGNER,apk("app.homegym.bike.qa",42,SIGNER),200*MB,82*MB,380*MB);
        assertEquals(422,pkg.status);assertTrue(pkg.why.contains("wrong app"));
        UpdateRules.Verdict key=UpdateRules.judge(own,41,"0.25.1",SIGNER,apk(own,42,Collections.singletonList("cd".repeat(32))),200*MB,82*MB,380*MB);
        assertEquals(422,key.status);assertTrue(key.why.contains("different key"));
        assertEquals("an extra signer is a different set",422,UpdateRules.judge(own,41,"",SIGNER,apk(own,42,Arrays.asList("ab".repeat(32),"cd".repeat(32))),MB,0,300*MB).status);
        assertEquals(422,UpdateRules.judge(own,41,"",SIGNER,apk(own,42,Collections.emptyList()),MB,0,300*MB).status);
        assertEquals(422,UpdateRules.judge(own,41,"",Collections.emptyList(),apk(own,42,SIGNER),MB,0,300*MB).status);
        assertEquals("unreadable",422,UpdateRules.judge(own,41,"",SIGNER,null,MB,0,300*MB).status);
    }

    @Test public void anInstallNeedsTheApkOnceAndItsLibrariesTwice(){
        String own="app.homegym.bike";
        assertTrue(UpdateRules.judge(own,41,"",SIGNER,apk(own,42,SIGNER),200*MB,82*MB,380*MB).ok()); // 200 + 2×82 + 16
        UpdateRules.Verdict tight=UpdateRules.judge(own,41,"",SIGNER,apk(own,42,SIGNER),200*MB,82*MB,380*MB-1);
        assertEquals(507,tight.status);assertTrue(tight.why,tight.why.contains("Not enough space") && tight.why.contains("Free about 1 MB"));
        assertTrue(UpdateRules.roomFor(100,10,100+20+UpdateRules.INSTALL_SLACK));assertFalse(UpdateRules.roomFor(100,10,100+20+UpdateRules.INSTALL_SLACK-1));
        assertFalse(UpdateRules.roomFor(0,0,1000*MB));assertFalse(UpdateRules.roomFor(100,-1,1000*MB));
        // What the bike measured on 2026-12-03 with the update saved (APK 111 MB, libraries 183 MB):
        assertFalse("failed inside Android with 422 MB usable",UpdateRules.roomFor(111*MB,183*MB,422*MB));
        assertTrue("installed with 532 MB usable",UpdateRules.roomFor(111*MB,183*MB,532*MB));
        assertFalse("113 MB with 296 MB usable failed inside Android",UpdateRules.roomFor(113*MB,UpdateRules.nativeGuess(113*MB),296*MB-113*MB));
        assertTrue("the guess covers Ride Together's own libraries",UpdateRules.nativeGuess(107*MB)>=177*MB);
    }
    @Test public void theLibrariesCountedAreTheFirstSupportedAbisOwn(){
        Map<String,Long> apk=new LinkedHashMap<>();
        apk.put("classes.dex",10L);apk.put("lib/arm64-v8a/libxul.so",150L);apk.put("lib/arm64-v8a/libmain.so",15L);
        apk.put("lib/arm64-v8a/sub/libnot.so",99L);apk.put("lib/arm64-v8a/notes.txt",7L);apk.put("lib/armeabi-v7a/libxul.so",120L);
        assertEquals(165,UpdateRules.nativeBytes(apk,new String[]{"arm64-v8a","armeabi-v7a","armeabi"}));
        assertEquals("a 32-bit bike takes the 32-bit ones",120,UpdateRules.nativeBytes(apk,new String[]{"armeabi-v7a","armeabi"}));
        assertEquals("an ABI the APK lacks is skipped",165,UpdateRules.nativeBytes(apk,new String[]{"x86_64","arm64-v8a"}));
        assertEquals(0,UpdateRules.nativeBytes(apk,new String[]{"x86"}));
    }

    @Test public void answersAreCompleteHttp(){
        String err=new String(UpdateRules.error(409,"not newer"),StandardCharsets.UTF_8);
        assertTrue(err.startsWith("HTTP/1.1 409 Conflict\r\n"));
        String body=err.substring(err.indexOf("\r\n\r\n")+4);
        assertEquals("{\"ok\":false,\"error\":\"not newer\"}\n",body);
        assertTrue(err.contains("Content-Length: "+body.getBytes(StandardCharsets.UTF_8).length+"\r\n"));
        String status=Json.stringify(UpdateRules.status("0.25.1",41,"Alex",false,123,null,0,"Alex’s Mac"));
        assertEquals("{\"ok\":true,\"versionName\":\"0.25.1\",\"versionCode\":41,\"rider\":\"Alex\",\"riding\":false,\"freeBytes\":123,\"updateReady\":null,\"lastUpdateAt\":null,\"pairedMac\":\"Alex’s Mac\"}",status);
        assertEquals("HTTP/1.1 100 Continue\r\n\r\n",new String(UpdateRules.CONTINUE,StandardCharsets.US_ASCII));
    }

    @Test public void keysAreSixtyFourLowercaseHex(){
        assertTrue(UpdateRules.wellFormedKey(KEY));assertFalse(UpdateRules.wellFormedKey(KEY.toUpperCase(Locale.ROOT)));assertFalse(UpdateRules.wellFormedKey(KEY.substring(2)));
        assertEquals(KEY,UpdateRules.hex(UpdateRules.unhex(KEY)));
        try{UpdateRules.unhex("zz");fail();}catch(IllegalArgumentException expected){}
    }
}
