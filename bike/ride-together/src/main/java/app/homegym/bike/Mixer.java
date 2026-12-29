package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioTrack;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import java.util.ArrayList;
import static app.homegym.bike.MixRules.Channel;

/**
 * The household's volume mixer, kept in the household preferences and applied in Ride Together's main process (main thread):
 * Master is Android's media volume; Music is the music page's own players; Video is Watch mode's page (full screen or a box)
 * and the class player; Sounds is Ride Together's own alerts and sounds (the Auto resumed chime). Listeners (the music player,
 * Watch mode and the class player) apply a change at once, so the sheet's sliders preview live.
 */
final class Mixer {
    private Mixer(){}
    interface Listener {void mixChanged();}
    private static final ArrayList<Listener> listeners=new ArrayList<>();
    static void listen(Listener l){if(!listeners.contains(l))listeners.add(l);}
    static void unlisten(Listener l){listeners.remove(l);}

    private static volatile boolean migrated;
    private static SharedPreferences prefs(Context c){
        SharedPreferences p=c.getSharedPreferences("household",Context.MODE_PRIVATE);
        if(!migrated){migrated=true;migrate(p);}
        return p;
    }
    /** Older settings forward, once per process: Game effects' level and mute become Sounds', Game music's go (MixRules.migrate). */
    private static void migrate(SharedPreferences p){
        java.util.Map<String,Object> edits=MixRules.migrate(p.getAll());
        if(edits.isEmpty())return;
        SharedPreferences.Editor e=p.edit();
        for(java.util.Map.Entry<String,Object> x:edits.entrySet()){
            Object v=x.getValue();
            if(v==null)e.remove(x.getKey());
            else if(v instanceof Float)e.putFloat(x.getKey(),(Float)v);
            else if(v instanceof Boolean)e.putBoolean(x.getKey(),(Boolean)v);
        }
        e.apply();
    }
    private static AudioManager audio(Context c){return (AudioManager)c.getApplicationContext().getSystemService(Context.AUDIO_SERVICE);}
    /** The slider's level (Master: Android's media volume now, or what it was before a mute). */
    static float level(Context c,Channel ch){
        if(ch==Channel.MASTER){
            if(muted(c,ch))return prefs(c).getFloat(MixRules.key(ch),1f);
            AudioManager am=audio(c);int max=am==null?0:am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
            return max<=0?1f:am.getStreamVolume(AudioManager.STREAM_MUSIC)/(float)max;
        }
        return MixRules.clamp(prefs(c).getFloat(MixRules.key(ch),1f));
    }
    static boolean muted(Context c,Channel ch){return prefs(c).getBoolean(MixRules.muteKey(ch),false);}
    static float effective(Context c,Channel ch){return MixRules.effective(level(c,ch),muted(c,ch));}
    /** Whether this channel has ever been set (pages are only touched once the mixer has had a say). */
    static boolean touched(Context c,Channel ch){return prefs(c).contains(MixRules.key(ch)) || prefs(c).contains(MixRules.muteKey(ch));}
    /** Sets one channel, remembers it, applies it and tells every listener. */
    static void set(Context c,Channel ch,float level,boolean muted){
        level=MixRules.clamp(level);
        prefs(c).edit().putFloat(MixRules.key(ch),level).putBoolean(MixRules.muteKey(ch),muted).apply();
        if(ch==Channel.MASTER){
            AudioManager am=audio(c);
            if(am!=null){int max=am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);try{am.setStreamVolume(AudioManager.STREAM_MUSIC,Math.round(MixRules.effective(level,muted)*max),0);}catch(SecurityException ignored){}}
        }
        for(Listener l:new ArrayList<>(listeners))l.mixChanged();
    }

    private static AudioTrack chimeTrack;
    /**
     * A soft, low two-note chime (MixRules.chimePcm: C5 then G5, marimba-like) at the mixer's Sounds level, on the media
     * stream, without taking audio focus (music plays on). Main thread.
     */
    static void chime(Context c){
        float level=effective(c,Channel.SOUNDS);
        if(level<=0.001f)return;
        try{
            if(chimeTrack!=null){chimeTrack.release();chimeTrack=null;}
            int rate=22050;short[] pcm=MixRules.chimePcm(rate);
            AudioTrack t=new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                .setAudioFormat(new AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(pcm.length*2).build();
            t.write(pcm,0,pcm.length);t.setVolume(level);t.play();chimeTrack=t;
            new Handler(Looper.getMainLooper()).postDelayed(()->{if(chimeTrack==t){t.release();chimeTrack=null;}},1500);
        }catch(RuntimeException e){Log.w("Mixer","No chime",e);}
    }
}
