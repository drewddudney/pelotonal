package app.homegym;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.LinkedBlockingDeque;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;

/** A bounded queue for pictures and clips. A shelf that scrolls fast asks for more than it can show: the newest wish, which is on the screen,
 *  comes first, and the oldest one makes room. Whoever is pushed out hears of it: his tile may be on the screen again. */
final class PictureQueue {
    private static final class Wish implements Runnable {
        final Runnable work,dropped;
        Wish(Runnable work,Runnable dropped){this.work=work;this.dropped=dropped;}
        @Override public void run(){work.run();}
    }
    private static final class Newest extends LinkedBlockingDeque<Runnable> {
        Newest(int most){super(most);}
        @Override public boolean offer(Runnable wish){return offerFirst(wish);}
    }
    private PictureQueue(){}

    static ExecutorService of(int workers,int queue) {
        ThreadPoolExecutor pool=new ThreadPoolExecutor(workers,workers,30,TimeUnit.SECONDS,new Newest(queue),(newest,full)->{
            if(full.isShutdown())return;
            Runnable oldest=((Newest)full.getQueue()).pollLast();
            if(oldest instanceof Wish)((Wish)oldest).dropped.run();
            full.execute(newest);
        });
        pool.allowCoreThreadTimeOut(true);
        return pool;
    }
    /** dropped: runs at once on the thread of the wish that came last, instead of work. */
    static Runnable wish(Runnable work,Runnable dropped){return new Wish(work,dropped);}
}
