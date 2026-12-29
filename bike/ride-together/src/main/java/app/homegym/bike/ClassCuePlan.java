package app.homegym.bike;

import java.util.*;

/** Exact, independently verified source intervals. All endpoints are video time, end exclusive. */
final class ClassCuePlan {
    static final class Band {
        final long start,end;final int resistanceLow,resistanceHigh,cadenceLow,cadenceHigh;
        Band(long start,long end,int rl,int rh,int cl,int ch){this.start=start;this.end=end;resistanceLow=rl;resistanceHigh=rh;cadenceLow=cl;cadenceHigh=ch;}
    }
    final String id;final long start,end;final Band[] bands;
    private final Next[] changes;
    private ClassCuePlan(String id,long start,long end,List<Band> bands){
        this.id=id;
        this.start=start;
        this.end=end;
        this.bands=bands.toArray(new Band[0]);
        // The player asks every 250 ms, including after seeks. Equal adjacent targets
        // share the same next change. Leave the verified intervals themselves untouched.
        changes=new Next[this.bands.length];
        for(int i=changes.length-2;i>=0;i--){
            changes[i]=Next.between(this.bands[i],this.bands[i+1],changes[i+1]);
        }
    }
    static boolean validId(String id){return id!=null && id.matches("[0-9a-f]{32}");}
    @SuppressWarnings("unchecked") static Map<String,Object> object(Object o){if(!(o instanceof Map))throw new IllegalArgumentException("Expected object");return (Map<String,Object>)o;}
    static long integer(Object o,long min,long max){if(!(o instanceof Number))throw new IllegalArgumentException("Expected number");double n=((Number)o).doubleValue();long v=((Number)o).longValue();if(!Double.isFinite(n)||n!=v||v<min||v>max)throw new IllegalArgumentException("Invalid cue value");return v;}
    static ClassCuePlan parse(String raw,String expectedId){
        Map<String,Object> root=object(Json.parse(raw));
        if(!validId(expectedId)||!expectedId.equals(root.get("class_id")))throw new IllegalArgumentException("Cue identity mismatch");
        Map<String,Object> verification=object(root.get("verification"));
        if(!Boolean.TRUE.equals(verification.get("representations_match")) || !Boolean.FALSE.equals(verification.get("gaps_or_overlaps")) || !Boolean.FALSE.equals(verification.get("range_values_modified")))throw new IllegalArgumentException("Cues need review");
        long start=integer(root.get("video_workout_start_seconds"),0,36000)*1000;
        long end=integer(root.get("video_workout_end_seconds"),1,36000)*1000;
        long duration=integer(root.get("workout_duration_seconds"),1,14400)*1000;
        if(end-start!=duration || !Boolean.TRUE.equals(root.get("normalized_intervals_use_exclusive_end_seconds")))throw new IllegalArgumentException("Cue timeline mismatch");
        Object source=root.get("intervals");if(!(source instanceof List) || ((List<?>)source).isEmpty() || ((List<?>)source).size()>4096)throw new IllegalArgumentException("Invalid cue count");
        ArrayList<Band> result=new ArrayList<>();long at=start;
        for(Object value:(List<?>)source){
            Map<String,Object> i=object(value);
            long a=integer(i.get("video_start_seconds"),0,36000)*1000,b=integer(i.get("video_end_seconds_exclusive"),1,36000)*1000;
            if(a!=at || b<=a || b>end || integer(i.get("workout_start_seconds"),0,14400)*1000!=a-start || integer(i.get("workout_end_seconds_exclusive"),1,14400)*1000!=b-start)throw new IllegalArgumentException("Cue gap, overlap or offset");
            Map<String,Object> r=object(i.get("resistance")),c=object(i.get("cadence"));
            int rl=(int)integer(r.get("lower"),0,100),rh=(int)integer(r.get("upper"),rl,100);
            int cl=(int)integer(c.get("lower"),0,250),ch=(int)integer(c.get("upper"),cl,250);
            result.add(new Band(a,b,rl,rh,cl,ch));at=b;
        }
        if(at!=end || integer(verification.get("normalized_interval_count"),1,4096)!=result.size() || integer(verification.get("coverage_seconds"),1,14400)*1000!=duration)throw new IllegalArgumentException("Incomplete cue coverage");
        return new ClassCuePlan(expectedId,start,end,result);
    }
    Band at(long position){int i=index(position);return i<0?null:bands[i];}
    private int index(long position){
        if(position<start || position>=end)return -1;
        int lo=0,hi=bands.length-1;
        while(lo<=hi){int mid=(lo+hi)>>>1;Band b=bands[mid];if(position<b.start)hi=mid-1;else if(position>=b.end)lo=mid+1;else return mid;}
        return -1;
    }

    // The deck's cue strip for a downloaded class. Its cues carry ranges only (no "climb" or "sprint"), so the words say where
    // the rider is in the class and what changes next; the current ranges are the targets under Cadence and Resistance.
    /** "Interval 4 of 31"; before the first, "Targets start at 1:00"; after the last, "". */
    String words(long position){
        int i=index(position);
        if(i>=0)return "Interval "+(i+1)+" of "+bands.length;
        return position<start?"Targets start at "+RideText.countdown((start+999)/1000):"";
    }
    /** "Next: Resistance 40–45 in 0:38": the next interval whose targets differ, by what changes in it; "" in the last. */
    String next(long position){
        int i=index(position);
        Next change=i<0?null:changes[i];
        if(change==null)return "";
        return change.prefix+RideText.countdown((change.at-position+999)/1000);
    }
    private static final class Next {
        final long at;
        final String prefix;
        Next(long at,String prefix){this.at=at;this.prefix=prefix;}

        static Next between(Band current,Band following,Next later){
            boolean resistance=following.resistanceLow!=current.resistanceLow || following.resistanceHigh!=current.resistanceHigh;
            boolean cadence=following.cadenceLow!=current.cadenceLow || following.cadenceHigh!=current.cadenceHigh;
            if(!resistance && !cadence)return later;
            String what=resistance?"Resistance "+range(following.resistanceLow,following.resistanceHigh):"";
            if(resistance && cadence)what+=" · ";
            if(cadence)what+=range(following.cadenceLow,following.cadenceHigh)+" rpm";
            return new Next(following.start,"Next: "+what+" in ");
        }
    }
    private static String range(int lo,int hi){return lo==hi?String.valueOf(lo):lo+"–"+hi;}
}
