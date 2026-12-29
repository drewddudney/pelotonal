package app.homegym.bike;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * The volume mixer's rules, free of Android so they're unit-tested: four channels, each a level from 0 to 1 and a mute, and
 * the page script that sets a web player's own volume (Music and Video are web pages: their media elements, shadow roots
 * included), and the chime the Sounds channel plays. Master is Android's media volume; Sounds is Ride Together's own alerts
 * and sounds (the chime when Auto resistance resumes).
 */
final class MixRules {
    private MixRules(){}
    enum Channel {
        MASTER("Master","master"),MUSIC("Music","music"),GAME("Game","game"),VIDEO("Video","video"),SOUNDS("Sounds","sounds");
        final String label,id;
        Channel(String label,String id){this.label=label;this.id=id;}
    }
    static float clamp(double v){return Double.isNaN(v)?1f:(float)Math.max(0,Math.min(1,v));}
    /** What plays: nothing while muted, else the level. */
    static float effective(float level,boolean muted){return muted?0f:clamp(level);}
    static String key(Channel c){return "mix:"+c.id;}
    static String muteKey(Channel c){return "mix-mute:"+c.id;}
    /**
     * Before 0.18 the mixer had the games' two channels. "Game effects" (mix:gameSfx) is now Sounds, so its saved level and mute
     * carry over; "Game music" (mix:gameMusic) is gone. These are the edits that bring older household settings forward: key to
     * new value, or to null to remove it. Empty once done (or when there's nothing to carry).
     */
    static Map<String,Object> migrate(Map<String,?> prefs){
        LinkedHashMap<String,Object> out=new LinkedHashMap<>();
        String[][] moves={{"mix:gameSfx",key(Channel.SOUNDS)},{"mix-mute:gameSfx",muteKey(Channel.SOUNDS)}};
        for(String[] m:moves)if(prefs.containsKey(m[0])){
            if(!prefs.containsKey(m[1]) && prefs.get(m[0])!=null)out.put(m[1],prefs.get(m[0]));
            out.put(m[0],null);
        }
        for(String gone:new String[]{"mix:gameMusic","mix-mute:gameMusic"})if(prefs.containsKey(gone))out.put(gone,null);
        return out;
    }
    /** Whole percent for the sheet's figure and its spoken label. */
    static int percent(float level){return Math.round(clamp(level)*100);}
    /** Re-applied as the page reads (new media elements, a site resetting its own volume) only once the mixer has had a say. */
    static boolean reapply(float effective,boolean touched){return touched || effective<0.999f;}

    // ---------------------------------------------------------------- the chime
    /**
     * C5, then G5 a moment later (frequency Hz, start s, length s): a soft, low two-note sound, like a marimba, never a
     * high ding. Both notes sit under 800 Hz.
     */
    static final double[][] CHIME_NOTES={{523.25,0,0.5},{783.99,0.13,0.55}};
    /** The mixed chime's peak, as a share of full scale, before the mixer's Sounds level. */
    static final double CHIME_PEAK=0.22;
    static final double CHIME_SECONDS=0.7;
    /**
     * The chime as mono 16-bit PCM at {@code rate} Hz. Each note has a mallet-soft attack (12 ms), a warm fundamental that
     * dies away, and a quiet wooden overtone (3.9 times the note, as a marimba bar has) that's gone within a few hundredths of
     * a second. The tail fades out, so nothing clicks.
     */
    static short[] chimePcm(int rate){
        int n=(int)(rate*CHIME_SECONDS);double[] mix=new double[n];
        for(double[] note:CHIME_NOTES){
            int start=(int)(note[1]*rate),len=(int)(note[2]*rate);
            for(int i=0;i<len && start+i<n;i++){
                double t=i/(double)rate,attack=Math.min(1,t/0.012),release=Math.min(1,(len-i)/(rate*0.04));
                double body=Math.sin(2*Math.PI*note[0]*t)*Math.exp(-t*6.5);
                double knock=0.12*Math.sin(2*Math.PI*note[0]*3.9*t)*Math.exp(-t*45);
                mix[start+i]+=(body+knock)*attack*release;
            }
        }
        double peak=0;for(double v:mix)peak=Math.max(peak,Math.abs(v));
        double gain=peak>0?CHIME_PEAK/peak:0;
        short[] out=new short[n];for(int i=0;i<n;i++)out[i]=(short)Math.round(mix[i]*gain*32767);
        return out;
    }
}
