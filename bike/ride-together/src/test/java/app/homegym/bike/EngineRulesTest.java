package app.homegym.bike;

import java.util.*;
import org.junit.Test;
import static org.junit.Assert.*;

public class EngineRulesTest {
    private static final long MB=1024L*1024;
    /** GeckoView 158's libxul.so, as the AAR ships it. */
    private static final String GECKO_158="ec69f64cf1ffd5312f8e7ae91e2d3195eec4c716e792eed3d4cf52b5a7c402c5";
    private static final long GECKO_158_BYTES=153_830_488L;
    private static final String OTHER="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    private static final String THIRD="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210";

    @Test public void engineJsonNamesTheEngineAndTheVersion(){
        EngineRules.Need n=EngineRules.need("{\"sha256\":\""+GECKO_158+"\",\"bytes\":153830488,\"versionCode\":75,\"versionName\":\"1.2.0\"}");
        assertNotNull(n);assertEquals(GECKO_158,n.sha256);assertEquals(GECKO_158_BYTES,n.bytes);assertEquals(75,n.versionCode);assertEquals("1.2.0",n.versionName);
        EngineRules.Need bare=EngineRules.need("{\"sha256\":\""+GECKO_158+"\",\"bytes\":1.53830488E8}");
        assertNotNull("a version is optional, and a whole number written as a double still counts",bare);assertEquals(0,bare.versionCode);assertEquals("",bare.versionName);
        String[] bad={"","not json","[]","{}","{\"sha256\":\""+GECKO_158.toUpperCase(Locale.ROOT)+"\",\"bytes\":1}","{\"sha256\":\""+GECKO_158.substring(1)+"\",\"bytes\":1}",
            "{\"sha256\":\""+GECKO_158+"\"}","{\"sha256\":\""+GECKO_158+"\",\"bytes\":0}","{\"sha256\":\""+GECKO_158+"\",\"bytes\":-5}",
            "{\"sha256\":\""+GECKO_158+"\",\"bytes\":\"153830488\"}","{\"sha256\":\""+GECKO_158+"\",\"bytes\":"+(EngineRules.MAX_ENGINE+1)+"}"};
        for(String b:bad)assertNull(b,EngineRules.need(b));
    }

    @Test public void aMarkerVouchesForItsOwnEngineAtItsOwnSize(){
        String marker=EngineRules.marker(GECKO_158,GECKO_158_BYTES);
        assertEquals(GECKO_158+" 153830488\n",marker);
        assertEquals(GECKO_158_BYTES,EngineRules.marked(GECKO_158,marker));
        assertTrue(EngineRules.verified(GECKO_158,GECKO_158_BYTES,marker,GECKO_158_BYTES));
        assertTrue("an engine sent ahead is taken at its marker's size",EngineRules.verified(GECKO_158,-1,marker,GECKO_158_BYTES));
        assertFalse("no marker: the upload never finished checking",EngineRules.verified(GECKO_158,GECKO_158_BYTES,null,GECKO_158_BYTES));
        assertFalse("another engine's marker",EngineRules.verified(OTHER,-1,marker,GECKO_158_BYTES));
        assertFalse("the file changed size since",EngineRules.verified(GECKO_158,GECKO_158_BYTES,marker,GECKO_158_BYTES-1));
        assertFalse("the file is gone",EngineRules.verified(GECKO_158,GECKO_158_BYTES,marker,0));
        assertFalse("this version expects another size",EngineRules.verified(GECKO_158,GECKO_158_BYTES+1,marker,GECKO_158_BYTES));
        for(String broken:new String[]{"",GECKO_158,GECKO_158+" ",GECKO_158+" 0",GECKO_158+" -1",GECKO_158+" 12x",GECKO_158+" 1 2","x "+GECKO_158_BYTES})
            assertEquals(broken,-1,EngineRules.marked(GECKO_158,broken));
        assertEquals("a folder that isn't named by a hash never loads",-1,EngineRules.marked("libxul.so",marker));
    }

    private static EngineRules.Stored stored(String name,boolean verified,long at){return new EngineRules.Stored(name,verified,at);}
    @Test public void startupKeepsTheEngineInUseAndOneSentAhead(){
        long installed=1_000_000;
        // Running the version that needs GECKO_158; OTHER arrived since, for a newer version not installed yet.
        List<String> gone=EngineRules.prune(Arrays.asList(stored(GECKO_158,true,500_000),stored(OTHER,true,installed+10),stored("/libxul.so.tmp",false,0),
            stored("downloads",false,0),stored(THIRD,false,0)),GECKO_158,installed);
        assertEquals(Arrays.asList("/libxul.so.tmp","downloads",THIRD),gone);
        // That newer version is installed now: the old engine goes, the new one stays (it's in use).
        assertEquals(Collections.singletonList(GECKO_158),EngineRules.prune(Arrays.asList(stored(GECKO_158,true,500_000),stored(OTHER,true,900_000)),OTHER,installed));
        // Two sent ahead: only the newest waits.
        assertEquals(Collections.singletonList(OTHER),EngineRules.prune(Arrays.asList(stored(GECKO_158,true,1),stored(OTHER,true,installed+10),stored(THIRD,true,installed+20)),GECKO_158,installed));
        // An engine received before this version was installed isn't waiting for anything.
        assertEquals(Collections.singletonList(OTHER),EngineRules.prune(Arrays.asList(stored(GECKO_158,true,1),stored(OTHER,true,installed-1)),GECKO_158,installed));
        assertEquals("the one in use stays even half-received: the Mac sends it again",Collections.emptyList(),EngineRules.prune(Collections.singletonList(stored(GECKO_158,false,0)),GECKO_158,installed));
        assertEquals("with the engine inside the APK, one sent ahead still waits",Collections.singletonList(GECKO_158),
            EngineRules.prune(Arrays.asList(stored(GECKO_158,true,installed+1),stored(OTHER,true,installed+2)),null,installed));
        assertTrue(EngineRules.prune(Collections.emptyList(),GECKO_158,installed).isEmpty());
    }

