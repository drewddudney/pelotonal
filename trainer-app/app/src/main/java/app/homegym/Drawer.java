package app.homegym;

import android.annotation.SuppressLint;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.widget.FrameLayout;
import android.widget.TextClock;
import android.widget.TextView;

/** The panel behind the handle at the top edge: music, volume, trainer, sleep, Android's own settings. It also carries
 *  what belongs around every screen: the music itself, the levels and the Wi-Fi notice.
 *  A plain view above the stage, not a dialog, so opening it never costs the window focus or the weight. */
final class Drawer {
    /** What the screen underneath knows. */
    interface Host {
        LiftControl motor();                   // null = no trainer on this screen
        ArmState arms();                       // null = none
        int color(String name);                // of this member of the household
        String uid(String name);               // "" = nobody of the household
        String initials(String name);
        void dim();                            // black screen until a touch; must end in onResume
        void hold();                           // an open workout goes to its pause page
        /** A workout that is logged by hand; the powered one keeps the screen on itself. */
        default boolean lifting(){return false;}
        /** The signed-in person for per-member settings (empty at the profile picker). */
        default String personId(){return "";}
        default String personName(){return "";}
    }
    /** The 1080 × 1920 stage again, on top of the window. Touches fall through where it is empty. */
    static final class Layer extends FrameLayout {
        final FrameLayout stage;
        Layer(GymScreen a) {
            super(a);
            stage=new FrameLayout(a);
            addView(stage,1080,1920);
            a.addContentView(this,new LayoutParams(-1,-1));
        }
        @Override protected void onMeasure(int w,int h) {
            int width=MeasureSpec.getSize(w),height=MeasureSpec.getSize(h);
            setMeasuredDimension(width,height);
            stage.measure(MeasureSpec.makeMeasureSpec(1080,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(1920,MeasureSpec.EXACTLY));
            float scale=Math.min(width/1080f,height/1920f);
            stage.setPivotX(0);stage.setPivotY(0);
            stage.setScaleX(scale);stage.setScaleY(scale);
            stage.setTranslationX((width-1080*scale)/2);stage.setTranslationY((height-1920*scale)/2);
        }
    }

    private static final int HEIGHT=1060,ROOMY=1184,BELOW=580,LOOK_MS=500;
    private final GymScreen a;
    private final Host host;
    private final Sounds sounds;
    private final Layer layer;
    private final View scrim;
    private final MusicControls music;
    private final VolumeSync volume;
    private final WifiNotice wifi;
    private final ScreenSettings screen;
    private View whole;                        // a page over everything: Wi-Fi, headphones, screen cleaning
    /** The screen never goes dark with weight on, in a workout, or half way through a change of the Wi-Fi. */
    private final Runnable awake=new Runnable(){public void run() {
        layer.setKeepScreenOn(weightOn() || host.lifting() || WifiDesk.get(layer.getContext()).busy());
        layer.postDelayed(this,1000);
    }};
    private FrameLayout panel,below;
    private int high=HEIGHT;                    // ROOMY: with the row for updates, while nobody lifts
    private Slider main;
    private TextView note;
    private Runnable refresh,mine,prior;
    private TrainerPage trainer;
    private boolean weightWasOn;
    private final Runnable look=new Runnable(){public void run(){look();if(panel!=null)panel.postDelayed(this,LOOK_MS);}};

