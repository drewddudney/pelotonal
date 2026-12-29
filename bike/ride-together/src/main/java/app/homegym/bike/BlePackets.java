package app.homegym.bike;
import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Objects;

/**
 * Standard read-only Cycling Power and FTMS packets, plus Ride Together's private watch link (WATCH-LINK.md, v2): heart rate
 * in, ride state and now playing out, and ride/music commands in. No motor or resistance control exists anywhere here.
 */
final class BlePackets {
    private static void valid(double watts,double cadence,int resistance){
        if(!Double.isFinite(watts)||!Double.isFinite(cadence)||watts<0||watts>2500||cadence<0||cadence>250||resistance<0||resistance>100)
            throw new IllegalArgumentException("Invalid bike reading");
    }
    static byte[] power(double watts){valid(watts,0,0);return ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putShort((short)0).putShort((short)Math.round(watts)).array();}
    static byte[] indoor(double watts,double cadence,int resistance){
        valid(watts,cadence,resistance);
        // More Data means instantaneous speed is absent (we do not invent a speed).
        return ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putShort((short)0x65)
            .putShort((short)Math.round(cadence*2)).putShort((short)(resistance*10)).putShort((short)Math.round(watts)).array();
    }
    /**
     * Standard Heart Rate Measurement (0x2A37) from a strap. Flags bit 0 selects a uint8 or uint16 value; when the
     * strap reports skin contact (bit 2) but has none (bit 1 clear), there is no reading. Returns bpm, or -1.
     */
    static int heartMeasurement(byte[] v){
        if(v==null || v.length<2)return -1;
        int flags=v[0]&0xff;
        if((flags&0x04)!=0 && (flags&0x02)==0)return -1;
        if((flags&0x01)!=0)return v.length<3?-1:(v[1]&0xff)|((v[2]&0xff)<<8);
        return v[1]&0xff;
    }
    /**
     * Ride Companion watch heart packet (C0DE0002): version 1, rider (Watch slot 0 or 1), bpm. Returns {rider, bpm} or null.
     * The rider byte is the watch's wearer: the bike counts it only while that wearer is its rider (watchBelongsToRider).
     */
    static int[] watchHeart(byte[] v){
        if(v==null || v.length!=3 || v[0]!=1 || (v[1]!=0 && v[1]!=1))return null;
        return new int[]{v[1],v[2]&0xff};
    }

    // ---------------------------------------------------------------- watch link v2 (WATCH-LINK.md)
    /** Ride state codes (C0DE0003 byte 1). */
    static final int RIDE_NONE=0,RIDE_ARMED=1,RIDE_RECORDING=2,RIDE_PAUSED=3,RIDE_SAVED=4,RIDE_DISCARDED=5;
    /** Ride mode codes (byte 3). */
    static final int MODE_FREE=0,MODE_CLASS=1,MODE_WATCH=2,MODE_GAME=3;
    /** Watch commands (C0DE0005 `[3, cmd, wearer]`). */
    static final int CMD_PAUSE=1,CMD_RESUME=2,CMD_END_SAVE=3,CMD_END_DISCARD=4,CMD_MUSIC_TOGGLE=10,CMD_MUSIC_NEXT=11,CMD_MUSIC_PREVIOUS=12;
    static final int NOW_PLAYING_MAX=180;

