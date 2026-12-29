package app.homegym;

import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.json.JSONArray;
import org.json.JSONObject;
import org.junit.Test;

import static org.junit.Assert.*;

/** The pictures of the household: what counts as a list, what stays when something is missing, and how a person without a picture is drawn. */
public class PeopleTest {
    private static final String ONE=hex('a'),TWO=hex('b');
    private static String hex(char c){return new String(new char[64]).replace('\0',c);}
    private static JSONObject photo(Object etag) throws Exception {return new JSONObject().put("etag",etag).put("updatedAt",1451500000123L);}
    private static JSONObject person(String uid,String name,String color,Object photo) throws Exception {
        return new JSONObject().put("id","profile-"+uid).put("nativeUserId",uid).put("name",name).put("initials",name.substring(0,1)).put("color",color).put("photo",photo);
    }
    private static JSONObject list(JSONObject... people) throws Exception {
        return new JSONObject().put("version",1).put("rev","r1").put("palette",new JSONArray()).put("people",new JSONArray(Arrays.asList(people)));
    }
    private static JSONObject two(Object alex,Object sam) throws Exception {return list(person("u-alex","Alex","#4DA3FF",alex),person("u-sam","Sam","#38ef97",sam));}
    private static Set<String> here(String... etags){return new HashSet<>(Arrays.asList(etags));}

    @Test public void theListOfTheServer() throws Exception {
        PeopleList l=PeopleList.read(list(person("u-alex","Alex","#4DA3FF",photo(ONE)),person("u-sam","Sam","#38ef97",JSONObject.NULL),
                person("u-third","Third","#DCFF31",photo(JSONObject.NULL)),new JSONObject().put("id","p4").put("nativeUserId",JSONObject.NULL).put("name","Only rides")));
        assertEquals(3,l.all.size());
        assertEquals("r1",l.rev);
        assertEquals(0xff4da3ff,l.get("u-alex").color);
        assertEquals(0xff38ef97,l.get("u-sam").color);
        assertEquals("A",l.get("u-alex").initials);
        assertEquals(ONE,l.get("u-alex").etag);
        assertNull("nobody ever said",l.get("u-sam").etag);
        assertEquals("none on purpose","",l.get("u-third").etag);
        assertEquals(here(ONE),l.pictures());
        assertNull(l.get("u-nobody"));
    }
    @Test public void lettersFollowTheNameShownEvenBeforeTheNextList() throws Exception {
        PeopleList previous=PeopleList.read(list(person("u-alex","Alex","#4DA3FF",JSONObject.NULL).put("initials","AK")));
        PeopleList.Person saved=previous.get("u-alex");
        assertEquals("AK",PeopleList.initials(saved,"Alex"));
        assertEquals("S",PeopleList.initials(saved,"Sam"));
        assertEquals("SL",PeopleList.initials(saved,"Sam Lee"));
        assertEquals("SL",PeopleList.initials(null,"Sam Lee"));
    }
    @Test public void anOddListIsNone() throws Exception {
        JSONObject good=person("u-alex","Alex","#4DA3FF",photo(ONE));
        for(JSONObject odd:new JSONObject[]{new JSONObject(),list(),list(good).put("version",2),list(good).put("people","all"),list(good,person("u-alex","Sam","#38EF97",JSONObject.NULL)),
                list(good,person("u-sam","Sam","green",JSONObject.NULL)),list(good,person("u-sam","Sam","#38EF9",JSONObject.NULL)),list(good,person("u/sam","Sam","#38EF97",JSONObject.NULL)),
                list(good,person("u-sam"," ","#38EF97",JSONObject.NULL)),list(good,person("u-sam","Sam","#38EF97",photo("abc"))),list(good,person("u-sam","Sam","#38EF97",photo(ONE.toUpperCase()))),
                list(good,person("u-sam","Sam","#38EF97",photo(""))),list(good,person("u-sam","Sam","#38EF97",new JSONObject())),
                list(new JSONObject().put("nativeUserId",JSONObject.NULL))})assertNull(odd.toString(),PeopleList.read(odd));
    }
    @Test public void ourCopyIsReadLikeTheAnswer() throws Exception {
        PeopleList l=PeopleList.read(list(person("u-alex","Alex","#4DA3FF",photo(ONE)),person("u-sam","Sam","#38EF97",JSONObject.NULL),person("u-third","Third","#DCFF31",photo(JSONObject.NULL))));
        PeopleList again=PeopleList.read(new JSONObject(l.write().toString()));
        assertTrue(l.same(again));
        assertEquals("r1",again.rev);
        assertNull(again.get("u-sam").etag);
        assertEquals("",again.get("u-third").etag);
        assertFalse(l.same(null));
    }

