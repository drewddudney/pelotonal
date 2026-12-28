package app.homegym;

import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Asks the home server about friends in other homes and tells it what somebody wants. This app never talks to the internet itself.
 *  Main thread only; the network is on "friends". */
final class FriendsDesk {
    /** why "" = it worked. now is the last page that is known, null = none. */
    interface Answer {void ready(Friends now,String why);}
    interface Want {JSONObject with(PiClient p) throws IOException,JSONException;}

    static final String AWAY="Your home server does not answer.",OLD="Your home server is older than this page. Update the server first.";
    private static final long GLANCE_MS=5*60000;
    private static final Handler UI=new Handler(Looper.getMainLooper());
    private static final ExecutorService WORK=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"friends");t.setDaemon(true);return t;});
    private static final Map<String,Friends> known=new HashMap<>();
    private static final Map<String,Long> asked=new HashMap<>();
    private FriendsDesk(){}

    /** What this person's page said last, null = not asked yet. */
    static Friends known(String uid){return known.get(uid);}

    static void look(Household.Member who,Answer answer){ask(who,PiClient::friends,"",answer);}
    /** For Home: the answer of a few minutes ago is good enough, and trouble is not worth a word. */
    static void glance(Household.Member who,Answer answer) {
        Long at=asked.get(who.uid);
        if(at!=null && SystemClock.elapsedRealtime()-at<GLANCE_MS)return;
        look(who,answer);
    }
    /** refused: what to say when the server does not want it. */
    static void ask(Household.Member who,Want want,String refused,Answer answer) {
        asked.put(who.uid,SystemClock.elapsedRealtime());
        WORK.execute(()->{
            Friends now=null;
            String why="";
            try(PiClient p=PiClient.owner(who.profileId,who.uid)) {
                now=Friends.read(want.with(p));
            } catch(PiClient.HttpError no) {
                why=no.status==404 && refused.isEmpty()?OLD:no.status<500 && !refused.isEmpty()?refused:AWAY;
            } catch(Exception away) {
                Log.i("GymLink","friends: "+away.getClass().getSimpleName());
                why=AWAY;
            }
            Friends found=now;
            String said=why;
            UI.post(()->{
                if(found!=null)known.put(who.uid,found);
                answer.ready(known.get(who.uid),said);
            });
        });
    }
    /** A shared workout becomes one of the own workouts, on the home server. */
    static void save(Household.Member who,String post,Saved then) {
        WORK.execute(()->{
            String id="",why="";
            try(PiClient p=PiClient.owner(who.profileId,who.uid)) {id=PiClient.identifier(p.saveFriendsWorkout(post).getString("workoutId"));}
            catch(PiClient.HttpError no){why=no.status==400?"This workout has movements that your list does not have.":no.status==404?"This workout is not shared any more.":AWAY;}
            catch(Exception away){why=AWAY;}
            String made=id,said=why;
            UI.post(()->then.saved(made,said));
        });
    }
    interface Saved {void saved(String workoutId,String why);}
    static void seen(Household.Member who) {
        WORK.execute(()->{
            try(PiClient p=PiClient.owner(who.profileId,who.uid)){p.friendsSeen();}
            catch(Exception later){Log.i("GymLink","friends seen: "+later.getClass().getSimpleName());}
        });
    }
}
