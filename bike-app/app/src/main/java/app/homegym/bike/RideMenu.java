package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The Ride sheet: a pull-up panel from the Ride bar's More (or a swipe up), Watch mode and Scenic. Its head is whose ride it
 * is, the clock and the miles. Below, two columns divided by a rule: Pause / Resume and End workout as two big pills side by
 * side (End in red) and the music on one line; a short list beside them (Auto resistance, Switch rider), then Go to and Watch
 * as words. With no ride going, Start ride stands alone. Opening or closing it never touches the ride.
 */
final class RideMenu {
    private RideMenu(){}
    /** What the screen hosting the menu does. Watch mode and Scenic hand navigation back to the main screen. */
    interface Callbacks extends EndRide.Done {
        void go(MainActivity.Screen screen);
        void watch(String service);
        /** Start, pause or resume the way this screen does (Watch and Scenic label their ride). */
        void toggle();
        /** The screen showing now, to mark in "Go to"; null outside the main screen. */
        default MainActivity.Screen here(){return null;}
        /** The Watch service on screen, if any. */
        default String watching(){return null;}
        /** A sheet the menu opened, so full-screen screens can hide their system bars again after it. */
        default void shown(Ui.Sheet s){}
        /** Opens the music panel, where the host has one. */
        default void music(){}
        /** Whether this host has a music panel to open (the shell does; full-screen screens use the sheet's own transport). */
        default boolean hasMusicPanel(){return false;}
    }
    private static final Object[][] SCREENS={{MainActivity.Screen.HOME,"Home"},{MainActivity.Screen.WATCH,"Watch"},
        {MainActivity.Screen.MUSIC,"Music"},{MainActivity.Screen.BOARD,"Board"},{MainActivity.Screen.HISTORY,"History"}};

    static Ui.Sheet show(Activity a,Ui u,RideService ride,Callbacks cb){
        if(ride==null)return null;
        Ui.Sheet s=u.panel(Gravity.BOTTOM,.95f);
        LinearLayout page=u.column();page.setPadding(u.m(72),u.m(4),u.m(72),u.m(40));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        Live live=new Live(a,u,ride,s,cb);
        live.head=u.row();page.addView(live.head,new LinearLayout.LayoutParams(-1,-2));
        page.addView(u.space(32));
        // Two rows of two columns on the same weights, so the rule runs straight down and Watch lines up under the list.
        live.left=u.column();live.right=u.column();live.go=u.column();live.shows=u.column();
        LinearLayout top=columns(u,live.left,live.right),bottom=columns(u,live.go,live.shows);
        live.left.setPadding(0,0,0,u.m(36));live.right.setPadding(0,0,0,u.m(36));
        page.addView(top,new LinearLayout.LayoutParams(-1,-2));page.addView(bottom,new LinearLayout.LayoutParams(-1,-2));
        live.update();
        keepImmersive(a,s);s.show();
        u.enter(live.head,20);u.enter(top,60);u.enter(bottom,110);
        live.start();
        return s;
    }
    private static LinearLayout columns(Ui u,View left,View right){
        LinearLayout cols=u.row();cols.setGravity(Gravity.TOP);
        cols.addView(left,new LinearLayout.LayoutParams(0,-2,1.15f));cols.addView(u.rule(),u.margins(new LinearLayout.LayoutParams(1,-1),32,0,32,0));
        cols.addView(right,new LinearLayout.LayoutParams(0,-2,1));
        return cols;
    }

    /** The ride's views, following it once a second while the sheet is open. */
    private static final class Live implements Runnable {
        final Activity a;final Ui u;final RideService ride;final Ui.Sheet s;final Callbacks cb;
        final Handler ui=new Handler(Looper.getMainLooper());
        LinearLayout head,left,right,go,shows;
        TextView clock,miles,autoValue,track;View musicControls,musicMore;ImageView play,prev,next;
        String shownKey;int ticks;
        Live(Activity a,Ui u,RideService ride,Ui.Sheet s,Callbacks cb){this.a=a;this.u=u;this.ride=ride;this.s=s;this.cb=cb;}
        void start(){ui.postDelayed(this,1000);}
        @Override public void run(){
            if(!s.dialog.isShowing())return;
            update();if(++ticks%2==0 && MusicPlayer.current()!=null)MusicPlayer.current().refresh();ui.postDelayed(this,1000);
        }
        boolean riding(){return ride.engine.active || ride.engine.durationMs>0;}

