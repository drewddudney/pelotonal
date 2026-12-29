package app.homegym.bike;

import android.app.Activity;
import android.os.Handler;
import android.os.Looper;
import android.widget.FrameLayout;

/**
 * Side panels over a screen: the music panel from the right edge, with its slim tab there once a service is chosen, and the month's
 * race from the left, which has no tab (it opens from the race's figure on the riding page, and from Race in the other screens'
 * controls). Hosts only mount it and forward changes; everything inside belongs here. One panel opens at a time, an open panel
 * follows the ride about once a second, and nothing in a panel starts, stops or alters a ride. Because an open panel dims the page
 * and its own resistance switch, that switch stands beside the panel meanwhile while Auto is on: Manual is one tap away here too.
 */
final class EdgeDrawers implements EdgeTab.Listener {
    /** What a host screen offers the panels. */
    interface Host {
        /** The bound ride service, or null while binding. */
        RideService ride();
        /** Opens a main screen (Watch mode and the player hand this back to MainActivity). */
        void go(MainActivity.Screen screen);
        /** Mockup px: how high what stands along the lower edge is (a deck, the dock); the resistance switch beside an open panel stays above it. */
        default int foot(){return RideBar.HEIGHT;}
        /** A panel begins to open, or is gone. */
        default void panels(){}
    }
    private final FrameLayout layer;
    private EdgeTab race,music;
    private final RacePanel racePanel;
    private MusicDrawer musicPanel;
    private final Host host;private ResistanceControl auto;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private boolean visible=true,ticking;
    private final Runnable tick=new Runnable(){public void run(){
        ticking=false;if(!isOpen() || !layer.isAttachedToWindow())return;
        refreshOpen();ticking=true;ui.postDelayed(this,1000);
    }};

    private EdgeDrawers(Activity a,Ui u,FrameLayout overlay,Host host,boolean withMusic){
        this.host=host;
        // One layer above the host's content: it holds no touches of its own, so the screen underneath works as before.
        layer=new FrameLayout(a);overlay.addView(layer,new FrameLayout.LayoutParams(-1,-1));
        racePanel=new RacePanel(a,u,host);
        race=new EdgeTab(u,layer,true,"Race panel",R.drawable.ic_trophy,this,true);
        race.panel.addView(racePanel.view,new FrameLayout.LayoutParams(-1,-1));
        if(withMusic){
            music=new EdgeTab(u,layer,false,"Music drawer",R.drawable.ic_music,this);
            musicPanel=new MusicDrawer(a,u,host,()->music.close());music.panel.addView(musicPanel.view,new FrameLayout.LayoutParams(-1,-1));
        }
        auto=new ResistanceControl(a,u,host::ride,new ResistanceControl.Shell(){
            public boolean ownSwitch(){return !isOpen();}
            public int above(){return u.m(host.foot());}
            public int[] panel(){int wide=u.m(EdgeTab.PANEL_W),all=a.getResources().getDisplayMetrics().widthPixels;return race.isOpen()?new int[]{0,wide}:new int[]{all-wide,all};}
        });
        auto.setElevation(u.dp(17));layer.addView(auto,auto.place()); // over a panel too, should a video box leave no other place
        update();
    }
    /** Adds the tabs on top of {@code overlay}. {@code music} adds the right-edge music drawer (main screen only). */
    static EdgeDrawers install(Activity a,Ui u,FrameLayout overlay,Host host,boolean music){return new EdgeDrawers(a,u,overlay,host,music);}

    /** The ride, rider, music or screen changed; cheap, called up to once a second. */
    void update(){musicTab();if(isOpen())auto.update();}
    /** Opens the race panel, where there is a race. */
    void openRace(){
        if(!visible || !racePanel.due())return;
        if(music!=null)music.closeNow();
        race.open();
    }
    /** The music tab is on the right edge now (the shell keeps content clear of it). */
    boolean musicTabShown(){return music!=null && visible && musicWanted();}
    /** Opens the music drawer, once a service has been chosen. */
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
    /** The resistance switch stands beside an open panel, at the left end of the row a passing note stands in. */
    boolean switchAtLeft(){return auto.atLeft();}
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
        if((before>0)!=(p>0) && auto!=null){auto.update();host.panels();}
    }
    @Override public void opened(EdgeTab tab){}
    /** Only now is it closed ({@link #isOpen}): the switch beside it goes, and the page's own is back. */
    @Override public void closed(EdgeTab tab){if(auto==null)return;auto.update();host.panels();}
    private void refreshOpen(){
        if(race.isOpen())racePanel.refresh();
        if(music!=null && music.isOpen())musicPanel.refresh();
    }

    // ---- The music tab: shown once a service is chosen, a slim tab with a monochrome note ----
    private boolean musicWanted(){
        if(musicPanel==null || musicPanel.service()==null)return false;
        MusicPlayer p=MusicPlayer.current();return p==null || !p.revealed(); // on the Music screen the player itself is right there
    }
    private void musicTab(){
        if(music==null)return;
        boolean want=visible && musicWanted();
        if(music.shown()!=want)music.show(want,true);
    }
}
