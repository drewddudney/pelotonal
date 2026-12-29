package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import org.junit.Test;
import static org.junit.Assert.*;

public class NowPlayingUpdatesTest {
    @Test public void sameTrackOnlyNotifiesForRealPacketChanges(){
        BlePackets.NowPlayingUpdates link=new BlePackets.NowPlayingUpdates();
        assertArrayEquals(new byte[0],link.change(false,false,null,null,null));
        assertNull(link.change(false,true,"ignored","ignored","ignored"));
        byte[] play="1|Top track|An artist|Player".getBytes(StandardCharsets.UTF_8);
        assertArrayEquals(play,link.change(true,true,"Top track","An artist","Player"));
        assertNull(link.change(true,true,new String("Top track"),"An artist","Player"));
        assertNull(link.change(true,true," Top| track ","An artist","Player"));
        assertNotNull(link.change(true,false,"Top track","An artist","Player"));
        assertNotNull(link.change(true,false,"Top track","A new artist","Player"));
        assertNotNull(link.change(true,false,"Top track","A new artist","Other"));
        assertArrayEquals(new byte[0],link.change(false,false,null,null,null));
        assertNull(link.change(false,false,null,null,null));
        assertArrayEquals(play,link.change(true,true,"Top track","An artist","Player"));
        assertArrayEquals(play,new BlePackets.NowPlayingUpdates().change(true,true,"Top track","An artist","Player"));
    }
    @Test public void utf8CutoffsDropWholeCodePointsAndTitleBeforeArtistBeforeService(){
        // Four framing bytes leave 176 field bytes.
        String longTitle="🚲".repeat(60);
        assertPacket("1|"+"🚲".repeat(43)+"|A|B",longTitle,"A","B");
        assertPacket("1||"+"é".repeat(87)+"|A","title","é".repeat(90),"A");
        assertPacket("1|||"+"漢".repeat(58),"title","artist","漢".repeat(65));
        assertPacket("1|"+"🚲".repeat(44)+"||",longTitle,"","");
        BlePackets.NowPlayingUpdates link=new BlePackets.NowPlayingUpdates();
        assertNotNull(link.change(true,true,longTitle+"A","A","B"));
        assertNull(link.change(true,true,longTitle+"B","A","B"));
    }
    private static void assertPacket(String expected,String title,String artist,String service){
        assertArrayEquals(expected.getBytes(StandardCharsets.UTF_8),BlePackets.nowPlaying(true,true,title,artist,service));
    }
}