    @Test public void aNewPictureTakesThePlaceOfTheOldOneWhenItIsHere() throws Exception {
        PeopleList shown=PeopleList.read(two(photo(ONE),JSONObject.NULL)).over(null,here(ONE)),said=PeopleList.read(two(photo(TWO),JSONObject.NULL));
        PeopleList waiting=said.over(shown,here(ONE));
        assertEquals(ONE,waiting.get("u-alex").etag);
        assertEquals("u-alex",said.missing(here(ONE)).get(0).uid);
        PeopleList then=said.over(waiting,here(ONE,TWO));
        assertEquals(TWO,then.get("u-alex").etag);
        assertTrue(said.missing(here(ONE,TWO)).isEmpty());
    }
    @Test public void onlyAWordFromTheServerTakesAPictureAway() throws Exception {
        PeopleList shown=PeopleList.read(two(photo(ONE),photo(TWO))).over(null,here(ONE,TWO));
        PeopleList silent=PeopleList.read(two(JSONObject.NULL,JSONObject.NULL)).over(shown,here(ONE,TWO));
        assertEquals(ONE,silent.get("u-alex").etag);
        assertEquals(TWO,silent.get("u-sam").etag);
        PeopleList removed=PeopleList.read(two(photo(JSONObject.NULL),JSONObject.NULL)).over(shown,here(ONE,TWO));
        assertEquals("",removed.get("u-alex").etag);
        assertEquals("",PeopleList.read(two(JSONObject.NULL,JSONObject.NULL)).over(removed,here(TWO)).get("u-alex").etag);
        PeopleList gone=PeopleList.read(list(person("u-sam","Sam","#38EF97",JSONObject.NULL))).over(shown,here(ONE,TWO));
        assertNull(gone.get("u-alex"));
        assertEquals(here(TWO),gone.pictures());
    }
    @Test public void aLostFileIsFetchedAgainAndUntilThenThereAreLetters() throws Exception {
        PeopleList said=PeopleList.read(two(photo(ONE),photo(TWO))),shown=said.over(null,here(ONE,TWO));
        PeopleList now=said.over(shown,here(TWO));
        assertNull(now.get("u-alex").etag);
        assertEquals(TWO,now.get("u-sam").etag);
        List<PeopleList.Person> wanted=said.missing(here(TWO));
        assertEquals(1,wanted.size());
        assertEquals("u-alex",wanted.get(0).uid);
        assertNull("a start without the file",said.over(null,here(TWO)).get("u-alex").etag);
    }
    @Test public void whenToAskAgain() {
        assertEquals(60000,PeopleList.pause(200,true));
        assertEquals("nobody there: maybe in a minute",60000,PeopleList.pause(0,false));
        for(int no:new int[]{404,501,503,401,500,200})assertEquals(no+"",3600000,PeopleList.pause(no,false));
    }
    @Test public void anotherNameOrColourIsNewsForTheHousehold() throws Exception {
        PeopleList l=PeopleList.read(two(JSONObject.NULL,JSONObject.NULL));
        assertFalse(l.differs(Arrays.asList(member("u-alex","Alex",0xff4da3ff),member("u-sam","Sam",0xff38ef97),member("u-nobody","Nobody",0xff123456))));
        assertFalse("without a colour of her own",l.differs(Collections.singletonList(member("u-alex","Alex",0))));
        assertTrue(l.differs(Collections.singletonList(member("u-alex","Alex",0xff50a5ff))));
        assertTrue(l.differs(Collections.singletonList(member("u-sam","Samuel",0xff38ef97))));
    }
    private static Household.Member member(String uid,String name,int color) {
        return new Household.Member("profile-"+uid,uid,name,color,new JSONObject(),Collections.<Model.Plan>emptyList(),Collections.<Model.Record>emptyList());
    }

