package app.homegym.bike;

import java.util.*;

/**
 * Watch mode's memory rules, free of Android so they can be tested: which pages may be remembered, how YouTube is
 * told where to start, and when a restored show is moved back to where the rider left it.
 */
final class WatchResume {
    private WatchResume(){}
    enum Step {WAIT,SEEK,DONE}
    static final long KEEP_MS=30L*24*3600*1000;
    /** Longer (or endless) videos are live TV, whose position means nothing next time. */
    static final double MAX_SECONDS=6*3600;
    // Sign-in, account and profile pages are never remembered; nor is anything that looks like it carries a secret.
    private static final Set<String> PRIVATE_PATHS=new HashSet<>(Arrays.asList("login","log-in","signin","sign-in","signup","sign-up","logout","log-out","signout","sign-out",
        "account","accounts","my-account","identity","password","oauth","auth","authorize","register","subscribe","welcome","profiles","select-profile","edit-profile"));
    private static final Set<String> PRIVATE_HOSTS=new HashSet<>(Arrays.asList("auth","login","signin","accounts","account","id","identity"));
    private static final String[] PRIVATE_WORDS={"accounts.google","token","password","passwd","secret","code=","session"};

    /** Lower-case host of an absolute URL; "" when there is none or it carries user info. */
    static String host(String url){
        int s=url==null?-1:url.indexOf("://");if(s<0)return "";
        int e=s+3;while(e<url.length() && "/?#".indexOf(url.charAt(e))<0)e++;
        String h=url.substring(s+3,e);if(h.indexOf('@')>=0)return "";
        int port=h.indexOf(':');return (port<0?h:h.substring(0,port)).toLowerCase(Locale.ROOT);
    }
    static String path(String url){
        int s=url==null?-1:url.indexOf("://");if(s<0)return "";
        int b=s+3;while(b<url.length() && "/?#".indexOf(url.charAt(b))<0)b++;
        int e=b;while(e<url.length() && "?#".indexOf(url.charAt(e))<0)e++;
        return url.substring(b,e);
    }
    /** A query parameter's raw value, or null. */
    static String param(String url,String name){
        int q=url==null?-1:url.indexOf('?');if(q<0)return null;
        int h=url.indexOf('#',q);
        for(String p:url.substring(q+1,h<0?url.length():h).split("&"))if(p.startsWith(name+"="))return p.substring(name.length()+1);else if(p.equals(name))return "";
        return null;
    }
    static boolean owns(String host,String[] hosts){
        if(host==null || host.isEmpty())return false;host=host.toLowerCase(Locale.ROOT);
        for(String h:hosts)if(host.equals(h)||host.endsWith("."+h))return true;return false;
    }
    /** An https page on the service's own sites that isn't sign-in, account or profile related. */
    static boolean rememberable(String url,String[] hosts){
        if(url==null || url.length()>2048 || !url.regionMatches(true,0,"https://",0,8))return false;
        String h=host(url);if(!owns(h,hosts) || PRIVATE_HOSTS.contains(h.split("\\.")[0]))return false;
        String lower=url.toLowerCase(Locale.ROOT);for(String w:PRIVATE_WORDS)if(lower.contains(w))return false;
        for(String segment:path(lower).split("/"))if(PRIVATE_PATHS.contains(segment))return false;
        return true;
    }
    /** A service's front page: nothing to continue. */
    static boolean home(String url){String p=path(url);return p.isEmpty() || p.equals("/") || p.equals("/home") || p.equals("/hub/home") || p.equals("/browse");}
    static String clean(String url){int h=url.indexOf('#');return h<0?url:url.substring(0,h);}
    static boolean watchPage(String url){String p=path(url);return p.equals("/watch") || p.startsWith("/watch/");}
    /** Sets YouTube's own start time ({@code t=95s}), replacing any earlier one; under 10 s just removes it. */
    static String withStart(String url,long seconds){
        int h=url.indexOf('#');String fragment=h<0?"":url.substring(h),base=h<0?url:url.substring(0,h);
        int q=base.indexOf('?');StringBuilder query=new StringBuilder();
        if(q>=0)for(String p:base.substring(q+1).split("&"))if(!p.isEmpty() && !p.equals("t") && !p.startsWith("t="))query.append(query.length()==0?"":"&").append(p);
        if(seconds>=10)query.append(query.length()==0?"":"&").append("t=").append(seconds).append('s');
        return (q<0?base:base.substring(0,q))+(query.length()==0?"":"?"+query)+fragment;
    }
    /** The same show page, ignoring www./m., a trailing slash and anything but YouTube's video id. */
    static boolean samePage(String a,String b){
        if(a==null || b==null || host(a).isEmpty())return false;
        return site(host(a)).equals(site(host(b))) && trim(path(a)).equals(trim(path(b))) && Objects.equals(param(a,"v"),param(b,"v"));
    }
    private static String site(String h){return h.startsWith("www.")?h.substring(4):h.startsWith("m.")?h.substring(2):h;}
    private static String trim(String p){return p.endsWith("/")?p.substring(0,p.length()-1):p;}
    /** A page title as a short label: no notification count, "Watch" prefix or trailing service name. */
    static String label(String title,String service){
        if(title==null)return "";
        String t=title.replaceAll("\\p{Cntrl}"," ").replaceAll("\\s+"," ").trim().replaceFirst("^\\(\\d+\\+?\\)\\s*","");
        String lower=t.toLowerCase(Locale.ROOT),name=service.toLowerCase(Locale.ROOT);
        if(lower.startsWith("http:") || lower.startsWith("https:") || lower.startsWith("file:") || lower.startsWith("data:") || lower.startsWith("about:") || lower.equals(name))return "";
        for(String sep:new String[]{" - "," | "," · "," – "," — "," : "})if(lower.endsWith(sep+name)){t=t.substring(0,t.length()-sep.length()-name.length()).trim();break;}
        if(t.regionMatches(true,0,"Watch ",0,6) && t.length()>6)t=t.substring(6).trim();
        return t.length()>120?t.substring(0,120).trim():t;
    }
    /** Remembered within the last 30 days (and not from a clock far in the future). */
    static boolean fresh(long savedAt,long now){return savedAt>0 && now-savedAt<=KEEP_MS && savedAt-now<=24L*3600*1000;}
    /** Which of several places was left last, by when each was saved (0: there's none). -1 for somebody who has watched nothing yet. */
    static int newest(long... savedAt){
        int last=-1;for(int i=0;i<savedAt.length;i++)if(savedAt[i]>0 && (last<0 || savedAt[i]>savedAt[last]))last=i;
        return last;
    }
    /** Long enough to be a show (any length for the QA video) and not live. */
    static boolean plausible(double seconds,boolean anyLength){
        return !Double.isNaN(seconds) && !Double.isInfinite(seconds) && seconds>0 && seconds<=MAX_SECONDS && (anyLength || seconds>60);
    }
    /**
     * The one-time resume decision, made once the show's own video has started (or been held by the gate).
     * Waits through other videos, such as ads, whose length doesn't match; never moves a show someone already moved.
     */
    static Step step(double saved,double savedLength,boolean anyLength,double current,double length,boolean started,boolean seeked){
        if(saved<10 || savedLength<=0)return Step.DONE;
        if(!started || !plausible(length,anyLength) || Math.abs(length-savedLength)>5)return Step.WAIT;
        return seeked || current>=saved-5 || saved>=length?Step.DONE:Step.SEEK;
    }
}