    /** Once per screen, in onCreate after super.onCreate. */
    Drawer(GymScreen a,Host host,Sounds sounds) {
        this.a=a;this.host=host;this.sounds=sounds;
        layer=new Layer(a);
        wifi=new WifiNotice(a,layer.stage,this::wifi);
        screen=new ScreenSettings(a);
        scrim=GymScreen.place(layer.stage,new View(a),0,0,1080,1920);
        scrim.setBackgroundColor(0xb8000000);
        scrim.setVisibility(View.GONE);
        scrim.setOnClickListener(v->close());
        scrim.setContentDescription("Close controls");
        GymScreen.place(layer.stage,new Handle(),380,0,320,52);
        music=MusicControls.get(a);
        volume=new VolumeSync(a);
        volume.listen(this::levels);
        sounds.room(music::dip);
        SleepRequest.clear(a);
        PowerRequest.clear(a);
        UpdateRequest.clear(a);
        levels();
    }
    /** onResume. Music goes on when the screen leaves. */
    void resume(){volume.follow(a);wifi.start();music.start();screen.resume();layer.removeCallbacks(awake);awake.run();if(!weightOn())HeadsetDesk.get(a).woke();}
    void pause(){volume.unfollow(a);wifi.stop();layer.removeCallbacks(awake);shut();if(trainer!=null)trainer.close();}
    /** The lifter whose levels apply, "" at the picker. */
    void person(String id){volume.person(id);}
    boolean isOpen(){return panel!=null || trainer!=null;}
    /** One of its whole pages is over everything. */
    boolean covers(){return whole!=null || trainer!=null;}
    private void levels() {
        music.level(volume.part(VolumeSync.MUSIC));
        sounds.level(volume.part(VolumeSync.SOUNDS));
        if(panel==null)return;
        main.set(volume.percent(VolumeSync.OVERALL));
        main.picture(volume.percent(VolumeSync.OVERALL)==0?DrawerIcon.Kind.MUTED:DrawerIcon.Kind.VOLUME);
        if(refresh!=null)refresh.run();
    }
    private boolean weightOn() {
        LiftControl m=host.motor();
        LiftState s=m==null?null:m.state();
        return s!=null && (s.phase==LiftState.Phase.ON || !s.racked);
    }

    void open(){if(panel==null)build();panel.animate().translationY(0).setDuration(180).start();scrim.animate().alpha(1).setDuration(180).start();}
    void close() {
        boolean stays=whole instanceof PowerPage.Wait || whole instanceof UpdatePage && ((UpdatePage)whole).stays();
        if(stays && !weightOn())return;        // nothing may be started while the restart or an installation is under way
        if(trainer!=null)trainer.back();
        if(panel==null)return;
        View old=panel;
        release();
        old.animate().translationY(-high).setDuration(160).withEndAction(()->layer.stage.removeView(old)).start();
        scrim.animate().alpha(0).setDuration(160).withEndAction(()->{if(panel==null)scrim.setVisibility(View.GONE);}).start();
    }
    private void shut() {
        if(panel==null)return;
        layer.stage.removeView(panel);
        release();
        scrim.setVisibility(View.GONE);
    }
    private void release() {
        panel.removeCallbacks(look);
        uncover();
        panel=below=null;refresh=null;
        if(a.back==mine)a.back=prior;
        mine=prior=null;
        if(high==ROOMY)UpdateDesk.get(a).seen();
    }

