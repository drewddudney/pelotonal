package app.homegym.bike;

import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/** Music tab: a slim toolbar above YouTube Music's own web player (owned by MusicPlayer). */
final class MusicScreen {
    private MusicScreen(){}

    /** Above the page, as plain controls on one line: page back, reload and home; play controls; the page's size; the account. */
    static void toolbar(MainActivity a){
        Ui u=a.u;MusicPlayer m=a.music;MusicPlayer.Service s=m.service;
        m.bar.setVisibility(s==null?View.GONE:View.VISIBLE);
        if(s==null)return;
        LinearLayout bar=u.row();bar.setPadding(Math.max(0,a.padL()-u.dp(12)),0,a.padR(),0);
        bar.addView(u.iconButton(R.drawable.ic_back,"Page back",48,0,SECONDARY,m::back));
        bar.addView(u.iconButton(R.drawable.ic_refresh,"Reload page",48,0,SECONDARY,m::reload));
        bar.addView(u.iconButton(R.drawable.ic_home,"YouTube Music home",48,0,SECONDARY,m::home));bar.addView(u.space(32));
        bar.addView(u.fill());
        m.transportChanged=null;
        addTransport(u,bar,m);
        // How big the page draws: Large is the bike's own 1280-pixel page, Small a desktop monitor's 1920.
        int selected=0;for(int i=0;i<MusicPlayer.WIDTHS.length;i++)if(MusicPlayer.WIDTHS[i]==m.width())selected=i;
        View size=u.segmented(MusicPlayer.SIZE_NAMES,selected,i->m.setWidth(MusicPlayer.WIDTHS[i]));
        size.setContentDescription("Page size");bar.addView(size);bar.addView(u.space(24));
        String account=StreamingAccount.label(a,s.id);
        TextView accountButton=u.quietLink(account.isEmpty()?"Account":account,m::account);accountButton.setMaxWidth(u.dp(190));accountButton.setSingleLine(true);accountButton.setEllipsize(android.text.TextUtils.TruncateAt.END);
        accountButton.setContentDescription(s.name+" account settings");bar.addView(accountButton);
        m.bar.removeAllViews();m.bar.addView(bar,new FrameLayout.LayoutParams(-1,-1));
    }
    private static void addTransport(Ui u,LinearLayout bar,MusicPlayer player){
        TextView status=u.caption("");status.setSingleLine(true);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        bar.addView(status);
        ImageView previous=u.iconButton(R.drawable.ic_skip_previous,"Previous track",48,0,SECONDARY,player::previous);
        ImageView play=u.iconButton(R.drawable.ic_play,"Play music",48,0,SECONDARY,player::toggle);
        ImageView next=u.iconButton(R.drawable.ic_skip_next,"Next track",48,0,SECONDARY,player::next);
        bar.addView(previous);bar.addView(play);bar.addView(next);bar.addView(u.space(16));
        player.transportChanged=()->{
            boolean ready=player.transportReady();
            Ui.enable(previous,ready);Ui.enable(play,ready);Ui.enable(next,ready);
            String action=player.playing?"Pause music":"Play music";
            if(!action.contentEquals(play.getContentDescription())){
                play.setContentDescription(action);
                play.setImageDrawable(u.icon(player.playing?R.drawable.ic_pause:R.drawable.ic_play,SECONDARY));
            }
            MainActivity.setText(status,player.changingTrack()?"Changing track…":"");
        };
        player.transportChanged.run();
    }
}
