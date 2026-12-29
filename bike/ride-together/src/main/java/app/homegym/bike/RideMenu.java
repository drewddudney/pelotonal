package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.*;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The ride menu: one sheet over whatever is on, from the deck's and the dock's arrow or a swipe up. From the top: whose ride it is
 * (and Switch Rider) and how far; Pause (or Resume, or Start) and End Ride; what this screen can do besides the ride (a show's Volume,
 * Mini Player, Reload…) as round buttons; a short list (Auto Resistance, Heart Rate); the music on one line while a service is open;
 * the shows, when the ride can go on with one; and, where the screen has no tabs of its own, the other pages. What can't be used now
 * isn't there. Opening or closing it never touches the ride.
 */
final class RideMenu {
    private RideMenu(){}
    /** What the screen hosting the menu does. Watch mode and the class player hand navigation back to the main screen. */
    interface Callbacks extends EndRide.Done {
        void go(MainActivity.Screen screen);
        void watch(String service);
        /** Start, pause or resume the way this screen does (Watch labels its ride; the player moves its video with it). */
        void toggle();
        /** The Watch service on screen, if any. */
        default String watching(){return null;}
        /** A sheet the menu opened, so full-screen screens can hide their system bars again after it. */
        default void shown(Ui.Sheet s){}
        /** The music panel, where the host has one to open (the shell and games do; full-screen screens use the menu's own controls). */
        default void music(){}
        default boolean hasMusicPanel(){return false;}
        /** Whether this screen offers Auto resistance. */
        default boolean offersAuto(){return true;}
        /** Whether the screen's own tabs are in reach (the main screen): the menu doesn't list the screens a second time. */
        default boolean hasTabs(){return false;}
        /** What this screen can do besides the ride. The menu closes first, then does it. */
        default List<Act> acts(){return Collections.emptyList();}
        /** Pairs a heart rate strap, where the host can (the main screen); null elsewhere. */
        default Runnable findStrap(){return null;}
    }
    /** One of a screen's own actions: a mark in a circle with its name under it. */
    static final class Act {
        final int icon;final String name;final Runnable run;
        Act(int icon,String name,Runnable run){this.icon=icon;this.name=name;this.run=run;}
    }
    /** The month's race beside the ride, for a screen's own actions: nothing where there is none. */
    static List<Act> race(String rider,Runnable open){return Household.board(rider)?Collections.singletonList(new Act(R.drawable.ic_board,"Race",open)):Collections.emptyList();}

    static Ui.Sheet show(Activity a,Ui u,RideService ride,Callbacks cb){
        if(ride==null)return null;
        Ui.Sheet s=u.panel(Gravity.BOTTOM,.95f).wide(1240);
        LinearLayout page=u.column();page.setPadding(u.m(64),u.m(12),u.m(64),u.m(48));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        Live live=new Live(a,u,ride,s,cb);
        page.addView(live.head,Ui.lp(-1,-2));page.addView(live.pills,under(u,28));
        List<Act> acts=cb.acts();if(!acts.isEmpty())page.addView(live.acts(acts),under(u,30));
        page.addView(live.list,under(u,14));live.rest(page);
        live.update();keepImmersive(a,s);s.show();live.start();
        return s;
    }
    private static LinearLayout.LayoutParams under(Ui u,float px){LinearLayout.LayoutParams p=Ui.lp(-1,-2);p.topMargin=u.m(px);return p;}
    /** What is being ridden, in the words History will use. */
    static String title(RideService r){return !r.classTitle.isEmpty()?Ui.cleanTitle(r.classTitle):!r.gameTitle.isEmpty()?RideText.title(r.gameTitle):"Free Ride";}
    /** What Auto is doing, beside a name that says Auto already: "On · 38", "Knob", "Stopped" or "Off". */
    static String auto(AutoResistance p,int goal){
        switch(AutoWords.who(p)){
            case AUTO:return AutoWords.brief(p,goal).replaceFirst("^Auto","On");
            case KNOB:return "Knob";
            case STOPPED:return "Stopped";
            default:return "Off";
        }
    }
    /** What this ride has to finish before it may become a show, a scenic route, another game or another class (RiderRules.finishFirst); "" when it's free. */
    static String finishFirst(RideService r,String next,String name){
        return r==null?"":RiderRules.finishFirst(r.engine.active || r.engine.durationMs>0,r.rideMode,r.gameTitle,r.classUrl,r.classIsOver(),next,name);
    }