        /** Whose ride, its clock and miles (as on Home), and Close. Nothing else. */
        void fillHead(boolean riding){
            head.removeAllViews();clock=miles=null;
            LinearLayout words=u.row();words.setGravity(Gravity.TOP);words.setBaselineAligned(true); // the title and the numbers on one baseline
            TextView name=u.text(riderName(ride.rider),sp(34),TEXT,BOLD);
            name.setMaxWidth(u.m(680));
            name.setSingleLine(true);
            name.setEllipsize(android.text.TextUtils.TruncateAt.END);
            words.addView(name);
            if(riding){
                clock=u.number("",N_LARGE);miles=u.number("",N_LARGE);clock.setSingleLine(true);miles.setSingleLine(true);
                words.addView(u.space(44));words.addView(clock);words.addView(u.space(36));words.addView(miles);
            }
            head.addView(words,new LinearLayout.LayoutParams(0,-2,1));
            head.addView(u.iconButton(R.drawable.ic_expand_more,"Close",56,OUTLINE,SECONDARY,()->s.close(null)));
        }

        /** Pause or Resume and End workout, the same size side by side (or Start ride alone), then the music on one line. */
        void fillRide(boolean riding,boolean active){
            left.removeAllViews();
            LinearLayout pills=u.row();
            // End is the sheet's only red, so Resume is the white pill here rather than the Ride bar's red one.
            TextView primary=u.button(active?"Pause":riding?"Resume":"Start ride",active?R.drawable.ic_pause:R.drawable.ic_play,
                active?Style.SECONDARY:riding?Style.PRIMARY:Style.START,()->{cb.toggle();ui.postDelayed(this::update,150);});
            primary.setContentDescription(active?"Pause workout":riding?"Resume workout":"Start workout");primary.setTextSize(sp(28));
            pills.addView(primary,new LinearLayout.LayoutParams(0,u.m(96),1));
            if(riding){
                TextView end=u.button("End workout",R.drawable.ic_stop,Style.DANGER,()->s.close(()->{Ui.Sheet sheet=EndRide.ask(a,u,ride,cb);if(sheet!=null)cb.shown(sheet);}));
                end.setContentDescription("End workout");end.setTextSize(sp(28));
                android.graphics.drawable.GradientDrawable stop=u.shape(TEXT,2);stop.setBounds(0,0,u.m(18),u.m(18));end.setCompoundDrawablesRelative(stop,null,null,null); // solid, as the pause glyph beside it
                pills.addView(u.space(24));pills.addView(end,new LinearLayout.LayoutParams(0,u.m(96),1));
            }
            left.addView(pills,new LinearLayout.LayoutParams(-1,-2));
            fillMusic();
        }
        private static MusicPlayer player(){MusicPlayer p=MusicPlayer.current();return p!=null && p.loaded()?p:null;}
        /**
         * The music on one line: the note, what's playing (the artist too when the line has room), then previous / play-pause /
         * next. Where the host has a music panel, the words open it; with nothing playing yet they read "Music ›" and lead there.
         */
        void fillMusic(){
            track=null;musicControls=musicMore=null;
            left.addView(u.space(28));left.addView(u.divider());
            LinearLayout line=u.row();line.setMinimumHeight(u.m(100));line.setPadding(0,u.m(10),0,u.m(10));
            LinearLayout words=u.row();
            words.addView(u.glyph(R.drawable.ic_music,TERTIARY,26));words.addView(u.space(18));
            track=u.text("",sp(24),TEXT,MEDIUM);track.setSingleLine(true);track.setEllipsize(android.text.TextUtils.TruncateAt.END);
            track.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->{if(r-l!=or-ol)v.post(this::paintMusic);}); // the artist depends on the room
            words.addView(track,new LinearLayout.LayoutParams(0,-2,1));
            if(cb.hasMusicPanel()){
                musicMore=u.glyph(R.drawable.ic_chevron,IDLE,20);words.addView(u.space(16));words.addView(musicMore);
                words.setContentDescription("Open the music panel");u.tappable(words,8,()->s.close(cb::music));
                words.setPadding(0,u.m(14),u.m(8),u.m(14));
            }
            line.addView(words,new LinearLayout.LayoutParams(0,-2,1));
            LinearLayout controls=u.row();
            prev=u.iconButton(R.drawable.ic_skip_previous,"Previous track",56,0,TEXT,()->{MusicPlayer p=player();if(p!=null){p.previous();soon();}});
            play=u.iconButton(R.drawable.ic_play,"Play music",64,0,BG,()->{MusicPlayer p=player();if(p!=null){p.toggle();soon();}});
            play.setBackground(u.pressable(u.shape(0xffffffff,32),32)); // the white circle, as in the music panel
            next=u.iconButton(R.drawable.ic_skip_next,"Next track",56,0,TEXT,()->{MusicPlayer p=player();if(p!=null){p.next();soon();}});
            controls.addView(u.space(24));controls.addView(prev);controls.addView(u.space(12));controls.addView(play);controls.addView(u.space(12));controls.addView(next);
            musicControls=controls;line.addView(controls);
            left.addView(line,new LinearLayout.LayoutParams(-1,-2));left.addView(u.divider());
            paintMusic();
        }
        /** Sites take a moment to answer a press; look again shortly after, as the music panel does. */
        private void soon(){ui.postDelayed(this::paintMusic,450);ui.postDelayed(this::paintMusic,1600);}
        void paintMusic(){
            if(track==null)return;
            MusicPlayer p=player();boolean on=p!=null;
            String title=!on?(cb.hasMusicPanel()?"Music":"Not playing"):p.title.isEmpty()?p.service.name:p.title;
            String full=on && !p.title.isEmpty() && !p.artist.isEmpty()?title+"  ·  "+p.artist:title;
            int room=track.getWidth()-track.getPaddingLeft()-track.getPaddingRight();
            MainActivity.setText(track,room>0 && track.getPaint().measureText(full)>room?title:full);
            int controls=on?View.VISIBLE:View.GONE;if(musicControls.getVisibility()!=controls)musicControls.setVisibility(controls);
            if(musicMore!=null){int more=on?View.GONE:View.VISIBLE;if(musicMore.getVisibility()!=more)musicMore.setVisibility(more);}
            Ui.enable(play,on);Ui.enable(prev,on);Ui.enable(next,on);
            String desc=on && p.playing?"Pause music":"Play music";
            if(!desc.contentEquals(play.getContentDescription())){play.setContentDescription(desc);play.setImageDrawable(u.icon(on && p.playing?R.drawable.ic_pause:R.drawable.ic_play,BG));}
        }