    @Test public void theLettersOfAName() {
        assertEquals("A",PeopleList.initials("Alex"));
        assertEquals("AL",PeopleList.initials("Alex Ann Lee"));
        assertEquals("SO",PeopleList.initials("  sam   o’lee "));
        assertEquals("ÉS",PeopleList.initials("élan sam"));
        assertEquals("ÉS",PeopleList.initials("e\u0301lan sam"));
        assertEquals("AK",PeopleList.initials("(Alex) \uD83D\uDE80kay &"));
        assertEquals("S",PeopleList.initials("ßam"));
        assertEquals("7",PeopleList.initials("7"));
        assertEquals("\uD83D\uDE80",PeopleList.initials(" \uD83D\uDE80! "));
        assertEquals("",PeopleList.initials(" "));
    }
    @Test public void theLettersOfTheServerCountWhenThereAreAny() throws Exception {
        assertEquals("AK",PeopleList.read(list(person("u-alex","Alex","#4DA3FF",JSONObject.NULL).put("initials","AK"))).get("u-alex").initials);
        for(Object odd:new Object[]{""," ",JSONObject.NULL,"Alexander"})
            assertEquals("AK",PeopleList.read(list(person("u-alex","Alex Kay","#4DA3FF",JSONObject.NULL).put("initials",odd))).get("u-alex").initials);
        JSONObject without=person("u-alex","Alex Kay","#4DA3FF",JSONObject.NULL);
        without.remove("initials");
        assertEquals("AK",PeopleList.read(list(without)).get("u-alex").initials);
    }
    @Test public void aPictureIsKnownByItsHash() {
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",PeopleList.hash("abc".getBytes()));
    }

    @Test public void theInkOnEveryColour() {
        boolean[] dark={true,true,false,false,true,true,false,true};       // lime, mint, blue, violet, pink, orange, red, gold
        for(int i=0;i<dark.length;i++)assertEquals(ProfileCreator.SWATCHES[i],dark[i]?0xff0d0f12:0xffffffff,GymScreen.ink(ProfileCreator.COLORS[i]));
        assertEquals(0xffffffff,GymScreen.ink(0xff4da3ff));
        assertEquals(0xffffffff,GymScreen.ink(0xff9b7bff));
        assertEquals(0xff0d0f12,GymScreen.ink(0xffffffff));
        assertEquals(0xffffffff,GymScreen.ink(0xff000000));
        assertEquals("what shines through is dark",0xffffffff,GymScreen.ink(0x24ffffff));
    }
    @Test public void theNearestOfTheEight() {
        for(int i=0;i<8;i++)assertEquals(i,ProfileCreator.nearest(ProfileCreator.COLORS[i]));
        assertEquals("Blue",ProfileCreator.SWATCHES[ProfileCreator.nearest(0xff4da3ff)]);
        assertEquals("Violet",ProfileCreator.SWATCHES[ProfileCreator.nearest(0xff9b7bff)]);
        assertEquals("exactly 20",3,ProfileCreator.nearest(0xff9878ff-(20<<8)));
        assertEquals("21 is another colour",-1,ProfileCreator.nearest(0xff9878ff-(21<<8)));
        for(int other:new int[]{0xff000000,0xffffffff,0xff35bba4,Guest.COLOR})assertEquals(-1,ProfileCreator.nearest(other));
    }
}