    /** The ride's views, following it once a second while the sheet is open. */
    private static final class Live implements Runnable {
        final Activity a;final Ui u;final RideService ride;final Ui.Sheet s;final Callbacks cb;
        final Handler ui=new Handler(Looper.getMainLooper());
        final LinearLayout head,pills,list;private View shows;
        TextView facts,autoValue,heartValue,track,artist;ImageView play,prev,next;
        String shownKey;int ticks;
        Live(Activity a,Ui u,RideService ride,Ui.Sheet s,Callbacks cb){
            this.a=a;this.u=u;this.ride=ride;this.s=s;this.cb=cb;head=u.row();pills=u.row();list=u.column();
        }
        void start(){ui.postDelayed(this,1000);}
        @Override public void run(){
            if(!s.dialog.isShowing())return;
            if(a.isFinishing() || a.isDestroyed()){s.dialog.dismiss();return;} // the page under it has gone: a menu doesn't outlive it
            update();if(++ticks%2==0 && MusicPlayer.current()!=null)MusicPlayer.current().refresh();ui.postDelayed(this,1000);
        }
        boolean riding(){return ride.engine.active || ride.engine.durationMs>0;}

        /** The rider's picture, what they're riding, and under it their name, the clock and the miles; someone else can take over here. */
        void fillHead(boolean riding){
            head.removeAllViews();head.addView(u.avatar(ride.rider,48));head.addView(u.space(24));
            LinearLayout words=u.column();
            TextView title=u.text(riding?title(ride):"Ready to Ride",sp(32),TEXT,BOLD);title.setSingleLine(true);title.setEllipsize(android.text.TextUtils.TruncateAt.END);words.addView(title);
            facts=u.text("",sp(24),TERTIARY,MEDIUM);facts.setSingleLine(true);facts.setFontFeatureSettings("tnum");words.addView(u.space(6));words.addView(facts);
            head.addView(words,Ui.weight(1));head.addView(u.space(32));
            if(Household.riders().size()>1){
                TextView other=u.button("Switch Rider",0,Style.SECONDARY,()->RiderPicker.switchRider(a,u,ride,this::update,cb::shown));other.setTextSize(sp(24));
                head.addView(other,Ui.lp(-2,u.m(84)));head.addView(u.space(16));
            }
            head.addView(u.iconButton(R.drawable.ic_expand_more,"Close",56,GLASS,TEXT,()->s.close(null)));
        }
        private long began=-BarRules.SETTLE_MS;
        /** A second quick tap on Start Ride lands on what stands there then; it isn't meant for that. */
        private boolean settled(){return BarRules.meant(SystemClock.uptimeMillis()-began);}
        /** Pause or Resume and End Ride, the same size side by side; Start Ride alone. */
        void fillPills(boolean riding,boolean active){
            pills.removeAllViews();
            RideTarget target=new RideTarget(ride);
            TextView go=u.button(active?"Pause":riding?"Resume":"Start Ride",active?R.drawable.ic_pause:R.drawable.rt_ic_play,active?Style.SECONDARY:Style.START,()->{
                if(!settled() || a.isFinishing() || a.isDestroyed())return;
                if(target.matches(ride)){if(!riding)began=SystemClock.uptimeMillis();cb.toggle();} // else the pedals or the watch did it a moment ago
                ui.postDelayed(this::update,150);
            });
            go.setContentDescription(active?"Pause ride":riding?"Resume ride":"Start ride");go.setTextSize(sp(28));
            pills.addView(go,new LinearLayout.LayoutParams(0,u.m(88),1));
            if(!riding)return;
            TextView end=u.button("End Ride",R.drawable.ic_stop,Style.DANGER,()->{
                if(settled() && target.sameRide(ride))s.close(()->{
                    if(!target.sameRide(ride) || a.isFinishing() || a.isDestroyed())return;
                    Ui.Sheet sheet=EndRide.ask(a,u,ride,cb);if(sheet!=null)cb.shown(sheet);
                });
            });
            end.setContentDescription("End ride");end.setTextSize(sp(28));
            pills.addView(u.space(20));pills.addView(end,new LinearLayout.LayoutParams(0,u.m(88),1));
        }
        /** The screen's own actions, evenly across the sheet. */
        View acts(List<Act> acts){
            LinearLayout r=u.row();
            for(Act act:acts){
                LinearLayout c=u.column();c.setGravity(Gravity.CENTER_HORIZONTAL);
                FrameLayout circle=new FrameLayout(a);circle.setBackground(u.oval(RAISED));circle.addView(u.glyph(act.icon,TEXT,36),new FrameLayout.LayoutParams(u.m(36),u.m(36),Gravity.CENTER));
                c.addView(circle,Ui.lp(u.m(84),u.m(84)));c.addView(u.space(10));
                TextView name=u.text(act.name,sp(21),SECONDARY,MEDIUM);name.setSingleLine(true);c.addView(name,Ui.wrap());
                c.setContentDescription(act.name);u.tappable(c,16,()->s.close(act.run));r.addView(c,Ui.weight(1));
            }
            return r;
        }

