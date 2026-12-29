package app.homegym;

import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.Log;

import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Asks the home server what somebody did on all machines this week. Only Home shows it, beside the lifts it knows itself, so trouble is not
 *  worth a word: the last answer stays, or there is none.
 *  Main thread only; the network is on "week". */
final class WeekDesk {
    interface Answer {void ready(GymWeek now);}
    private static final long GLANCE_MS=5*60000;
    private static final Handler UI=new Handler(Looper.getMainLooper());
    private static final ExecutorService WORK=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"week");t.setDaemon(true);return t;});
    private static final Map<String,GymWeek> known=new HashMap<>();
    private static final Map<String,Long> next=new HashMap<>();
    private WeekDesk(){}

    /** What the server said last, null = nothing yet. */
    static GymWeek known(String uid){return known.get(uid);}
    /** An answer of a few minutes ago is good enough. A server without it is asked again after an hour. */
    static void glance(Household.Member who,Answer answer) {
        long now=SystemClock.elapsedRealtime();
        Long due=next.get(who.uid);
        if(due!=null && now<due)return;
        next.put(who.uid,now+GLANCE_MS);
        WORK.execute(()->{
            // In a snapshot, like the question for the people: a "no" counts only from the home server, not from the copy on this trainer.
            try(HouseholdRoute.Snapshot own=new HouseholdRoute.Snapshot(true);PiClient p=PiClient.owner(who.profileId,who.uid)) {
                GymWeek week=GymWeek.read(p.week());
                if(week!=null)UI.post(()->{known.put(who.uid,week);answer.ready(week);});
            } catch(PiClient.HttpError no) {
                UI.post(()->next.put(who.uid,now+PeopleList.HOUR));
            } catch(Exception away){Log.i("GymLink","week: "+away.getClass().getSimpleName());}
        });
    }
}