    private void build() {
        prior=a.back;
        a.back=mine=this::close;
        weightWasOn=weightOn();
        high=weightWasOn || host.lifting() || UpdateRequest.workout(a)?HEIGHT:ROOMY;
        if(high==ROOMY)UpdateDesk.get(a).refresh();
        scrim.setAlpha(0);
        scrim.setVisibility(weightWasOn?View.GONE:View.VISIBLE);       // with weight on, the off button below stays in reach
        panel=new FrameLayout(a) {
            private float from=-1;
            @Override public boolean onInterceptTouchEvent(MotionEvent e) {
                if(e.getActionMasked()==MotionEvent.ACTION_DOWN)from=e.getY();
                return e.getActionMasked()==MotionEvent.ACTION_MOVE && from-e.getY()>60;       // swipe up from anywhere
            }
            @SuppressLint("ClickableViewAccessibility")
            @Override public boolean onTouchEvent(MotionEvent e) {
                if(e.getActionMasked()==MotionEvent.ACTION_UP && from-e.getY()>60)Drawer.this.close();
                return true;
            }
        };
        GymScreen.place(layer.stage,panel,0,0,1080,high).setTranslationY(-high);
        // No box: the page goes dark from the top, and the controls float on it.
        GymScreen.place(panel,new View(a),0,0,1080,high-70).setBackgroundColor(Look.GROUND);
        Look.fade(panel,high-70,70,true,Look.GROUND);
        time("EEEE, MMMM d","EEEE, MMMM d",60,32,23,Look.medium(a),Look.SECOND);
        time("h:mm a","HH:mm",94,64,52,Look.heavy(a),Look.LABEL);
        FrameLayout off=Look.box(panel,976,74,64,64,Look.FILL,32);
        GymScreen.place(off,new DrawerIcon(a,DrawerIcon.Kind.POWER,30,Look.LABEL),0,0,64,64);
        Look.tap(a,off,"Restart or power off",32,this::power);
        TextView lights=Look.button(a,panel,"Workout lights",716,74,244,64,Look.FILL,()->{
            below(null);
            refresh=MusicLights.picker(a,page("Workout lights"));
        });
        lights.setHorizontallyScrolling(false);
        GymScreen.place(panel,new MusicCard(a,music),Look.SIDE,190,MusicCard.W,MusicCard.H);
        main=GymScreen.place(panel,new Slider("Volume",VolumeSync.OVERALL,DrawerIcon.Kind.VOLUME),Look.SIDE,460,Look.WIDE,100);
        Look.box(panel,497,high-36,86,4,0xff747c88,2);
        tiles();
        levels();
        panel.postDelayed(look,LOOK_MS);
    }
    private void time(String half,String whole,int y,int h,int px,android.graphics.Typeface face,int ink) {
        TextClock t=GymScreen.place(panel,new TextClock(a),Look.SIDE,y,800,h);
        t.setFormat12Hour(half);t.setFormat24Hour(whole);
        t.setTypeface(face);t.setTextColor(ink);t.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,px);
        t.setIncludeFontPadding(false);t.setLetterSpacing(px>=30?-.018f:-.011f);
        t.setGravity(android.view.Gravity.CENTER_VERTICAL);
    }
    private void below(Runnable fresh) {
        if(below!=null)panel.removeView(below);
        below=GymScreen.place(panel,new FrameLayout(a),Look.SIDE,BELOW,Look.WIDE,high-BELOW-60);
        refresh=fresh;
    }
    /** The weight decides: when it comes on, the dial and its off button must be in view. */
    private void look() {
        boolean on=weightOn();
        if(on && !weightWasOn){close();return;}
        weightWasOn=on;
        if(refresh!=null)refresh.run();
    }
    private void tiles() {
        below(null);
        String[] names={"Audio mix","Trainer","Sleep","Wi-Fi","Bluetooth","Display"};
        DrawerIcon.Kind[] icons={DrawerIcon.Kind.MIX,DrawerIcon.Kind.TRAINER,DrawerIcon.Kind.SLEEP,DrawerIcon.Kind.WIFI,
                DrawerIcon.Kind.BLUETOOTH,DrawerIcon.Kind.DISPLAY};
        Runnable[] taps={this::mix,this::trainer,this::sleep,this::wifi,this::watches,this::display};
        Tile[] tile=new Tile[6];
        for(int i=0;i<6;i++)tile[i]=new Tile(names[i],icons[i],i%2*510,i/2*124,taps[i]);
        UpdateDesk updates=high==ROOMY?UpdateDesk.get(a):null;
        Tile update=updates==null?null:new Tile("Update",DrawerIcon.Kind.UPDATE,0,372,Look.WIDE,this::update);
        View mark=update==null?null:Look.box(below,Look.WIDE-62,417,18,18,a.accent(),9);
        note=Look.middle(below,"",0,high-692,Look.WIDE,44,24,Look.medium(a),Look.WARN);
        refresh=()->{
            tile[0].show("Music "+volume.percent(VolumeSync.MUSIC)+", sounds "+volume.percent(VolumeSync.SOUNDS),false,false);
            ArmState s=host.arms();
            boolean trouble=s!=null && !(s.blocked()+s.notice()).isEmpty();
            tile[1].show(trainerLine(),s!=null && s.blocked().isEmpty(),trouble);
            tile[2].show("Screen off",false,false);
            boolean online=WifiNotice.online(a);
            tile[3].show(online?"Connected":"No connection",online,!online);
            int w=WatchLink.get(a).linked(),s2=HeartStraps.get(a).connected();
            boolean ears=HeadsetDesk.get(a).heard();
            boolean radioOff=HeadsetDesk.get(a).radio()==HeadsetPort.Radio.OFF;
            tile[4].show(radioOff?"Off":bluetoothLine(ears,w,s2),!radioOff && (ears || w>0 || s2>0),radioOff);
            tile[5].show("Brightness "+screen.brightness()+"%",false,false);
            if(update==null)return;
            update.show(updates.news().line(BuildConfig.VERSION_NAME),false,updates.news().step==UpdateNews.Step.NOT_INSTALLED);
            mark.setVisibility(updates.news().step==UpdateNews.Step.READY?View.VISIBLE:View.GONE);
        };
        refresh.run();
    }
    /** A round picture, the name and how it is. The picture is lit while something is connected. */
    private final class Tile {
        private final FrameLayout disc;
        private final DrawerIcon art;
        private final DrawerIcon.Kind kind;
        private final TextView state;
        private boolean lit;
        Tile(String name,DrawerIcon.Kind kind,int x,int y,Runnable tap){this(name,kind,x,y,490,tap);}
        Tile(String name,DrawerIcon.Kind kind,int x,int y,int w,Runnable tap) {
            this.kind=kind;
            FrameLayout t=Look.box(below,x,y,w,108,Look.FILL,54);
            disc=Look.box(t,14,14,80,80,Look.RAISED,40);
            art=GymScreen.place(disc,new DrawerIcon(a,kind,36,Look.LABEL),0,0,80,80);
            Look.words(t,name,114,20,w-140,36,27,Look.semi(a),Look.LABEL);
            state=Look.words(t,"",114,57,w-134,30,21,Look.medium(a),Look.SECOND);
            Look.tap(a,t,name,54,tap);
        }
        void show(String text,boolean on,boolean trouble) {
            put(state,text);
            state.setTextColor(trouble?Look.WARN:Look.SECOND);
            if(lit==on)return;
            lit=on;
            disc.setBackground(Look.shape(on?Look.LABEL:Look.RAISED,40));
            art.show(kind,on?Look.GROUND:Look.LABEL);
        }
    }
    private String trainerLine() {
        ArmState s=host.arms();
        if(s==null)return "Not connected";
        String blocked=s.blocked(),low=s.notice();
        return !blocked.isEmpty()?blocked:!low.isEmpty()?low:s.left().known && s.right().known?"Arms locked":"Arms, batteries";
    }
    /** Twice a second: only what changed, else the whole panel is measured again. */
    static void put(TextView v,String text){if(!text.contentEquals(v.getText()))v.setText(text);}
    /** One of its small pages, in the place of the tiles. */
    private FrameLayout page(String name) {
        FrameLayout back=Look.box(below,0,0,64,64,Look.FILL,32);
        GymScreen.place(back,new Look.Art(a,Look.Mark.BACK,Look.LABEL),0,0,64,64);
        Look.tap(a,back,"Back",32,this::tiles);
        Look.words(below,name,84,0,560,64,34,Look.title(a),Look.LABEL);
        return below;
    }
    private void mix() {
        below(null);
        FrameLayout p=page("Audio mix");
        String[] names={"Overall","Music","Workout sounds","Coaching cues"};        // in the order of VolumeSync
        Slider[] s=new Slider[names.length];
        for(int i=0;i<s.length;i++) {
            Look.words(p,names[i],4,88+i*82,240,70,25,Look.medium(a),Look.LABEL);
            s[i]=GymScreen.place(p,new Slider(names[i],i,null),260,88+i*82,740,70);
        }
        refresh=()->{for(int i=0;i<s.length;i++)s[i].set(volume.percent(i));};
        refresh.run();
    }
    private void display() {
        if(weightOn()){say("Turn the weight off first.");return;}
        below(null);
        DisplayPage d=new DisplayPage(a,page("Display"),screen,()->{host.hold();cover(new DisplayPage.Cleaning(a,this::uncover));});
        refresh=d::show;
    }
    /** Also from the notice that the Wi-Fi is gone. Our page covers the dial, so an open workout goes to its pause page, with 5 lb. */
    private void wifi() {
        if(trainer!=null)trainer.close();
        open();
        if(weightOn()){tiles();say("Turn the weight off first.");return;}
        host.hold();
        cover(new WifiPage(a,this::uncover));
    }
    private void headphones() {
        if(weightOn()){tiles();say("Turn the weight off first.");return;}
        host.hold();
        cover(new HeadsetPage(a,this::uncover));
    }
    private void heartStrap() {
        if(weightOn()){tiles();say("Turn the weight off first.");return;}
        host.hold();
        cover(new HeartPage(a,host.personId(),host.personName(),this::uncover));
    }
    /** Over everything, so an open workout goes to its pause page. It closes when weight comes on, and takes back what it asked for. */
    private void update() {
        if(weightOn()){tiles();say("Turn the weight off first.");return;}
        host.hold();
        cover(new UpdatePage(a,host.motor(),()->{if(!((UpdatePage)whole).stays())uncover();}));
    }
    private void power() {
        if(weightOn()){tiles();say("Turn the weight off first.");return;}
        below(null);
        PowerPage.fill(a,page("Restart or power off"),off->{
            if(weightOn()){tiles();say("Turn the weight off first.");return;}
            host.hold();                                   // it covers the dial
            String name=off?"Power off":"Restart";
            FrameLayout ask=new FrameLayout(a);            // as a cover, so that it goes when weight comes on
            cover(ask);
            Look.ask(a,ask,name+"?",off?PowerPage.OFF:PowerPage.RESTART,new String[]{name},i->power(off),this::uncover);
        });
    }
    /** As with Sleep: the workout first, then the weight, then the request. */
    private void power(boolean off) {
        if(panel==null)return;
        if(weightOn() || WifiDesk.get(a).busy()){tiles();say(weightOn()?"Turn the weight off first.":"The Wi-Fi is being changed. Wait until that is done.");return;}
        host.hold();
        View wait=new PowerPage.Wait(a,off);
        cover(wait);
        PowerRequest.ask(a,off,host.motor(),why->{
            if(whole!=wait)return;                         // weight came on, or the app has left the screen
            uncover();open();tiles();say(why);
        });
    }
    private void cover(View page){uncover();whole=GymScreen.place(layer.stage,page,0,0,1080,1920);}
    private void uncover(){if(whole!=null)layer.stage.removeView(whole);whole=null;}
    /** Bluetooth on and off, and the Pelotonal watches, which link by themselves. Headphones and heart rate straps have pages of their own. */
    private void watches() {
        below(null);
        FrameLayout p=page("Bluetooth");
        HeadsetDesk desk=HeadsetDesk.get(a);
        TextView again=Look.button(a,p,"Restart",424,0,190,64,Look.FILL,()->bluetooth(desk::restart));
        Look.button(a,p,"Headphones",630,0,224,64,Look.FILL,this::headphones);
        Rows.OnOff power=GymScreen.place(p,new Rows.OnOff(a,"Bluetooth"),884,0,116,64);
        Look.tap(a,power,"Bluetooth",32,()->{
            if(desk.radio()==HeadsetPort.Radio.OFF)desk.turn(true);
            else if(desk.radio()==HeadsetPort.Radio.ON)bluetooth(()->{
                host.hold();                                   // the question covers the dial
                FrameLayout ask=new FrameLayout(a);            // as a cover, so that it goes when weight comes on
                cover(ask);
                Look.ask(a,ask,"Turn Bluetooth off?","Watches, straps and headphones cannot connect until somebody turns it on here. The handles and the bar work without it.",
                        new String[]{"Turn off"},i->bluetooth(()->desk.turn(false)),this::uncover);
            });
        });
        WatchRow[] rows=new WatchRow[WatchAssignments.SIZE];
        for(int i=0;i<rows.length;i++)rows[i]=new WatchRow(p,i,84+i*90);
        StrapRow strap=new StrapRow(p,84+rows.length*90);
        TextView hint=Look.lines(p,"",4,84+rows.length*90+96,980,2,21,Look.regular(a),Look.SECOND);
        refresh=()->{
            WatchCount c=WatchLink.get(a).count();
            int turn=WatchLink.get(a).turn();
            for(int i=0;i<rows.length;i++)rows[i].show(c.by[i],turn==1<<i);
            HeadsetPort.Radio radio=desk.radio();
            boolean on=radio==HeadsetPort.Radio.ON;
            power.set(on);
            strap.show(HeartStraps.get(a).status(host.personId()),host.personName());
            again.setAlpha(on?1:.35f);
            put(hint,radio==HeadsetPort.Radio.CHANGING?"One moment, Bluetooth is switching. This takes a few seconds."
                    :radio==HeadsetPort.Radio.OFF?"Bluetooth is off. Watches, straps and headphones cannot connect. The handles and the bar work without it."
                    :hint(c)+(c.why.isEmpty() && c.watches()==0?" If it does not come in, tap Restart.":""));
        };
        refresh.run();
    }
    /** Never with weight on: a watch may be what turns it off. */
    private void bluetooth(Runnable r) {
        if(weightOn()){tiles();say("Turn the weight off first.");return;}
        r.run();
    }
    static String bluetoothLine(boolean ears,int watches,int straps) {
        java.util.ArrayList<String> parts=new java.util.ArrayList<>(3);
        if(ears)parts.add("Headphones");
        if(watches>0)parts.add(watches==1?"1 watch":watches+" watches");
        if(straps>0)parts.add(straps==1?"1 strap":straps+" straps");
        return parts.isEmpty()?"No watch or strap":android.text.TextUtils.join(", ",parts);
    }
    static String hint(WatchCount c) {
        if(c.by.length==0)return "No watches configured.";
        if(!c.why.isEmpty())return c.why+". Watches cannot link now.";
        int n=c.watches();
        if(n==0)return "Watches link by themselves, only during a workout: start yours here and open Pelotonal on the watch.";
        if(c.by.length!=2)return n+" linked";
        return n==1?"To link a partner’s watch, add the partner to the workout and open Pelotonal on that watch."
                :"Both watches are linked. In a partner workout each heart rate goes to its own profile, and the weight buttons work for whoever’s set it is.";
    }
    /** One person: their picture, or a letter on their color. Dim, or on grey, while their watch is not here. */
    private final class WatchRow {
        private final int slot;
        private final Portrait face;
        private final TextView title,line,state;
        private String shown="";
        WatchRow(FrameLayout p,int wearer,int y) {
            slot=wearer;
            if(wearer>0)Look.line(p,84,y,Look.WIDE-84);
            face=Portrait.place(p,"","",0,0,y+13,64);
            title=Look.words(p,"",84,y+11,680,36,27,Look.semi(a),Look.LABEL);
            line=Look.words(p,"",84,y+48,700,30,22,Look.medium(a),Look.SECOND);
            state=Look.right(p,"",800,y,200,90,24,Look.medium(a),Look.SECOND);
        }
        void show(WatchCount.Watch w,boolean turn) {
            String name=WatchLink.get(a).wearerName(slot);
            boolean assigned=name!=null && !name.isEmpty();
            if(!assigned)name="Watch "+(slot+1);
            int color=host.color(name),bpm=w==null?0:w.bpm(android.os.SystemClock.elapsedRealtime());
            String text=!assigned?"Assign a wearer on your Pelotonal server":w==null?"Open Pelotonal on "+name+"’s watch (Watch "+(slot+1)+")":(w.name.isEmpty()?"Apple Watch":w.name)
                    +(!w.linked?" · coming back":bpm>0?" · "+bpm+" bpm":"");
            String now=name+text+turn+color+(w!=null);
            if(now.equals(shown))return;
            shown=now;
            face.show(assigned?host.uid(name):"",assigned?host.initials(name):"–",color,w==null);
            put(title,name+(turn?" · lifting now":""));
            put(line,text);
            put(state,!assigned?"Unassigned":w!=null?"Linked":"Not linked");
            state.setTextColor(w!=null?Look.LABEL:Look.SECOND);
        }
    }
    /** Heart rate strap row inside the Bluetooth drawer page; taps through to HeartPage. */
    private final class StrapRow {
        private final FrameLayout disc;
        private final DrawerIcon art;
        private final TextView title,line,state;
        private String shown="";
        StrapRow(FrameLayout p,int y) {
            Look.line(p,84,y,Look.WIDE-84);
            FrameLayout row=GymScreen.place(p,new FrameLayout(a),0,y,Look.WIDE,90);
            disc=Look.box(row,0,13,64,64,Look.RAISED,32);
            art=GymScreen.place(disc,new DrawerIcon(a,DrawerIcon.Kind.HEART,30,Look.LABEL),0,0,64,64);
            title=Look.words(row,"Heart rate strap",84,11,680,36,27,Look.semi(a),Look.LABEL);
            line=Look.words(row,"",84,48,660,30,22,Look.medium(a),Look.SECOND);
            state=Look.right(row,"",760,0,182,90,24,Look.medium(a),Look.SECOND);
            GymScreen.place(row,new Look.Art(a,Look.Mark.NEXT,Look.THIRD),Look.WIDE-48,0,40,90);
            Look.tap(a,row,"Heart rate strap",24,Drawer.this::heartStrap);
        }
        void show(HeartStraps.Status s,String person) {
            String sub;
            if(!s.paired())sub=person==null || person.isEmpty()?"Bluetooth heart rate strap":"Tap to find a strap for "+person;
            else if(s.bpm>0)sub=s.name+" · "+s.bpm+" bpm";
            else if(!s.status.isEmpty())sub=s.name+" · "+s.status;
            else sub=s.name;
            String right=s.bpm>0?s.bpm+" bpm":s.connected?"Connected":s.paired()?"Saved":"Set up";
            String key=sub+"|"+right+"|"+s.connected;
            if(key.equals(shown))return;
            shown=key;
            disc.setBackground(Look.shape(s.connected?Look.LABEL:Look.RAISED,32));
            art.show(DrawerIcon.Kind.HEART,s.connected?Look.GROUND:Look.LABEL);
            put(title,"Heart rate strap");
            put(line,sub);
            put(state,right);
            state.setTextColor(s.connected?Look.LABEL:Look.SECOND);
        }
    }
    /** A page of its own. It would cover the dial and its off button, so not with weight on; an open workout pauses. */
    private void trainer() {
        if(weightOn()){say("Turn the weight off first. Then you can link handles and the bar.");return;}
        shut();
        host.hold();
        trainer=new TrainerPage(a,layer.stage,host.arms(),this::weightOn,()->trainer=null);
    }