    @Test public void anEngineFromTheMacReplacesOnlyWhatItShould(){
        List<String> both=Arrays.asList(GECKO_158,OTHER);
        assertTrue("already here and checked: answered at once",EngineRules.have(OTHER,both));
        assertFalse(EngineRules.have(THIRD,both));assertFalse(EngineRules.have("../x",both));assertFalse(EngineRules.have(OTHER,null));
        assertEquals("the one in use is sent again: only its leftovers go, the one waiting stays",Collections.singletonList(GECKO_158),EngineRules.replaced(GECKO_158,GECKO_158,both));
        assertEquals("another sent ahead: the one waiting goes, the one in use stays",Collections.singletonList(OTHER),EngineRules.replaced(THIRD,GECKO_158,both));
        assertEquals(Arrays.asList(GECKO_158,THIRD),EngineRules.replaced(THIRD,OTHER,Arrays.asList(GECKO_158,THIRD)));
        assertEquals("with the engine inside the APK nothing is in use",both,EngineRules.replaced(THIRD,null,both));
        assertTrue(EngineRules.replaced(OTHER,GECKO_158,Collections.singletonList(GECKO_158)).isEmpty());
    }

    @Test public void anEngineIsStoredOnlyWithRoomToSpare(){
        assertTrue(EngineRules.accept(GECKO_158,GECKO_158_BYTES,GECKO_158_BYTES+EngineRules.SPARE,0).ok());
        UpdateRules.Verdict tight=EngineRules.accept(GECKO_158,GECKO_158_BYTES,GECKO_158_BYTES+EngineRules.SPARE-1,0);
        assertEquals(507,tight.status);assertTrue(tight.why,tight.why.contains("211 MB") && tight.why.contains("Free about 1 MB more"));
        assertTrue("what it replaces counts as room",EngineRules.accept(GECKO_158,GECKO_158_BYTES,100*MB,GECKO_158_BYTES).ok());
        assertEquals(400,EngineRules.accept("nope",GECKO_158_BYTES,10_000*MB,0).status);
        assertEquals(400,EngineRules.accept(GECKO_158.toUpperCase(Locale.ROOT),GECKO_158_BYTES,10_000*MB,0).status);
        assertEquals(400,EngineRules.accept(GECKO_158,0,10_000*MB,0).status);
        assertEquals(413,EngineRules.accept(GECKO_158,EngineRules.MAX_ENGINE+1,10_000*MB,0).status);
    }

    @Test public void anUpdateNeedsLessThanHalfTheRoomWithoutTheEngine(){
        // Measured: a 108.7 MB APK with 177.3 MB of libraries, libxul.so (146.7 MB) among them.
        long apk=(long)(108.7*MB),libs=(long)(177.3*MB);
        long before=EngineRules.pushRoom(0,apk,libs);
        assertEquals(apk+apk+2*libs+UpdateRules.INSTALL_SLACK,before);
        assertTrue("about 588 MB: more than the bike's 532",before>580*MB && before>532*MB);
        // libxul.so leaves the APK (62.2 MB of it, packed) and its libraries.
        long slimApk=apk-(long)(62.2*MB),slimLibs=libs-GECKO_158_BYTES;
        long after=EngineRules.pushRoom(0,slimApk,slimLibs);
        assertTrue("an update alone: about 171 MB",after<180*MB);
        assertTrue("the first time, the engine goes too: still under the bike's 532 MB",EngineRules.pushRoom(GECKO_158_BYTES,slimApk,slimLibs)<532*MB);
        assertEquals("the engine alone keeps its spare",GECKO_158_BYTES+EngineRules.SPARE,EngineRules.pushRoom(GECKO_158_BYTES,0,0));
        assertEquals(0,EngineRules.pushRoom(0,0,0));
    }

    @Test public void statusSaysWhatThisVersionNeedsAndWhatsHere(){
        EngineRules.Need n=new EngineRules.Need(GECKO_158,GECKO_158_BYTES,75,"1.2.0");
        Map<String,Object> s=EngineRules.status(n,false,Arrays.asList(OTHER,GECKO_158),2*GECKO_158_BYTES);
        assertEquals(GECKO_158,s.get("sha256"));assertEquals(GECKO_158_BYTES,s.get("bytes"));assertEquals(false,s.get("inApk"));assertEquals(false,s.get("ready"));
        assertEquals("sorted",Arrays.asList(OTHER,GECKO_158),s.get("have"));assertEquals(2*GECKO_158_BYTES,s.get("storedBytes"));
        Map<String,Object> inside=EngineRules.status(null,true,Collections.emptyList(),0);
        assertNull(inside.get("sha256"));assertEquals(true,inside.get("inApk"));assertEquals(true,inside.get("ready"));
        assertEquals("{\"sha256\":null,\"bytes\":null,\"inApk\":true,\"ready\":true,\"have\":[],\"storedBytes\":0}",Json.stringify(inside));
    }
}
