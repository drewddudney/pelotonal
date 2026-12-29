package app.homegym.bike;

import android.graphics.drawable.Drawable;
import android.graphics.drawable.InsetDrawable;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * The Music page's head, on the line every page has its title on: the page's own way around at the left, previous, play and next in the
 * middle over the dock, how large the service draws and whose account it is at the right. YouTube Music's own web player
 * (owned by {@link MusicPlayer}) fills everything under it.
 */
final class MusicScreen {
    private MusicScreen(){}
    /** Mockup px: how high a target in the head is, and how far from the right the shell's own buttons begin. */
    private static final int SPOT=84, CORNER=280;
    /** The page's sizes from small to large, as letters. */
    private static final int[] LETTERS={21,28,37};

    static void toolbar(MainActivity a){
        Ui u=a.u;MusicPlayer m=a.music;MusicPlayer.Service s=m.service;FrameLayout head=m.bar;
        head.removeAllViews();m.qaState=null;m.transportChanged=null;
        TextView title=u.pageTitle("Music");title.setGravity(Gravity.CENTER_VERTICAL);u.at(head,title,Studio.EDGE,3,-2,SPOT);
        if(s==null)return; // no web engine: the page under this says what to do
        // Only in QA builds: a tap on the title goes to the test tone and back.
        if(BuildFlags.QA)u.tappable(title,12,()->a.chooseMusic(s==MusicPlayer.QA_LOCAL?MusicPlayer.YT_MUSIC:MusicPlayer.QA_LOCAL)).setContentDescription("QA audio");
        LinearLayout around=u.row();
        around.addView(u.iconButton(R.drawable.ic_back,"Page back",56,0,TEXT,m::back));
        around.addView(u.iconButton(R.drawable.rt_ic_refresh,"Reload page",56,0,TEXT,m::reload));
        around.addView(u.iconButton(R.drawable.ic_home,"YouTube Music home",56,0,TEXT,m::home));
        u.at(head,track(u,around),262,3,-2,SPOT);
        if(s==MusicPlayer.QA_LOCAL){
            m.qaState=u.text("QA music state "+(m.playing?1:0),sp(24),GOLD,SEMIBOLD);m.qaState.setGravity(Gravity.CENTER_VERTICAL);u.end(head,m.qaState,CORNER,3,-2,SPOT);
        }else{transport(u,head,m);u.end(head,page(a,u,m,s),CORNER,3,-2,SPOT);}
    }
    /** {@code d} with air over and under it: what is 64 px high to look at is 84 to touch, as the shell's own buttons are. */
    private static Drawable slim(Ui u,float air,Drawable d){return new InsetDrawable(d,0,u.m(air),0,u.m(air));}
    /** Three buttons side by side in one grey track, the chosen one lit. */
    private static LinearLayout track(Ui u,LinearLayout row){
        row.setBackground(slim(u,10,u.shape(SURFACE,200)));row.setPadding(u.m(4),0,u.m(4),0);
        for(int i=0;i<row.getChildCount();i++){
            View v=row.getChildAt(i);int in=v instanceof ImageView?u.m(22):0;v.setLayoutParams(Ui.lp(u.m(SPOT),u.m(SPOT)));
            v.setForeground(null);v.setBackground(slim(u,14,u.pressable(u.shape(v.isSelected()?THUMB:0,200),200)));v.setPadding(in,in,in,in);
        }
        return row;
    }
    /** Previous, play, next, in the middle of the screen. */
    private static void transport(Ui u,FrameLayout head,MusicPlayer m){
        TextView status=u.text("",sp(24),SECONDARY,MEDIUM);status.setSingleLine(true);status.setGravity(Gravity.CENTER_VERTICAL|Gravity.END);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);u.at(head,status,540,3,264,SPOT);
        ImageView previous=u.iconButton(R.drawable.ic_skip_previous,"Previous track",56,0,TEXT,m::previous),next=u.iconButton(R.drawable.ic_skip_next,"Next track",56,0,TEXT,m::next),
            play=u.iconButton(R.drawable.rt_ic_play,"Play music",56,0,BG,m::toggle);
        int in=play.getPaddingTop();play.setBackground(new InsetDrawable(u.pressable(u.shape(TEXT,200),200),u.m(3)));play.setPadding(in,in,in,in);
        u.at(head,previous,820,3,SPOT,SPOT);u.at(head,play,918,3,SPOT,SPOT);u.at(head,next,1016,3,SPOT,SPOT);
        m.transportChanged=()->{
            boolean ready=m.transportReady();for(View v:new View[]{previous,play,next})Ui.enable(v,ready);
            String action=m.playing?"Pause music":"Play music";
            if(!action.contentEquals(play.getContentDescription())){play.setContentDescription(action);play.setImageDrawable(u.icon(m.playing?R.drawable.ic_pause:R.drawable.rt_ic_play,BG));}
            MainActivity.setText(status,m.changingTrack()?"Changing track…":"");
        };
        m.transportChanged.run();
    }
    /** How large the page draws (Large is the bike's own 1280-pixel page, Small a desktop monitor's 1920), and the account. */
    private static View page(MainActivity a,Ui u,MusicPlayer m,MusicPlayer.Service s){
        int n=MusicPlayer.WIDTHS.length,chosen=0;for(int i=0;i<n;i++)if(MusicPlayer.WIDTHS[i]==m.width())chosen=n-1-i;
        LinearLayout r=u.row(),size=u.segmented(new String[]{"A","A","A"},chosen,i->{m.setWidth(MusicPlayer.WIDTHS[n-1-i]);toolbar(a);});size.setContentDescription("Page size");
        for(int i=0;i<n;i++){TextView letter=(TextView)size.getChildAt(i);letter.setTextSize(sp(LETTERS[i]));letter.setContentDescription(MusicPlayer.SIZE_NAMES[n-1-i]);}
        String label=StreamingAccount.label(a,s.id);TextView account=u.button(label.isEmpty()?"Account":label,0,Style.SECONDARY,m::account);
        account.setBackground(slim(u,10,u.pressable(u.shape(SURFACE,200),200)));account.setPadding(u.m(28),0,u.m(28),0);account.setMaxWidth(u.m(240));account.setEllipsize(TextUtils.TruncateAt.END);
        account.setContentDescription(s.name+" account settings");
        r.addView(track(u,size));r.addView(u.space(16));r.addView(account,Ui.lp(-2,u.m(SPOT)));return r;
    }
}
