package app.homegym;

import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.Map;

/** Which tiles hold a picture, the oldest first. A long shelf keeps every tile it was ever scrolled past, and all their pictures together are
 *  more than the memory of the app. Above the limit the oldest ones out of sight give theirs back. For one thread. */
final class PicturesHeld<T> {
    interface Shelf<T> {
        boolean inSight(T tile);
        void release(T tile);
    }
    private final long most;
    private final Shelf<T> shelf;
    private final Map<T,Integer> tiles=new LinkedHashMap<>();
    private long bytes;
    PicturesHeld(long most,Shelf<T> shelf){this.most=most;this.shelf=shelf;}

    void hold(T tile,int size) {
        forget(tile);
        tiles.put(tile,size);
        bytes+=size;
        for(Iterator<Map.Entry<T,Integer>> all=tiles.entrySet().iterator();bytes>most && all.hasNext();) {
            Map.Entry<T,Integer> one=all.next();
            if(one.getKey()==tile || shelf.inSight(one.getKey()))continue;
            all.remove();
            bytes-=one.getValue();
            shelf.release(one.getKey());
        }
    }
    void forget(T tile) {
        Integer size=tiles.remove(tile);
        if(size!=null)bytes-=size;
    }
    long bytes(){return bytes;}
}
