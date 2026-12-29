package app.homegym.bike;

import java.util.*;
import java.util.regex.Pattern;

/**
 * Scenic rides (ScenicActivity): a first-person cycling video on YouTube whose playback speed follows the rider's pedaling.
 * The rules, free of Android so they can be tested: cadence → the video's playbackRate, smoothing and the gentle stop, each
 * rider's calibrated "1×" cadence, YouTube links, and the curated chooser.
 *
 * Cadence drives the speed, not relative power:
 * - Legs turning faster move the road faster, whatever the resistance. That's what makes it feel like riding through it.
 * - Resistance belongs to the rider's knob and, when it's on, Auto resistance (another part of the app). Power moves with every
 *   resistance change, so a power mapping would speed the scenery up or slow it down when Auto changed a target, without the
 *   rider changing anything.
 * - Cadence is the Bike+'s direct reading, and "my normal cadence" is one number a rider knows; a "normal power" drifts with
 *   resistance and fitness.
 * No fresh reading counts as not pedaling: nothing is assumed, and the video glides to a stop.
 */
final class ScenicRules {
    private ScenicRules(){}
    /** Each rider's "1×" cadence: the speed they normally spin at, which plays the video at its own speed. */
    static final int DEFAULT_BASE=80,MIN_BASE=50,MAX_BASE=120,BASE_STEP=5;
    /** Under this cadence the rider has stopped (auto-start counts pedaling from 20 rpm; a slow last turn coasts). */
    static final double STOP_RPM=25;
    /** The slowest the video plays while the rider is moving, and the fastest. Stopping glides down to MIN_RATE, then pauses. */
    static final double MIN_RATE=0.3,MAX_RATE=2.0;
    /** Smoothing: the speed eases toward its target with this time constant (s), never faster than these many × per second. */
    static final double TAU_S=1.2,SLEW_UP=0.6,SLEW_DOWN=0.5;

    static int clampBase(int rpm){return Math.max(MIN_BASE,Math.min(MAX_BASE,rpm));}
    /** One step of the calibration control, kept on whole multiples of BASE_STEP. */
    static int stepBase(int base,int direction){
        int b=clampBase(base);int snapped=direction>0?(b/BASE_STEP+1)*BASE_STEP:((b+BASE_STEP-1)/BASE_STEP-1)*BASE_STEP;
        return clampBase(snapped);
    }
    /**
     * The speed this cadence asks for: (cadence ÷ the rider's 1× cadence)², kept between MIN_RATE and MAX_RATE; 0 when stopped.
     * Squared so both ends of the brief land: 70% of your 1× cadence (easy spinning, 56 rpm for 80) plays about 0.5×, 140%
     * (all-out, 112 rpm) about 2×, with 1× at your normal cadence.
     */
    static double target(boolean fresh,double cadence,int base){
        if(!fresh || !Double.isFinite(cadence) || cadence<STOP_RPM)return 0;
        double r=cadence/clampBase(base);
        return Math.max(MIN_RATE,Math.min(MAX_RATE,r*r));
    }
    /** The cadence that plays this speed (for "2× at 113 rpm"). */
    static int cadenceFor(double rate,int base){return (int)Math.round(clampBase(base)*Math.sqrt(Math.max(0,rate)));}
    /** The speed as the page is told it: 0.05 steps, 0 when stopped. */
    static double quantize(double rate){return rate<=0?0:Math.max(MIN_RATE,Math.min(MAX_RATE,Math.round(rate*20)/20.0));}
    /** The HUD's speed: "1.2×"; "0×" when stopped. */
    static String label(double rate){return rate<=0?"0×":String.format(Locale.US,"%.1f×",rate);}

    /** The speed over time: eased toward the cadence's target, gliding to a stop and starting gently again. */
    static final class Follower {
        private double rate;private boolean moving;private long last=-1;
        /**
         * The smoothed speed after a reading at {@code now} (monotonic ms); 0 while stopped, when the video is paused. Moving off
         * from a stop starts at MIN_RATE and eases up; stopping (or readings stopping) glides down at SLEW_DOWN, then pauses.
         */
        double step(long now,boolean fresh,double cadence,int base){
            double dt=last<0?0:Math.max(0,Math.min(1000,now-last))/1000.0;last=now;
            double target=target(fresh,cadence,base);
            if(!moving){
                if(target<=0)return 0;
                moving=true;rate=MIN_RATE;return rate;
            }
            if(target<=0){
                rate-=SLEW_DOWN*dt;
                if(rate<=MIN_RATE){moving=false;rate=0;}
                return rate;
            }
            double eased=(target-rate)*(1-Math.exp(-dt/TAU_S));
            rate+=Math.max(-SLEW_DOWN*dt,Math.min(SLEW_UP*dt,eased));
            return rate;
        }
        /** Stops at once (the rider changed, the ride was reset): the next pedaling starts gently again. */
        void stop(){moving=false;rate=0;}
    }