    private void say(String text){if(note!=null && panel!=null)note.setText(text);}
    /** Also the way for every other sleep button. */
    void sleep() {
        host.hold();                           // or the workout loads its weight again at once, and nothing is ever proven off
        SleepRequest.ask(a,host.motor(),new SleepRequest.Answer() {
            public void allowed(){shut();host.dim();}
            public void refused(String why){open();tiles();say(why);}
        });
    }

    /** Pull down or tap. Only this strip of the top edge belongs to the drawer. */
    private final class Handle extends View {
        private final int slop=ViewConfiguration.get(a).getScaledTouchSlop();
        private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
        private float from;
        private boolean drag;
        Handle(){super(a);p.setColor(0xff747c88);setContentDescription("Open controls");setClickable(true);setOnClickListener(v->Drawer.this.open());}
        @Override protected void onDraw(Canvas c){c.drawRoundRect(117,10,203,14,2,2,p);}
        @SuppressLint("ClickableViewAccessibility")               // a tap ends in performClick below
        @Override public boolean onTouchEvent(MotionEvent e) {
            float down=e.getRawY()/layer.stage.getScaleY()-from;
            switch(e.getActionMasked()) {
                case MotionEvent.ACTION_DOWN: from=e.getRawY()/layer.stage.getScaleY();drag=false;break;
                case MotionEvent.ACTION_MOVE:
                    if(!drag && down>slop){drag=true;if(panel==null)build();}
                    if(drag && panel!=null) {
                        float shown=Math.max(0,Math.min(high,down));
                        panel.setTranslationY(shown-high);
                        scrim.setAlpha(shown/high);
                    }
                    break;
                case MotionEvent.ACTION_UP:
                    if(!drag)performClick();
                    else if(down>160)Drawer.this.open();
                    else Drawer.this.close();
                    break;
                case MotionEvent.ACTION_CANCEL: if(drag){if(down>160)Drawer.this.open();else Drawer.this.close();}break;
            }
            return true;
        }
    }
    /** One level in percent. Follows the finger, keeps the value when it lifts. */
    private final class Slider extends Rows.Level {
        private final int which;
        Slider(String name,int which,DrawerIcon.Kind picture){super(a,name,picture);this.which=which;set(volume.percent(which));}
        @Override void moved(int percent,boolean changed,boolean last){volume.move(which,percent,last);}
    }
}
