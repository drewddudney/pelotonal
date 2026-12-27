package app.homegym.bike;

import android.app.Activity;
import android.os.Handler;
import android.os.Looper;
import android.widget.FrameLayout;
import static app.homegym.bike.Ui.*;

/**
 * Side panels over a screen: the music panel from the right edge, with its slim tab there,
 * and the month's race from the left, which has no tab (it opens from More, Home's race line and the Board). Hosts only mount it
 * and forward changes; everything inside belongs here. One panel opens at a time, an open panel follows the ride about once a
 * second, and nothing in a panel starts, stops or alters a ride.
 */
final class EdgeDrawers implements EdgeTab.Listener {
    /** What a host screen offers the tabs. MainActivity, WatchActivity and ScenicActivity each provide one. */
    interface Host {
        /** The bound ride service, or null while binding. */
        RideService ride();
        /** Opens a main screen (Watch mode and Scenic hand this back to MainActivity). */
        void go(MainActivity.Screen screen);
    }
    private final Activity a;private final Ui u;private final Host host;
    private final FrameLayout layer;
    private EdgeTab race,music;
    private RiderProfiles raceProfiles=Household.profiles();
    private RacePanel racePanel;
    private MusicDrawer musicPanel;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private boolean visible=true,ticking;
    private final Runnable tick=new Runnable(){public void run(){
        ticking=false;if(!isOpen() || !layer.isAttachedToWindow())return;
        refreshOpen();ticking=true;ui.postDelayed(this,1000);
    }};

    private EdgeDrawers(Activity a,Ui u,FrameLayout overlay,Host host,boolean withMusic){
        this.a=a;this.u=u;this.host=host;
        // One layer above the host's content: it holds no touches of its own, so the screen underneath works as before.
        layer=new FrameLayout(a);overlay.addView(layer,new FrameLayout.LayoutParams(-1,-1));
        racePanel=new RacePanel(a,u,host);
        race=new EdgeTab(u,layer,true,"Race panel",R.drawable.ic_trophy,this,true);
        race.panel.addView(racePanel.view,new FrameLayout.LayoutParams(-1,-1));
        if(withMusic){
            music=new EdgeTab(u,layer,false,"Music drawer",R.drawable.ic_music,this);
            musicPanel=new MusicDrawer(a,u,host,()->music.close());music.panel.addView(musicPanel.view,new FrameLayout.LayoutParams(-1,-1));
        }
        update();
    }
    /** Adds the tabs on top of {@code overlay}. {@code music} adds the right-edge music drawer (main screen only). */
    static EdgeDrawers install(Activity a,Ui u,FrameLayout overlay,Host host,boolean music){return new EdgeDrawers(a,u,overlay,host,music);}

    /** The ride, rider, music or screen changed; cheap, called up to once a second. */
    void update(){musicTab();}
    /** Opens the race panel (from More, Home's race line or the Board). */
    void openRace(){
        if(!visible)return;
        if(music!=null)music.closeNow();
        if(raceProfiles!=Household.profiles()){
            raceProfiles=Household.profiles();
            race.panel.removeView(racePanel.view);
            racePanel=new RacePanel(a,u,host);
            race.panel.addView(racePanel.view,new FrameLayout.LayoutParams(-1,-1));
        }
        race.open();
    }
    /** The music tab is on the right edge now (the shell keeps content clear of it). */
    boolean musicTabShown(){return music!=null && visible && musicWanted();}
    /** Opens the music drawer. */
    void openMusic(){musicTab();if(!visible || music==null || !music.shown())return;race.closeNow();music.open();}
    /** Back pressed: closes an open drawer and returns true. */
    boolean back(){
        if(race.isOpen()){race.close();return true;}
        if(music!=null && music.isOpen()){music.close();return true;}
        return false;
    }
    /** Hides the tabs while something else owns the edges (keyboard up, a sheet, an immersive screen's folded HUD). An open drawer closes. */
    void setVisible(boolean visible){
        this.visible=visible;if(!visible)race.closeNow();
        if(music!=null)music.show(visible && musicWanted(),true);
    }
    /** A drawer is open (or opening): immersive screens keep their HUD up meanwhile. */
    boolean isOpen(){return race.isOpen() || music!=null && music.isOpen();}
    /** Closes whichever drawer is open, e.g. when the host changes what's underneath. */
    void close(){race.close();if(music!=null)music.close();}

    // ---- EdgeTab.Listener ----
    private float raceAt,musicAt;
    @Override public void moved(EdgeTab tab,float p){
        if(race==null)return; // still building
        boolean isRace=tab==race;float before=isRace?raceAt:musicAt;
        if(isRace)raceAt=p;else musicAt=p;
        if(before==0 && p>0){ // starting to open: fresh numbers before the panel slides into view
            if(isRace)racePanel.opening();else musicPanel.opening();
            if(!ticking){ticking=true;ui.postDelayed(tick,1000);}
        }
        EdgeTab other=isRace?music:race;if(other!=null)other.cover(p>0);
    }
    @Override public void opened(EdgeTab tab){}
    @Override public void closed(EdgeTab tab){}
    private void refreshOpen(){
        if(race.isOpen())racePanel.refresh();
        if(music!=null && music.isOpen())musicPanel.refresh();
    }

    // ---- The music tab: a slim tab with a monochrome note ----
    private boolean musicWanted(){
        if(musicPanel==null)return false;
        MusicPlayer p=MusicPlayer.current();return p==null || !p.revealed(); // on the Music screen the player itself is right there
    }
    private void musicTab(){
        if(music==null)return;
        boolean want=visible && musicWanted();
        if(music.shown()!=want)music.show(want,true);
    }
}