    /**
     * The bike's ride state: recording or paused while a ride is unfinished; just finished (saved or discarded, `ended`, until
     * the next ride); otherwise armed (a screen waits for pedaling) or none.
     */
    static int rideState(boolean active,long durationMs,int ended,boolean armed){
        if(active)return RIDE_RECORDING;
        if(durationMs>0)return RIDE_PAUSED;
        if(ended==RIDE_SAVED || ended==RIDE_DISCARDED)return ended;
        return armed?RIDE_ARMED:RIDE_NONE;
    }
    /** Both saved legacy classes and new downloads use the same Watch mode byte. */
    static int rideMode(String mode,boolean classRide){
        if(classRide || "class".equals(mode) || "well".equals(mode))return MODE_CLASS;
        if("watch".equals(mode))return MODE_WATCH;
        if("game".equals(mode))return MODE_GAME;
        return MODE_FREE;
    }
    /** A ride's session id as the link's u32: stable for the ride, 0 only for no ride. */
    static long sessionHash(String sessionId){
        if(sessionId==null || sessionId.isEmpty())return 0;
        long h=sessionId.hashCode()&0xffffffffL;return h==0?1:h;
    }
    /** C0DE0003, 12 bytes: type 2, state, rider (Watch slot 0 or 1), mode, elapsed seconds (u32 LE), session (u32 LE). */
    static byte[] rideStatePacket(int state,int rider,int mode,long elapsedSeconds,long session){
        if(state<RIDE_NONE || state>RIDE_DISCARDED || rider<0 || rider>1 || mode<MODE_FREE || mode>MODE_GAME)throw new IllegalArgumentException("Invalid ride state");
        long secs=Math.max(0,Math.min(0xffffffffL,elapsedSeconds));
        return ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).put((byte)2).put((byte)state).put((byte)rider).put((byte)mode)
            .putInt((int)secs).putInt((int)(session&0xffffffffL)).array();
    }
    /** Whether two ride-state packets differ in more than elapsed time (that's what's notified at once; time goes every 5 s). */
    static boolean rideStateChanged(byte[] a,byte[] b){
        if(a==null || b==null || a.length!=12 || b.length!=12)return a!=b;
        for(int i=0;i<12;i++)if((i<4 || i>=8) && a[i]!=b[i])return true;
        return false;
    }
    /**
     * C0DE0004: `playing|title|artist|service`, UTF-8, at most 180 bytes, with any `|` taken out of the fields. Empty when no
     * music service is loaded. Over-long titles are shortened (whole characters only), then the artist.
     */
    static byte[] nowPlaying(boolean loaded,boolean playing,String title,String artist,String service){
        if(!loaded)return new byte[0];
        String t=field(title),a=field(artist),sv=field(service),head=(playing?"1":"0")+"|";
        while(true){
            byte[] out=(head+t+"|"+a+"|"+sv).getBytes(StandardCharsets.UTF_8);
            if(out.length<=NOW_PLAYING_MAX)return out;
            if(!t.isEmpty())t=shorten(t,out.length-NOW_PLAYING_MAX);
            else if(!a.isEmpty())a=shorten(a,out.length-NOW_PLAYING_MAX);
            else sv=shorten(sv,out.length-NOW_PLAYING_MAX);
        }
    }
    private static String field(String s){return s==null?"":s.replace("|","").replace("\n"," ").trim();}
    /** Trim to a UTF-8 boundary once, rather than encoding each discarded character. */
    private static String shorten(String s,int over){
        byte[] bytes=s.getBytes(StandardCharsets.UTF_8);
        int cut=bytes.length-over;
        if(cut<=0)return "";
        while((bytes[cut]&0xc0)==0x80)cut--; // first discarded byte must not be a continuation
        return new String(bytes,0,cut,StandardCharsets.UTF_8);
    }

    /** One per watch link. Null means no notification; an empty packet clears the watch. */
    static final class NowPlayingUpdates {
        private byte[] last;
        private boolean loaded,playing;
        private String title,artist,service;

        byte[] change(boolean loaded,boolean playing,String title,String artist,String service){
            if(last!=null && this.loaded==loaded && (!loaded ||
                   (this.playing==playing && Objects.equals(this.title,title) &&
                    Objects.equals(this.artist,artist) && Objects.equals(this.service,service))))return null;
            byte[] packet=nowPlaying(loaded,playing,title,artist,service);
            this.loaded=loaded;
            this.playing=playing;
            this.title=loaded?title:null;
            this.artist=loaded?artist:null;
            this.service=loaded?service:null;
            // Different source strings can still be identical after cleaning or truncating.
            if(Arrays.equals(last,packet))return null;
            last=packet;
            return packet;
        }
    }
    /**
     * C0DE0005 `[3, cmd, wearer]` (wearer Watch slot 0 or 1: Ride Companion 0.3.5 on) or the older `[3, cmd]`, which doesn't say
     * whose watch sent it (wearer -1). Returns {cmd, wearer}, or null when the packet isn't one (malformed). Unknown command
     * numbers come back as-is, to be ignored.
     */
    static int[] watchCommand(byte[] v){
        if(v==null || (v.length!=2 && v.length!=3) || v[0]!=3)return null;
        if(v.length==3 && v[2]!=0 && v[2]!=1)return null;
        return new int[]{v[1]&0xff,v.length==3?v[2]:-1};
    }
    /**
     * C0DE0006 `[4, wearer, maxHeart]` (Ride Companion 0.3.6 on): the wearer's max heart rate from Apple Health (220 minus
     * age), 120–230. Returns {wearer, maxHeart}, or null when the packet isn't one.
     */
    static int[] watchProfile(byte[] v){
        if(v==null || v.length!=3 || v[0]!=4 || (v[1]!=0 && v[1]!=1) || !Effort.validMax(v[2]&0xff))return null;
        return new int[]{v[1],v[2]&0xff};
    }
    static boolean knownCommand(int cmd){
        return cmd==CMD_PAUSE || cmd==CMD_RESUME || cmd==CMD_END_SAVE || cmd==CMD_END_DISCARD || cmd==CMD_MUSIC_TOGGLE || cmd==CMD_MUSIC_NEXT || cmd==CMD_MUSIC_PREVIOUS;
    }
    /**
     * Separate profiles: only the bike's rider's own watch counts. Its heart rate is the rider's, and its commands drive the
     * ride and the music; another rider's watch in the room, or an older one that doesn't say whose it is (-1), stays out.
     */
    static boolean watchBelongsToRider(int wearer,int currentRider){return wearer>=0 && wearer==currentRider;}
}
