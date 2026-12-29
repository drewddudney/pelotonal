package app.homegym;

import static org.junit.Assert.*;
import org.junit.Before;
import org.junit.Test;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.Queue;
import java.util.TreeMap;

/** Who keeps the motor from us: a training app that is switched on, and an Android that does not say. */
public class HouseholdOutTest {
    private static final String ME="app.homegym",OTHER="org.example.gym",OLDER="app.homegym.older";
    private static final String[] NAMED={OTHER,HouseholdOut.MAKER};
    /** Installed apps, true = switched on. */
    private final Map<String,Boolean> there=new TreeMap<>();
    private final Queue<Runnable> beside=new ArrayDeque<>();
    private boolean silent,mute;
    private int lists;
    private long now=1000;
    private final HouseholdOut.Apps apps=new HouseholdOut.Apps() {
        @Override public boolean on(String app) {
            if(mute)throw new RuntimeException("Package manager has died");
            return Boolean.TRUE.equals(there.get(app));
        }
        @Override public List<String> installed() {
            lists++;
            if(silent)throw new RuntimeException("Package manager has died");
            return new ArrayList<>(there.keySet());
        }
    };
    private String ask(){return HouseholdOut.blocker(apps,ME,NAMED,now,beside::add);}
    private void later(){now+=HouseholdOut.LIST_MS;}
    @Before public void alone(){HouseholdOut.forget();there.put(ME,true);there.put("com.example.clock",true);}

    @Test public void aloneItGoesOn(){assertEquals("",ask());}
    @Test public void theNamedOnes() {
        for(String app:NAMED) {
            there.put(app,true);assertEquals(app,HouseholdOut.ON,ask());
            there.put(app,false);assertEquals(app,"",ask());
            there.remove(app);assertEquals(app,"",ask());
        }
    }
    /** The permit need not name another build of this app. */
    @Test public void theFamily() {
        there.put(OLDER,true);assertEquals(HouseholdOut.ON,ask());
        there.put(OLDER,false);assertEquals("",ask());
        there.put(OLDER,true);assertEquals("switched on again counts at once",HouseholdOut.ON,ask());
        there.remove(OLDER);assertEquals("",ask());
    }
    @Test public void onlyTheFamily() {
        for(String app:new String[]{"app.homegymnast","app.homegymother.x","org.app.homegym.x","app.homegy"})there.put(app,true);
        assertEquals("",ask());
    }
    /** A build with a longer id is no other app for itself. */
    @Test public void nobodyKeepsItselfOut() {
        there.put(OLDER,true);
        assertEquals("",HouseholdOut.blocker(apps,OLDER,NAMED,now,beside::add));
    }
    @Test public void withoutAnAnswerNobodyGoesOn() {
        silent=true;assertEquals(HouseholdOut.UNKNOWN,ask());
        there.put(HouseholdOut.MAKER,true);assertEquals(HouseholdOut.ON,ask());
        there.remove(HouseholdOut.MAKER);assertEquals(HouseholdOut.UNKNOWN,ask());
        silent=false;assertEquals("asked again at once","",ask());
        mute=true;assertEquals(HouseholdOut.UNKNOWN,ask());
        mute=false;assertEquals("",ask());
    }
    /** An empty list, or half of one, says nothing about anybody. */
    @Test public void aListWithoutUsIsNone() {
        there.remove(ME);assertEquals(HouseholdOut.UNKNOWN,ask());
        there.clear();assertEquals(HouseholdOut.UNKNOWN,ask());
        assertEquals(HouseholdOut.UNKNOWN,HouseholdOut.blocker(new HouseholdOut.Apps() {
            @Override public boolean on(String app){return false;}
            @Override public List<String> installed(){return null;}
        },ME,NAMED,now,beside::add));
    }
    /** This is asked every second, by the thread that sends to the motor. */
    @Test public void theListIsRenewedBesideTheWork() {
        for(int i=0;i<5;i++)assertEquals("",ask());
        assertEquals(1,lists);
        there.put(OLDER,true);later();
        assertEquals("",ask());ask();
        assertEquals("one at a time",Arrays.asList(1,1),Arrays.asList(beside.size(),lists));
        beside.remove().run();
        assertEquals(HouseholdOut.ON,ask());
        there.put(OLDER,false);assertEquals("",ask());
        later();silent=true;ask();beside.remove().run();
        assertEquals("a list that does not come any more",HouseholdOut.UNKNOWN,ask());
        silent=false;assertEquals("",ask());
    }
}