    /** "Match my pedaling": the average of the last 20 s of steady pedaling becomes the rider's 1× cadence. */
    static final class Calibrator {
        static final long WINDOW_MS=20000,NEED_MS=10000;static final double LOWEST=40,HIGHEST=160;
        private final ArrayDeque<double[]> samples=new ArrayDeque<>();
        /** A reading. A stop, a gap in readings or a change of pace (over 12% from the average so far) starts the count again. */
        void add(long now,boolean fresh,double cadence){
            if(!fresh || !Double.isFinite(cadence) || cadence<LOWEST || cadence>HIGHEST){samples.clear();return;}
            if(!samples.isEmpty() && now-samples.peekLast()[0]>3000)samples.clear();
            if(!samples.isEmpty()){double sum=0;for(double[] s:samples)sum+=s[1];double mean=sum/samples.size();if(Math.abs(cadence-mean)>Math.max(8,mean*0.12))samples.clear();}
            samples.addLast(new double[]{now,cadence});
            while(now-samples.peekFirst()[0]>WINDOW_MS)samples.removeFirst();
        }
        /** How long the rider has pedaled steadily (ms, up to the window). */
        long steadyMs(){return samples.size()<2?0:(long)(samples.peekLast()[0]-samples.peekFirst()[0]);}
        /** The suggested 1× cadence (whole rpm, within MIN_BASE..MAX_BASE), or -1 until there's 10 s of steady pedaling. */
        int suggestion(){
            if(steadyMs()<NEED_MS)return -1;
            double sum=0;for(double[] s:samples)sum+=s[1];
            return clampBase((int)Math.round(sum/samples.size()));
        }
    }

    // ---------------------------------------------------------------- YouTube links
    private static final Pattern ID=Pattern.compile("[A-Za-z0-9_-]{11}");
    private static final String[] HOSTS={"youtube.com","youtube-nocookie.com"};
    /** The video ID in a YouTube link (watch?v=, youtu.be/, /shorts/, /embed/, /live/; www., m. and music. too), or a bare ID; null otherwise. */
    static String videoId(String link){
        if(link==null)return null;String t=link.trim();
        if(ID.matcher(t).matches())return t;
        if(!t.contains("://"))t="https://"+t;
        if(!t.regionMatches(true,0,"https://",0,8) && !t.regionMatches(true,0,"http://",0,7))return null;
        String host=WatchResume.host(t),path=WatchResume.path(t),id=null;
        if(host.equals("youtu.be") || host.equals("www.youtu.be"))id=segment(path,1);
        else if(WatchResume.owns(host,HOSTS)){
            if(path.equals("/watch") || path.equals("/watch/"))id=WatchResume.param(t,"v");
            else for(String p:new String[]{"/shorts/","/embed/","/live/","/v/"})if(path.startsWith(p))id=segment(path,p.length());
        }
        return id!=null && ID.matcher(id).matches()?id:null;
    }
    private static String segment(String path,int from){if(from>path.length())return null;int e=path.indexOf('/',from);return path.substring(from,e<0?path.length():e);}
    /** A video's page on YouTube's mobile site (as Watch mode opens YouTube), starting where the rider left off (YouTube's own t=). */
    static String watchUrl(String id,double startSeconds){return WatchResume.withStart("https://m.youtube.com/watch?v="+id,(long)Math.max(0,startSeconds));}
    static String searchUrl(String query){
        try{return "https://m.youtube.com/results?search_query="+java.net.URLEncoder.encode(query==null?"":query.trim(),"UTF-8");}
        catch(java.io.UnsupportedEncodingException e){throw new AssertionError(e);}
    }
    /** A video page: where the speed follows the pedaling (search results and the rest are just browsing). */
    static boolean videoPage(String url){return url!=null && WatchResume.watchPage(url) && WatchResume.owns(WatchResume.host(url),HOSTS) && videoId(url)!=null;}
    /** Where to pick up a remembered video: its position, unless that's under 10 s, past its end or within 20 s of it (start over). */
    static double resumeAt(double position,double length){
        if(!(length>0) || !Double.isFinite(length) || length>WatchResume.MAX_SECONDS || !(position>=10) || position>length-20)return 0;
        return position;
    }
    /** The page title as the video's name ("Grimsel Pass Climb", not "Grimsel Pass Climb - YouTube"); "" when there's none. */
    static String videoTitle(String pageTitle){String t=WatchResume.label(pageTitle,"YouTube");return t.equalsIgnoreCase("YouTube")?"":t;}
    /** The ride's title, as History shows it: "Scenic · <video title>", or "Scenic ride" while the video's name isn't known. */
    static String rideTitle(String videoTitle){
        String t=videoTitle==null?"":videoTitle.replaceAll("\\s+"," ").trim();
        if(t.isEmpty())return "Scenic ride";
        return "Scenic · "+(t.length()>90?t.substring(0,90).trim()+"…":t);
    }

