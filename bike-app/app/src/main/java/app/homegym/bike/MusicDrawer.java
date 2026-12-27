package app.homegym.bike;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * The music panel, from the right edge: what's playing, big previous / play-pause / next, then Open Music and Volume. Browsing
 * stays on the Music screen. It drives the one MusicPlayer the main screen owns.
 */
final class MusicDrawer {
    final LinearLayout view;
    private final Context c;private final Ui u;
    private final TextView title,artist,state;
    private final ImageView play,prev,next;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private int ticks;

    MusicDrawer(Context c,Ui u,EdgeDrawers.Host host,Runnable close){
        this.c=c;this.u=u;
        view=u.column();view.setPadding(u.m(48),u.m(56),u.m(48),u.m(40));
        view.addView(u.title("Music"));view.addView(u.space(56));
        // Now playing, in a fixed-height block so the controls never move between tracks.
        state=u.eyebrow("Now playing");view.addView(state);view.addView(u.space(16));
        LinearLayout now=u.column();
        title=Ui.lines(u.text("",sp(34),TEXT,BOLD),2);title.setContentDescription("Now playing");title.setLineSpacing(0,1.05f);now.addView(title);now.addView(u.space(10));
        artist=Ui.lines(u.text("",sp(22),TERTIARY,REGULAR),1);now.addView(artist);
        view.addView(now,new LinearLayout.LayoutParams(-1,u.m(140)));view.addView(u.space(24));
        LinearLayout controls=u.row();controls.setGravity(Gravity.CENTER);
        prev=u.iconButton(R.drawable.ic_skip_previous,"Previous track",64,0,TEXT,()->{MusicPlayer p=player();if(p!=null){p.previous();soon();}});
        play=u.iconButton(R.drawable.ic_play,"Play music",80,0,BG,()->{MusicPlayer p=player();if(p!=null){p.toggle();soon();}});
        play.setBackground(u.pressable(u.shape(0xffffffff,40),40));play.setPadding(u.dp(28),u.dp(26),u.dp(24),u.dp(26)); // the white circle: this panel's one action
        next=u.iconButton(R.drawable.ic_skip_next,"Next track",64,0,TEXT,()->{MusicPlayer p=player();if(p!=null){p.next();soon();}});
        controls.addView(prev);controls.addView(u.space(40));controls.addView(play);controls.addView(u.space(40));controls.addView(next);
        view.addView(controls,new LinearLayout.LayoutParams(-1,-2));
        view.addView(u.space(48));
        LinearLayout open=u.listRow("Open Music",null,u.rowValue(MusicPlayer.YT_MUSIC.name),()->{close.run();host.go(MainActivity.Screen.MUSIC);});open.setContentDescription("Open Music");
        LinearLayout vol=u.listRow("Volume",null,null,()->{close.run();if(c instanceof android.app.Activity)MixerSheet.show((android.app.Activity)c,u,MixerSheet.local(c),null);});vol.setContentDescription("Volume mixer");
        view.addView(u.divider());u.rows(view,open,vol);view.addView(u.divider());
    }
    private static MusicPlayer player(){MusicPlayer p=MusicPlayer.current();return p!=null && p.loaded()?p:null;}
    /** Sites take a moment to answer a press; look again shortly after, as the ride menu does. */
    private void soon(){ui.postDelayed(this::refresh,450);ui.postDelayed(this::refresh,1600);}
    void opening(){ticks=0;MusicPlayer p=player();if(p!=null)p.refresh();refresh();}
    /** Once a second while open; asks the page what's playing every other second. */
    void refresh(){
        MusicPlayer p=player();boolean on=p!=null;
        if(on && ++ticks%2==0)p.refresh();
        MainActivity.setText(title,!on?"Not playing":p.title.isEmpty()?p.service.name:p.title);
        MainActivity.setText(artist,!on || p.title.isEmpty()?"":p.artist);
        MainActivity.setText(state,on && p.playing?"NOW PLAYING":on?"PAUSED":"MUSIC");
        Ui.enable(play,on);Ui.enable(prev,on);Ui.enable(next,on);
        String desc=on && p.playing?"Pause music":"Play music";
        if(!desc.contentEquals(play.getContentDescription())){play.setContentDescription(desc);play.setImageDrawable(u.icon(on && p.playing?R.drawable.ic_pause:R.drawable.ic_play,BG));}
    }
}