        /** The short list: a name, what it is now, an arrow. */
        void fillList(){
            list.removeAllViews();autoValue=null;ArrayList<View> rows=new ArrayList<>();
            if(cb.offersAuto()){autoValue=u.rowValue("");rows.add(row("Auto Resistance",autoValue,()->s.close(()->cb.shown(ResistanceControl.show(a,u,ride)))));}
            heartValue=u.rowValue("");rows.add(row("Heart Rate",heartValue,()->s.close(()->cb.shown(HeartSheet.show(a,u,ride,cb.findStrap())))));
            u.rows(list,rows.toArray(new View[0]));
        }
        private LinearLayout row(String label,TextView value,Runnable action){
            LinearLayout r=u.row();r.setMinimumHeight(u.m(84));r.addView(u.text(label,T_SUBHEAD,TEXT,MEDIUM),Ui.weight(1));r.addView(u.space(24));
            if(value!=null){value.setSingleLine(true);value.setFontFeatureSettings("tnum");r.addView(value);r.addView(u.space(14));}
            r.addView(u.glyph(R.drawable.ic_chevron,FAINT,28));r.setContentDescription(label);u.tappable(r,12,action);return r;
        }

        private static MusicPlayer player(){MusicPlayer p=MusicPlayer.current();return p!=null && p.loaded()?p:null;}
        /** Under the list, each only when it can be used now (as the menu opens: nothing moves under a finger): the music, the shows, the other pages. */
        void rest(LinearLayout page){
            boolean music=player()!=null,watch=showsOpen(),places=!cb.hasTabs();if(!music && !watch && !places)return;
            page.addView(u.divider());if(music)page.addView(music(),Ui.lp(-1,-2));
            if(watch)page.addView(shows=services(),under(u,music?6:18));if(places)page.addView(places(),under(u,music || watch?14:18));
        }
        /** A show is on, or nothing has to be finished before one. */
        private boolean showsOpen(){return cb.watching()!=null || finishFirst(ride,"watch","").isEmpty();}
        /** The music on one line: what's playing, then previous, play or pause, next. Where the host has a music panel the words open it. */
        View music(){
            LinearLayout line=u.row();line.setMinimumHeight(u.m(116));
            LinearLayout words=u.row();FrameLayout cover=new FrameLayout(a);cover.setBackground(u.shape(RAISED,16/1.5f));
            cover.addView(u.glyph(R.drawable.ic_music,SECONDARY,34),new FrameLayout.LayoutParams(u.m(34),u.m(34),Gravity.CENTER));words.addView(cover,Ui.lp(u.m(72),u.m(72)));words.addView(u.space(22));
            LinearLayout names=u.column();track=u.text("",T_SUBHEAD,TEXT,SEMIBOLD);artist=u.text("",sp(22),TERTIARY,MEDIUM);
            for(TextView t:new TextView[]{track,artist}){t.setSingleLine(true);t.setEllipsize(android.text.TextUtils.TruncateAt.END);names.addView(t,Ui.lp(-1,-2));}
            ((LinearLayout.LayoutParams)artist.getLayoutParams()).topMargin=u.m(4);words.addView(names,Ui.weight(1));
            if(cb.hasMusicPanel()){
                words.setContentDescription("Open the music panel");u.tappable(words,12,()->s.close(cb::music));
            }
            line.addView(words,Ui.weight(1));
            LinearLayout controls=u.row();
            prev=u.iconButton(R.drawable.ic_skip_previous,"Previous track",56,0,TEXT,()->{MusicPlayer p=player();if(p!=null && p.canSkip()){p.previous();soon();}});
            play=u.iconButton(R.drawable.rt_ic_play,"Play music",56,0,BG,()->{MusicPlayer p=player();if(p!=null){p.toggle();soon();}});
            play.setBackground(u.pressable(u.shape(TEXT,200),200));
            next=u.iconButton(R.drawable.ic_skip_next,"Next track",56,0,TEXT,()->{MusicPlayer p=player();if(p!=null && p.canSkip()){p.next();soon();}});
            controls.addView(u.space(24));controls.addView(prev);controls.addView(u.space(12));controls.addView(play);controls.addView(u.space(12));controls.addView(next);
            line.addView(controls);paintMusic();return line;
        }
        /** Sites take a moment to answer a press; look again shortly after, as the music panel does. */
        private void soon(){ui.postDelayed(this::paintMusic,450);ui.postDelayed(this::paintMusic,1600);}
        void paintMusic(){
            if(track==null)return;
            MusicPlayer p=player();boolean on=p!=null,local=on && p.canControl();
            MainActivity.setText(track,!on || !local?"Music":p.title.isEmpty()?p.service.name:p.title);
            String by=!on?"Nothing playing":!local?"Not playing on this bike":p.title.isEmpty()?p.playing?"Playing":"Paused":p.artist;
            MainActivity.setText(artist,by);artist.setVisibility(by.isEmpty()?View.GONE:View.VISIBLE);
            Ui.enable(play,local);Ui.enable(prev,local && p.canSkip());Ui.enable(next,local && p.canSkip());
            String desc=on && p.playing?"Pause music":"Play music";
            if(!desc.contentEquals(play.getContentDescription())){play.setContentDescription(desc);play.setImageDrawable(u.icon(on && p.playing?R.drawable.ic_pause:R.drawable.rt_ic_play,BG));}
        }

