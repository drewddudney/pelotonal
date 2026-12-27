package app.homegym.bike;
import java.util.*;

/**
 * watch-link.log's rate limit: one line per key (a watch and a characteristic, or a drop reason) every interval, saying how
 * many events it stands for. The first event logs straight away; later ones are counted until the interval has passed.
 * Pure; JVM-tested.
 */
final class LinkTally {
    private final long everyMs;
    /** key → {when the last line was written, events since then, events in all}. */
    private final Map<String,long[]> seen=new HashMap<>();
    LinkTally(long everyMs){this.everyMs=everyMs;}
    /** Counts one event. Returns how many events a line written now stands for (1 or more), or 0 when it's only counted. */
    synchronized int count(String key,long now){
        long[] s=seen.get(key);
        if(s==null){seen.put(key,new long[]{now,0,1});return 1;}
        s[1]++;s[2]++;
        if(now-s[0]<everyMs)return 0;
        int n=(int)s[1];s[0]=now;s[1]=0;return n;
    }
    /** Forgets the keys that start with the prefix (a watch that disconnected) and returns how many events they counted in all. */
    synchronized long forget(String prefix){
        long total=0;
        for(Iterator<Map.Entry<String,long[]>> it=seen.entrySet().iterator();it.hasNext();){
            Map.Entry<String,long[]> e=it.next();if(!e.getKey().startsWith(prefix))continue;total+=e.getValue()[2];it.remove();
        }
        return total;
    }
}