        /** The short list: plain rows, a value where there is one, no sublines. */
        void fillList(){
            right.removeAllViews();autoValue=null;
            ArrayList<View> rows=new ArrayList<>();
            autoValue=u.rowValue("");
            rows.add(row("Auto resistance",autoValue,"Auto resistance",()->s.close(()->cb.shown(ResistanceControl.show(a,u,ride)))));
            if(Household.riders().size()>1)rows.add(row("Switch rider",null,"Switch rider",
                ()->RiderPicker.switchRider(a,u,ride,this::update,cb::shown)));
            u.rows(right,rows.toArray(new View[0]));
        }
        /** A plain row: words, a value, the chevron; the whole row is the target. */
        private LinearLayout row(String label,View value,String desc,Runnable action){
            LinearLayout r=u.row();r.setMinimumHeight(u.m(84));r.setPadding(0,u.m(16),0,u.m(16));
            r.addView(u.text(label,sp(24),TEXT,MEDIUM),new LinearLayout.LayoutParams(0,-2,1));r.addView(u.space(24));
            if(value!=null){r.addView(value);r.addView(u.space(16));}
            r.addView(u.glyph(R.drawable.ic_chevron,IDLE,20));
            r.setContentDescription(desc);u.tappable(r,8,action);return r;
        }