    // ---------------------------------------------------------------- the curated chooser
    static final class Video {
        final String id,title,channel;final int seconds;
        Video(String id,String title,String channel,int seconds){this.id=id;this.title=title;this.channel=channel;this.seconds=seconds;}
        String length(){int m=Math.round(seconds/60f);return m>=60?(m/60)+" h"+(m%60>0?" "+m%60+" min":""):m+" min";}
    }
    static final class Category {
        final String id,name,blurb,query;final int color;final Video[] videos;
        Category(String id,String name,String blurb,String query,int color,Video... videos){this.id=id;this.name=name;this.blurb=blurb;this.query=query;this.color=color;this.videos=videos;}
    }
    /**
     * Each category is a YouTube search plus two first-person rides. Every ID was checked: YouTube's oEmbed
     * answered with its title and channel, the watch page said playable, embeddable and not live, and frames from inside each video
     * showed a rider's-eye ride. Videos can disappear; the search always works.
     */
    static final Category[] CATEGORIES={
        new Category("mountains","Mountains","Alps and Dolomites","first person cycling alps climb 4k virtual ride",0xff5b8def,
            new Video("gMZDCy-KbzM","Passo di Valparola, Dolomites","Virtual Cycling Videos",3600),
            new Video("VY6DJOkGBXw","Stelvio Pass, Italian Alps","Virtual Treadmill Journeys",9400)),
        new Category("cities","Cities","Paris and Amsterdam","first person cycling paris city ride 4k virtual ride",0xffffb02e,
            new Video("FOwVP4c3TtA","Paris along the Seine","marusmedia",4814),
            new Video("bBicgejbucA","Amsterdam’s historic center","LANDSCAPES",2319)),
        new Category("coast","Coast","Seaside roads","virtual cycling coastal road ride 4k pov",0xff22c7d6,
            new Video("UTp5U7MgTiw","Venice Beach to Pacific Palisades","Wind Walk Travel Videos",3053),
            new Video("oAcHtmUfufA","Istria’s coast, Croatia","Virtual Cycling Workouts",4794)),
        new Category("forest","Forest","Redwood gravel","virtual cycling gravel forest ride 4k pov",0xff31d07c,
            new Video("RJGzN3pZTY0","Redwoods gravel, early morning","Joy Rider",3646),
            new Video("jurigaMKxgI","Forest gravel trail, no talking","AS Scenic Routes",2140)),
        new Category("night","Night rides","Tokyo and New York","night cycling pov tokyo bike ride 4k",0xffb38cff,
            new Video("RC6A_3FkntQ","Tokyo Station to Shinjuku","NIPPON WANDERING TV",3219),
            new Video("8eiWwgcG4zc","New York, Upper West Side","vertigo only",2116)),
    };
    static Video curated(String id){for(Category c:CATEGORIES)for(Video v:c.videos)if(v.id.equals(id))return v;return null;}
    /** What a remembered video is called: a route of ours as the chooser has it, any other as its own page did. */
    static String name(String id,String saved){Video ours=curated(id);return ours!=null?ours.title:saved==null?"":saved;}

    // ---------------------------------------------------------------- the page
    /**
     * YouTube quality names, smallest first: Scenic asks for "large" (480p) full screen, "medium" (360p) in the box, less when
     * memory runs short. The page itself is driven by the ridebridge extension's scenic.tick (assets/ridebridge/scenic.js).
     */
    static final String[] QUALITIES={"tiny","small","medium","large"};
    static String quality(boolean box,int memoryLevel){int q=box?2:3;q=Math.max(0,q-memoryLevel);return QUALITIES[q];}
}