        /** The shows: the one that's on is lit. */
        private View services(){
            LinearLayout row=place("Shows");
            for(WatchActivity.Service sv:WatchActivity.SERVICES){
                String id=sv.id;boolean on=id.equals(cb.watching());pill(row,sv.name,on,()->s.close(()->{if(!on)cb.watch(id);})).setContentDescription("Watch "+sv.name);
            }
            return row;
        }
        /** The other pages, by the names they have in the dock. */
        private View places(){
            LinearLayout row=place("Go to");
            for(MainActivity.Screen page:Studio.screens(a,ride.rider))pill(row,Studio.name(page),false,()->s.close(()->cb.go(page))).setContentDescription("Go to "+Studio.name(page));
            return row;
        }
        private LinearLayout place(String name){LinearLayout r=u.row();r.addView(u.text(name,sp(22),TERTIARY,MEDIUM),Ui.lp(u.m(104),-2));return r;}
        private TextView pill(LinearLayout into,String name,boolean on,Runnable go){
            TextView b=u.button(name,0,on?Style.LIGHT:Style.SECONDARY,go);b.setTextSize(sp(23));b.setSelected(on);b.setPadding(u.m(8),0,u.m(8),0);
            LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(0,u.m(84),1);if(into.getChildCount()>1)p.leftMargin=u.m(12);into.addView(b,p);return b;
        }

        void update(){
            boolean riding=riding(),active=ride.engine.active;RideEngine e=ride.engine;
            String key=riding+":"+active+":"+ride.sessionId+":"+ride.rider+":"+ride.rideMode+":"+ride.classUrl.isEmpty()+":"+title(ride);
            if(!key.equals(shownKey)){shownKey=key;fillHead(riding);fillPills(riding,active);fillList();}
            if(shows!=null)shows.setVisibility(showsOpen()?View.VISIBLE:View.INVISIBLE); // a class begun from this menu: its place stays, so that nothing moves
            MainActivity.setText(facts,riding?riderName(ride.rider)+" · "+Ui.clock(e.durationMs)+" · "+RideText.distance(e)+" mi":riderName(ride.rider));
            if(autoValue!=null){AutoResistance p=ride.resistance;MainActivity.setText(autoValue,auto(p,p.goal(e.durationMs)));}
            boolean heard=ride.heartFresh();int zone=HeartSheet.liveZone(ride);
            MainActivity.setText(heartValue,heard?RideText.sensor(ride.heart.bpm)+" bpm"+(zone>0?" · Zone "+zone:""):ride.heartStatus.isEmpty()?"No reading":ride.heartStatus);
            paintMusic();
        }
    }
    /** On full-screen screens (Watch, the player) the menu shouldn't bring the system bars back. */
    static void keepImmersive(Activity a,Ui.Sheet s){
        int flags=a.getWindow().getDecorView().getWindowSystemUiVisibility();Window w=s.dialog.getWindow();
        if(w==null || (flags&View.SYSTEM_UI_FLAG_HIDE_NAVIGATION)==0)return;
        w.addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE);
        s.dialog.setOnShowListener(d->{w.getDecorView().setSystemUiVisibility(flags);w.clearFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE);});
    }
}
