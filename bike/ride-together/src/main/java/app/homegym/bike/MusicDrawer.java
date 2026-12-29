package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * The music panel at the right edge: what's playing, previous, play or pause, next, how loud the music is, and at its foot the way to the
 * Music page and to all volumes. While no music is open it has one thing to do instead, opening it. The words above the buttons keep
 * their room, so the buttons never move between tracks.
 *
 * It drives the one MusicPlayer the main screen owns and never touches its web view, so music keeps playing exactly as before.
 */
final class MusicDrawer {
    final LinearLayout view;
    private final Ui u;private final SharedPreferences prefs;
    private final FrameLayout picture;private final TextView state,title,artist,service;
    /** In the picture's place: a scene of ours, and over it the track's own cover, once there is one. */
    private Picture scene;private final Picture colours,sleeve;private Bitmap cover;
    private final ImageView play,prev,next;
    /** The buttons and the music's level, and what stands there while no music is open. */
    private final View playing,open;private final TextView start;
    private final MixerSheet.Slide volume;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private int ticks;

    MusicDrawer(Context c,Ui u,EdgeDrawers.Host host,Runnable close){
        this.u=u;prefs=c.getSharedPreferences("household",Context.MODE_PRIVATE);
        view=Ui.raised(u.column());view.setPadding(u.m(56),u.m(52),u.m(56),u.m(28));
        picture=new FrameLayout(c);view.addView(picture,new LinearLayout.LayoutParams(-1,u.m(288)));view.addView(u.space(28));
        colours=new Picture(c,u.m(R_PICTURE)).ground(0);picture.addView(colours,new FrameLayout.LayoutParams(-1,-1));
        sleeve=new Picture(c,u.m(16)).ground(0);picture.addView(sleeve,new FrameLayout.LayoutParams(u.m(240),u.m(240),Gravity.CENTER));
        LinearLayout now=u.column();
        state=u.eyebrow("");now.addView(state);now.addView(u.space(12));
        title=Ui.lines(u.text("",sp(40),TEXT,BOLD),2);title.setFontFeatureSettings(null);title.setContentDescription("Now playing");now.addView(title);now.addView(u.space(10));
        artist=Ui.lines(u.text("",sp(26),TERTIARY,MEDIUM),1);now.addView(artist);
        view.addView(now,new LinearLayout.LayoutParams(-1,u.m(196)));view.addView(u.space(24));

        LinearLayout block=u.column(),controls=u.row();controls.setGravity(Gravity.CENTER);
        prev=u.round(R.drawable.ic_skip_previous,"Previous track",96,()->{MusicPlayer p=player();if(p!=null && p.canSkip()){p.previous();soon();}});
        play=u.iconButton(R.drawable.rt_ic_play,"Play music",88,0,BG,()->{MusicPlayer p=player();if(p!=null){p.toggle();soon();}});play.setBackground(u.pressable(u.shape(TEXT,200),200));
        next=u.round(R.drawable.ic_skip_next,"Next track",96,()->{MusicPlayer p=player();if(p!=null && p.canSkip()){p.next();soon();}});
        controls.addView(prev);controls.addView(u.space(36));controls.addView(play);controls.addView(u.space(36));controls.addView(next);
        block.addView(controls,Ui.lp(-1,-2));block.addView(u.space(32));
        volume=new MixerSheet.Slide(u,MixerSheet.local(c),MixRules.Channel.MUSIC,R.drawable.ic_volume,30,false);block.addView(volume,new LinearLayout.LayoutParams(-1,u.m(84)));
        Runnable page=()->{close.run();host.go(MainActivity.Screen.MUSIC);};
        FrameLayout middle=new FrameLayout(c);playing=block;middle.addView(block,new FrameLayout.LayoutParams(-1,-2));
        start=u.button("Open Music",0,Style.START,page);middle.addView(start,new FrameLayout.LayoutParams(-1,u.m(92)));view.addView(middle,new LinearLayout.LayoutParams(-1,0,1));

        service=u.rowValue("");LinearLayout end=u.row();end.addView(service);end.addView(u.space(16));end.addView(u.glyph(R.drawable.ic_chevron,FAINT,28));
        open=u.listRow("Open Music",null,end,page);open.setContentDescription("Open Music");
        View all=u.listRow("All Volumes",null,null,()->{close.run();if(c instanceof Activity)MixerSheet.show((Activity)c,u,MixerSheet.local(c),null);});all.setContentDescription("Volume mixer");
        u.rows(view,open,all);
    }
    private static MusicPlayer player(){MusicPlayer p=MusicPlayer.current();return p!=null && p.loaded()?p:null;}
    /** The music service: the one playing once it has loaded, else the household's (YouTube Music; QA audio in QA). */
    MusicPlayer.Service service(){
        MusicPlayer p=player();return p!=null?p.service:MusicPlayer.chosen(prefs.getString("music-service",""));
    }
    /** Sites take a moment to answer a press; look again shortly after, as the ride menu does. */
    private void soon(){ui.postDelayed(this::refresh,450);ui.postDelayed(this::refresh,1600);}
    void opening(){
        if(scene==null)picture.addView(scene=Studio.picture(u,Scene.NIGHT,R_PICTURE,508,.5f,.5f),0); // read only once the panel is wanted: Home's own picture comes first
        ((Pill)start).repaint(); // somebody else may be riding by now
        ticks=0;MusicPlayer p=player();if(p!=null)p.refresh();refresh();
    }
    /** Once a second while open; asks the page what's playing every other second. */
    void refresh(){
        MusicPlayer.Service svc=service();if(svc==null)return;
        MainActivity.setText(service,svc.name);
        MusicPlayer p=player();boolean on=p!=null,local=on && p.canControl(),named=local && !p.title.isEmpty();
        if(on && ++ticks%2==0)p.refresh();
        MainActivity.setText(title,!on?"Nothing playing":!local?"Not playing on this bike":named?p.title:"Pick something to play");
        MainActivity.setText(artist,named?p.artist:on?"":"Pick something in "+svc.name);
        MainActivity.setText(state,!on?"":p.playing?"Now Playing":named?"Paused":"");
        cover(on?p.cover:null);show(playing,on);show(start,!on);show(open,on);
        Ui.enable(play,local);Ui.enable(prev,local && p.canSkip());Ui.enable(next,local && p.canSkip());volume.update();
        String desc=on && p.playing?"Pause music":"Play music";
        if(!desc.contentEquals(play.getContentDescription())){play.setContentDescription(desc);play.setImageDrawable(u.icon(on && p.playing?R.drawable.ic_pause:R.drawable.rt_ic_play,BG));}
    }
    /** The track's cover over its own colours, softened; a wide one (a video's) fills the place. Without one it's the scene. */
    private void cover(Bitmap b){
        if(b==cover)return;cover=b;boolean wide=b!=null && b.getWidth()>b.getHeight()*1.4f;
        Bitmap soft=b;if(b!=null && !wide)for(int side=120;side>3;side/=3)soft=Bitmap.createScaledBitmap(soft,side,side,true);
        colours.setImageBitmap(soft);colours.setImageAlpha(wide?255:150);sleeve.setImageBitmap(wide?null:b);show(scene,b==null);
    }
    private static void show(View v,boolean on){int want=on?View.VISIBLE:View.GONE;if(v.getVisibility()!=want)v.setVisibility(want);}
}