        /** Go to and Watch as compact rows of words: the screen or show on now underlined. */
        void fillPlaces(){
            go.removeAllViews();shows.removeAllViews();
            Flow screens=new Flow(a,u.m(28),0);
            MainActivity.Screen here=cb.here();
            for(Object[] sc:SCREENS){
                MainActivity.Screen target=(MainActivity.Screen)sc[0];String name=(String)sc[1];
                TextView w=word(name,target==here,()->s.close(()->cb.go(target)));w.setContentDescription("Go to "+name);screens.addView(w);
            }
            go.addView(place("Go to",screens),new LinearLayout.LayoutParams(-1,-2));
            Flow services=new Flow(a,u.m(28),0);
            for(WatchActivity.Service sv:WatchActivity.SERVICES){
                String id=sv.id;TextView w=word(sv.name,id.equals(cb.watching()),()->s.close(()->{if(!id.equals(cb.watching()))cb.watch(id);}));
                w.setContentDescription("Watch "+sv.name);services.addView(w);
            }
            shows.addView(place("Watch",services),new LinearLayout.LayoutParams(-1,-2));
        }
        /** "GO TO  Home  Watch …": the eyebrow beside the words, centred on their first line. */
        private View place(String label,Flow words){
            LinearLayout r=u.row();r.setGravity(Gravity.TOP);
            TextView eyebrow=u.eyebrow(label);eyebrow.setMinHeight(u.dp(44));eyebrow.setGravity(Gravity.CENTER_VERTICAL);
            r.addView(eyebrow,new LinearLayout.LayoutParams(u.m(116),-2));r.addView(words,new LinearLayout.LayoutParams(0,-2,1));
            return r;
        }
        /** A place as words: white, the current one underlined. */
        private TextView word(String label,boolean current,Runnable go){
            TextView t=u.chip(label,current,go);t.setTextSize(sp(24));t.setTextColor(current?TEXT:SECONDARY);return t;
        }

        void update(){
            boolean riding=riding(),active=ride.engine.active;RideEngine e=ride.engine;
            String key=riding+":"+active+":"+ride.rider;
            if(!key.equals(shownKey)){shownKey=key;fillHead(riding);fillRide(riding,active);fillList();fillPlaces();}
            if(clock!=null){
                MainActivity.setText(clock,Ui.clock(e.durationMs));
                String mi=Ui.miles(e.distanceMeters);if(!mi.equals(miles.getTag())){miles.setTag(mi);miles.setText(Ui.withUnit(mi,"mi",sp(26),null));}
            }
            if(autoValue!=null)MainActivity.setText(autoValue,ride.resistance.enabled?ride.resistanceLabel():"Off");
            paintMusic();
        }
    }

    /** Words that wrap onto the next line when the column runs out (Go to, Watch). */
    static final class Flow extends ViewGroup {
        private final int gapX,gapY;
        Flow(Context c,int gapX,int gapY){super(c);this.gapX=gapX;this.gapY=gapY;}
        @Override protected void onMeasure(int ws,int hs){
            int max=MeasureSpec.getSize(ws);boolean bounded=MeasureSpec.getMode(ws)!=MeasureSpec.UNSPECIFIED;
            int x=0,y=0,line=0,widest=0;
            for(int i=0;i<getChildCount();i++){
                View c=getChildAt(i);if(c.getVisibility()==GONE)continue;
                c.measure(MeasureSpec.makeMeasureSpec(max,bounded?MeasureSpec.AT_MOST:MeasureSpec.UNSPECIFIED),MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED));
                int w=c.getMeasuredWidth();
                if(x>0 && bounded && x+gapX+w>max){y+=line+gapY;x=0;line=0;}
                x+=(x>0?gapX:0)+w;line=Math.max(line,c.getMeasuredHeight());widest=Math.max(widest,x);
            }
            setMeasuredDimension(MeasureSpec.getMode(ws)==MeasureSpec.EXACTLY?max:widest,y+line);
        }
        @Override protected void onLayout(boolean changed,int l,int t,int r,int b){
            int max=r-l,x=0,y=0,line=0;
            for(int i=0;i<getChildCount();i++){
                View c=getChildAt(i);if(c.getVisibility()==GONE)continue;
                int w=c.getMeasuredWidth(),h=c.getMeasuredHeight();
                if(x>0 && x+gapX+w>max){y+=line+gapY;x=0;line=0;}
                if(x>0)x+=gapX;
                c.layout(x,y,x+w,y+h);x+=w;line=Math.max(line,h);
            }
        }
    }
    /** On full-screen screens (Watch, Scenic) the menu shouldn't bring the system bars back. */
    static void keepImmersive(Activity a,Ui.Sheet s){
        int flags=a.getWindow().getDecorView().getWindowSystemUiVisibility();Window w=s.dialog.getWindow();
        if(w==null || (flags&View.SYSTEM_UI_FLAG_HIDE_NAVIGATION)==0)return;
        w.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE);
        s.dialog.setOnShowListener(d->{w.getDecorView().setSystemUiVisibility(flags);w.clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE);});
    }
}
