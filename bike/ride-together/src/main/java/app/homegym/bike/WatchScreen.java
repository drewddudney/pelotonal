package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.media.MediaDrm;
import android.text.TextUtils;
import android.view.*;
import android.widget.*;
import java.util.UUID;
import java.util.function.Consumer;
import java.util.function.IntConsumer;
import static app.homegym.bike.Ui.*;

/**
 * The Watch page: what this person had on last, large, with the page's one coloured button to go on with it. Beside it the four
 * services, each with this person's own place in it, and under both the five kinds of scenic ride. Nothing stands there twice: when
 * one of the services is the large one, the scenic rides have its place beside it. What pauses a show stands beside the title with
 * its value; {@link Minimum} is its sheet, here, in the Control Center and over a show. Everything else is behind the round button
 * next to it. A class or a game is finished first: until then the page is grey.
 */
final class WatchScreen {
    private WatchScreen(){}
    static final int[] RPM={0,50,60,70,80,90}, WATTS={0,50,100,150,200}, GRACE={0,3,5,10};
    private static final UUID WIDEVINE=UUID.fromString("edef8ba9-79d6-4ace-a3c8-27dcd51d21ed");
    /**
     * The page in mockup px, from under its title: five columns. What was on last takes three of them, LAST high, with its name and
     * button in the row at NAME. The small tiles take the other two, each TILE high and what was on there under it; as long as
     * there's nothing to say under any of them, they fill the whole height. The scenic rides have one column each from ROADS on. It
     * stands the same before a ride and during one, and ends above what floats over the dock then.
     */
    static final int GAP=24,LAST=368,NAME=388,ROW=84,TILE=182,UNDER=68,ROADS=504,ROAD=154;
    private static final float COLUMN=(Studio.WIDE-4*GAP)/5f,WIDE=3*COLUMN+2*GAP;

    static View build(MainActivity a){
        Ui u=a.u;Studio.Page page=Studio.page(u,"Watch");
        LinearLayout tools=u.row();TextView rule=u.button("Auto-Pause · "+limit(a.house.watchMinRpm(a.rider),a.house.watchMinWatts(a.rider)),0,Style.SECONDARY,()->{});
        tools.addView(beside(u,rule,()->minimum(a)));
        ImageView more=new ImageView(a);more.setImageDrawable(u.icon(R.drawable.rt_ic_more,TEXT));more.setScaleType(ImageView.ScaleType.CENTER_INSIDE);more.setBackground(u.pressable(u.shape(SURFACE,200),200));
        more.setPadding(u.m(16),0,u.m(16),0);more.setContentDescription("Watch options");tools.addView(beside(u,more,()->options(a)));
        page.beside(tools);
        FrameLayout body=page.fill(new FrameLayout(a)),last=new FrameLayout(a),shows=new FrameLayout(a),roads=new FrameLayout(a);
        for(FrameLayout part:new FrameLayout[]{last,shows,roads})u.shellLayer(part); // a press draws its own part again, not the page
        u.at(body,last,0,0,WIDE,NAME+ROW);u.at(body,shows,WIDE+GAP,0,2*COLUMN+GAP,ROADS);u.at(body,roads,0,ROADS,Studio.WIDE,-1);
        WatchActivity.Service[] all=WatchActivity.SERVICES;int n=all.length;Place[] places=new Place[n+1];long[] when=new long[n+1];boolean names=false;
        for(int i=0;i<=n;i++){places[i]=i<n?new Place(a,all[i]):new Place(a);when[i]=places[i].savedAt;names|=i<n && when[i]>0;}
        int newest=WatchResume.newest(when);if(newest<0)newest=n;large(a,last,places[newest]);
        float tall=names?TILE:(NAME+ROW-GAP)/2f;for(int i=0;i<n;i++)small(a,shows,places[i==newest?n:i],i%2*(COLUMN+GAP),i/2*(tall+(names?UNDER:GAP)),tall);
        for(int i=0;i<ScenicRules.CATEGORIES.length;i++)ScenicScreen.kind(a,roads,ScenicRules.CATEGORIES[i],i*(COLUMN+GAP),COLUMN,ROAD);
        // Again every second, as on Games: a class that was only looked at lets the ride go after this page stands.
        body.post(new Runnable(){public void run(){if(body.isAttachedToWindow()){a.grey(body,"watch","");body.postDelayed(this,1000);}}});
        a.grey(body,"watch","");
        return page;
    }
    /** Something small beside a page's title: it looks 64 px high, and a finger finds 84. */
    static View beside(Ui u,View small,Runnable run){
        if(small instanceof TextView){TextView t=(TextView)small;t.setTextSize(sp(23));t.setPadding(u.m(26),0,u.m(26),0);t.setMinHeight(u.m(64));t.setMinimumHeight(u.m(64));}
        FrameLayout f=new FrameLayout(u.context);FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(small instanceof TextView?-2:u.m(64),u.m(64),Gravity.CENTER);p.leftMargin=p.rightMargin=u.m(10);f.addView(small,p);
        small.setClickable(false);small.setFocusable(false);small.setDuplicateParentStateEnabled(true);small.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        f.setContentDescription(small instanceof TextView?((TextView)small).getText():small.getContentDescription());
        f.setClickable(true);f.setFocusable(true);f.setOnClickListener(v->run.run());LinearLayout.LayoutParams at=Ui.lp(-2,u.m(84));at.leftMargin=-u.m(10);f.setLayoutParams(at);return f; // the room around it doesn't push it away
    }
    /** Behind the round button: what isn't picking something to watch. */
    private static void options(MainActivity a){
        Ui u=a.u;Ui.Sheet s=u.sheet("Watch",null);
        View link=option(u,"Open Link","",()->s.close(()->{if(a.mayTake("watch",""))link(a);})),mini=option(u,"Mini Player","YouTube",()->s.close(()->a.openBox("youtube"))),
            accounts=option(u,"Accounts","",()->s.close(()->accounts(a))),pace=option(u,"Scenic Pace","1× at "+ScenicScreen.base(a.prefs,a.rider)+" rpm",()->s.close(()->ScenicScreen.pace(a)));
        mini.setContentDescription("YouTube Mini Player");s.body.addView(u.space(22));u.rows(s.body,link,mini,accounts,pace);
        s.action("Done",Style.PRIMARY,null,true).show(520);
    }
    /** What it's called, what it is now, an arrow. */
    private static View option(Ui u,String name,String now,Runnable run){
        LinearLayout end=u.row();end.addView(u.rowValue(now));end.addView(u.space(14));end.addView(u.glyph(R.drawable.ic_chevron,FAINT,28));
        View r=u.listRow(name,null,end,run);r.setMinimumHeight(u.m(92));return r;
    }

    /** One of the five the page leads to: a service, or the scenic rides. With what this person had on there last, if anything. */
    private static final class Place {
        /** Null for the scenic rides. */
        final WatchActivity.Service service;
        /** What it was, "" when that isn't known (or there was nothing), and all of it in words. */
        final String was,says;
        /** How far they got, 0 to 1; -1: nothing to say about that. */
        final double far;
        /** 0: nothing yet. */
        final long savedAt;final Runnable open;
        Place(MainActivity a,WatchActivity.Service s){
            WatchMemory m=WatchMemory.load(a.house.prefs,a.rider,s);service=s;open=()->a.openWatch(s.id);
            was=m==null?"":m.title;says=s.name+(m==null?"":", "+m.label());far=m==null?-1:m.far();savedAt=m==null?0:m.savedAt;
        }
        Place(MainActivity a){
            ScenicScreen.Memory m=ScenicScreen.Memory.load(a.prefs,a.rider);service=null;open=()->{if(m==null)ScenicScreen.browse(a);else ScenicScreen.open(a,new Intent().putExtra("continue",true));};
            was=m==null?"Scenic Rides":m.title.isEmpty()?"Scenic Ride":m.title;says=m==null?was:"Scenic ride, "+m.label();far=m==null?-1:m.far();savedAt=m==null?0:m.savedAt;
        }
        /**
         * Its tile, in mockup px: a service's own mark (this app has no pictures of shows), {@code scale} times as large as on the
         * small ones, or the rider on the road; and along its foot, {@code foot} from there, how far this person got.
         */
        FrameLayout tile(MainActivity a,float w,float h,float scale,float foot){
            Ui u=a.u;FrameLayout tile=new FrameLayout(a);
            if(service==null)tile.addView(Studio.picture(u,Scene.RIDE,R_PICTURE,w,.5f,.25f),new FrameLayout.LayoutParams(-1,-1));
            else{tile.setBackground(u.shape(SURFACE,R_PICTURE/1.5f));mark(u,tile,service,scale);}
            if(far>=0)u.at(tile,u.meter().track(service==null?0x73ffffff:RAISED).set((float)far,riderColor(a.rider)),32,h-foot,w-64,6);
            return tile;
        }
    }
    /** What this person had on last, or the scenic rides for whoever has watched nothing yet: its tile, its name, and the button. */
    private static void large(MainActivity a,FrameLayout into,Place p){
        Ui u=a.u;View tile=p.tile(a,WIDE,LAST,2,32);String does=p.savedAt>0?"Continue":"Choose Ride";
        tile.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);u.at(into,u.tappable(tile,R_PICTURE/1.5f,p.open),0,0,WIDE,LAST); // the button says it
        LinearLayout row=u.row();TextView title=Studio.lines(u,p.was.isEmpty()?p.service.name:p.was,40,TEXT,BOLD,2,30);title.setGravity(Gravity.CENTER_VERTICAL);row.addView(title,new LinearLayout.LayoutParams(0,-1,1));row.addView(u.space(32));
        TextView go=u.button(does,0,Style.START,p.open);go.setContentDescription(p.savedAt>0?p.says:p.says+", "+does);row.addView(go,new LinearLayout.LayoutParams(-2,-1));u.at(into,row,0,NAME,WIDE,ROW);
    }
    /** One of the other four, and under its tile what was on there. */
    private static void small(MainActivity a,FrameLayout body,Place p,float x,float y,float tall){
        Ui u=a.u;View tile=p.tile(a,COLUMN,tall,1,26);tile.setContentDescription(p.says);String was=p.was.isEmpty() && p.savedAt>0?"Continue":p.was;
        if(!was.isEmpty()){
            TextView name=u.text(was,sp(24),SECONDARY,MEDIUM);name.setSingleLine(true);name.setEllipsize(TextUtils.TruncateAt.END);
            name.setPadding(0,u.m(10),0,0);name.setOnClickListener(v->p.open.run());name.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);u.at(body,name,x,y+tall,COLUMN,-2);
        }
        u.at(body,u.tappable(tile,R_PICTURE/1.5f,p.open),x,y,COLUMN,tall);
    }
    /** A service's own mark in the middle of its tile, or its name where this build has none. */
    private static void mark(Ui u,FrameLayout tile,WatchActivity.Service service,float scale){
        if(BuildFlags.EXTRAS.mark(u,tile,service.id,scale))return;
        TextView name=u.text(service.name,sp(44*scale),TEXT,BOLD);name.setSingleLine(true);name.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        tile.addView(name,new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER));
    }

    // ---------------------------------------------------------------- Links and accounts
    private static void link(MainActivity a){link(a,a.u,a::openLink,id->ScenicScreen.open(a,ScenicScreen.video(id,"")));}
    /**
     * Open Link: any address plays as a show, and a YouTube video can be a scenic ride instead, at the rider's own pace. One that
     * waits on the clipboard is filled in already. {@code show} is null where only a scenic ride can follow (the chooser of one).
     */
    static void link(Activity a,Ui u,Consumer<String> show,Consumer<String> scenic){
        Ui.Sheet s=u.sheet("Open Link",show==null?"Paste a YouTube link. The video follows your cadence.":"Paste a YouTube or video link.");
        EditText url=u.input(show==null?"youtube.com/watch?v=…":"https://…");url.setInputType(android.text.InputType.TYPE_CLASS_TEXT|android.text.InputType.TYPE_TEXT_VARIATION_URI);
        android.content.ClipboardManager clip=(android.content.ClipboardManager)a.getSystemService(Activity.CLIPBOARD_SERVICE);
        try{if(clip!=null && clip.hasPrimaryClip() && clip.getPrimaryClip().getItemCount()>0){CharSequence t=clip.getPrimaryClip().getItemAt(0).getText();if(t!=null && ScenicRules.videoId(t.toString())!=null)url.setText(t);}}catch(RuntimeException ignored){}
        s.body.addView(u.space(28));s.body.addView(url,new LinearLayout.LayoutParams(-1,-2));Consumer<String> wrong=u.wrong(s.body,url);
        s.action("Cancel",Style.SECONDARY,null,true);
        s.action("Scenic Ride",show==null?Style.PRIMARY:Style.SECONDARY,()->{
            String id=ScenicRules.videoId(url.getText().toString());
            if(id==null){wrong.accept("Paste a YouTube video link, such as youtu.be/…");return;}
            s.dialog.dismiss();scenic.accept(id);
        },false);
        if(show!=null){
            View ride=s.actions.getChildAt(s.actions.getChildCount()-1);Runnable known=()->Ui.enable(ride,ScenicRules.videoId(url.getText().toString())!=null);known.run();
            url.addTextChangedListener(new android.text.TextWatcher(){
                public void beforeTextChanged(CharSequence t,int from,int count,int after){}
                public void onTextChanged(CharSequence t,int from,int before,int count){}
                public void afterTextChanged(android.text.Editable t){known.run();}
            });
            s.action("Open",Style.PRIMARY,()->{
                String typed=url.getText().toString().trim(),full=typed.contains("://")?typed:"https://"+typed,clean=WatchActivity.cleanLink(typed);
                if(clean==null){
                    // An empty or broken address counts as a code site too (NetRules is careful), but that isn't what's wrong with it.
                    boolean closed=!WatchResume.host(full).isEmpty() && NetRules.closed(full);
                    wrong.accept(closed?"This site doesn’t open on the bike":"Enter a web address, such as youtube.com/watch?v=…");return;
                }
                s.dialog.dismiss();show.accept(clean);
            },false);
        }
        Studio.fullScreen(s.dialog.getWindow());s.show(620); // over a ride too: Android's bars stay away
    }
    private static void accounts(MainActivity a){
        Ui u=a.u;
        Ui.Sheet accounts=u.sheet("Streaming Accounts","All riders share these sign-ins.\nEach profile keeps its own place.");
        if(!protectedVideo()){TextView drm=u.caption("Protected video doesn’t play on this bike.");drm.setGravity(Gravity.CENTER_HORIZONTAL);accounts.body.addView(u.space(14));accounts.body.addView(drm);}
        if(qa(a))accounts.body.addView(u.quietLink("QA video",()->accounts.close(()->a.openWatch("qa"))));
        accounts.leading("Sign Out of All Services",Style.DANGER,()->
            u.sheet("Sign Out of All Services?","This signs everyone out, including YouTube Music, and clears saved playback positions.")
             .action("Cancel",Style.SECONDARY,null,true)
             .action("Sign Out",Style.DANGER,()->{
                 if(!GeckoHost.ready(a)){a.notice(GeckoHost.MISSING);return;} // the sign-ins live in the web engine
                 java.util.LinkedHashSet<String> domains=new java.util.LinkedHashSet<>(java.util.Arrays.asList("google.com","accounts.google.com"));
                 for(WatchActivity.Service sv:WatchActivity.SERVICES)domains.addAll(java.util.Arrays.asList(sv.hosts));
                 // The sign-ins live in Ride Together's own browser engine (GeckoHost), one site at a time.
                 java.util.LinkedHashSet<String> sites=new java.util.LinkedHashSet<>();
                 for(String d:domains)sites.add(WatchActivity.baseDomain(d));
                 for(String site:sites)GeckoHost.forget(a,site);
                 WatchMemory.forgetAll(a.house.prefs);a.show(MainActivity.Screen.WATCH);
                 a.notice("Signed out of all services");
             },true).show());
        accounts.action("Done",Style.PRIMARY,null,true).show(520);
    }
    private static boolean protectedVideo(){try{return MediaDrm.isCryptoSchemeSupported(WIDEVINE);}catch(RuntimeException e){return false;}}
    /** The QA app has test videos and lines of its own; the preview app is a QA build too, but its pages are looked at as riders see them. */
    static boolean qa(Context c){return BuildFlags.QA && c.getPackageName().endsWith(".qa");}

    // ---------------------------------------------------------------- What pauses a show
    /** The minimum in a few characters: "70 rpm", "70 rpm + 50 W", "Off". */
    static String limit(int rpm,int watts){return rpm==0 && watts==0?"Off":rpm==0?watts+" W":rpm+" rpm"+(watts==0?"":" + "+watts+" W");}
    /** The whole rule, as the three figures say it. */
    static String rule(int rpm,int watts,int grace){
        if(rpm==0 && watts==0)return "Shows play on, however slowly you ride.";
        return "A show pauses "+(grace==0?"as soon as you drop":"after "+grace+" seconds")+" below "+(rpm==0?"":rpm+" rpm")+(rpm==0 || watts==0?"":" or ")+(watts==0?"":watts+" W")+".";
    }
    /**
     * The one word for the show in the deck: what its page does now. "" while there is nothing to say it about: the page failed or is
     * still on its way ({@code video} false), or the rider paused the show there. {@code begun}: a ride is under way or paused.
     */
    static String word(WatchGate.State gate,boolean riding,boolean begun,boolean video,boolean plays){
        if(!video)return "";
        if(gate!=WatchGate.State.PAUSED && plays)return gate==WatchGate.State.WARNING?"Pausing":"Playing";
        return !begun?"Ready":!riding || gate==WatchGate.State.PAUSED?"Paused":"";
    }
    static void minimum(MainActivity a){
        Minimum m=new Minimum(a,a.u,a.house,a.rider,a::refreshShell);
        new Runnable(){public void run(){
            if(!m.sheet.dialog.isShowing())return;
            // The shell lets go of the line whenever it draws its page again, and it does when pedaling starts a ride.
            if(a.watchPreview!=m.state){a.watchPreview=m.state;a.refreshShell();}
            m.state.postDelayed(this,500);
        }}.run();
        m.sheet.dialog.setOnDismissListener(dialog->{
            if(a.watchPreview==m.state)a.watchPreview=null;
            if(!a.isDestroyed() && !a.isFinishing() && a.screen==MainActivity.Screen.WATCH)a.show(a.screen);
        });
    }
    /** With each reading of the bike, while the sheet is open over the shell: a show plays here only in the Mini Player. */
    static void preview(MainActivity a,TextView view,boolean fresh){
        Activity box=VideoBox.current();
        Minimum.follow(a.u,view,a.watchRule(a.rider),fresh?a.latest:null,box instanceof WatchActivity && ((WatchActivity)box).videoPlaying());
    }
    /**
     * The line under the sheet's title: what the bike reads, and against a minimum how that stands. "Playing" only while a show really
     * plays. {@code fresh}: whether there are readings.
     */
    static String reads(WatchGate rule,boolean fresh,long rpm,double watts,boolean plays){
        if(!fresh)return "Waiting for bike readings";
        return rpm+" rpm · "+RideText.power(watts)+" W"+(rule.off()?"":!rule.meets(true,rpm,watts)?" · Below minimum":plays?" · Playing":" · Above minimum");
    }

    /** The rider's minimum: cadence, power and how soon, each with − and +. A change is saved at once; then {@code changed} runs. */
    static final class Minimum {
        /** In mockup px: it fits beside the Mini Player, which plays on while the minimum is set. */
        static final int WIDE=1264;
        final Ui.Sheet sheet;
        /** Under the title: what the bike reads and whether that keeps a show playing. Its host keeps it up to date with {@link #follow}. */
        final TextView state;
        Minimum(Activity a,Ui u,Household h,String who,Runnable changed){
            sheet=u.panel(Gravity.CENTER,.95f).wide(WIDE);
            LinearLayout page=u.column();page.setPadding(u.m(56),u.m(48),u.m(56),u.m(52));sheet.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
            LinearLayout head=u.sheetHead("Auto-Pause"," ",u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->sheet.close(null)));page.addView(head);
            state=(TextView)((ViewGroup)head.getChildAt(0)).getChildAt(2);state.setTextSize(sp(24));

            TextView says=u.text("",sp(24),TERTIARY,MEDIUM);
            Pick cadence=new Pick(u,"Cadence","rpm",true,RPM),power=new Pick(u,"Power","watts",true,WATTS),delay=new Pick(u,"Pause delay","seconds",false,GRACE);
            Runnable draw=()->{
                int rpm=h.watchMinRpm(who),watts=h.watchMinWatts(who),grace=h.watchGrace(who);
                cadence.set(rpm);power.set(watts);delay.set(grace);MainActivity.setText(says,rule(rpm,watts,grace));
            };
            cadence.on(n->{h.setWatch(who,n,h.watchMinWatts(who),h.watchGrace(who));draw.run();changed.run();});
            power.on(n->{h.setWatch(who,h.watchMinRpm(who),n,h.watchGrace(who));draw.run();changed.run();});
            delay.on(n->{h.setWatch(who,h.watchMinRpm(who),h.watchMinWatts(who),n);draw.run();changed.run();});
            LinearLayout figures=u.row();
            for(Pick p:new Pick[]{cadence,power,delay}){if(figures.getChildCount()>0)figures.addView(u.fill());figures.addView(p,new LinearLayout.LayoutParams(u.m(352),-2));}
            page.addView(u.space(44));page.addView(figures,new LinearLayout.LayoutParams(-1,-2));page.addView(u.space(48));

            LinearLayout foot=u.row();foot.addView(says,Ui.weight(1));foot.addView(u.space(40));
            LinearLayout mini=u.row();mini.setPadding(u.m(32),0,u.m(18),0);mini.setBackground(u.shape(RAISED,200));foot.addView(mini,new LinearLayout.LayoutParams(-2,u.m(88)));
            page.addView(foot,new LinearLayout.LayoutParams(-1,-2));
            Runnable[] paint={null};
            paint[0]=()->{
                boolean on=h.boxGate(who);mini.removeAllViews();
                mini.addView(u.text("Apply to Mini Player",sp(25),TEXT,MEDIUM));mini.addView(u.space(26));mini.addView(u.toggle(on));
                mini.setContentDescription("Apply to Mini Player, "+(on?"on":"off"));
            };
            u.tappable(mini,200,()->{h.setBoxGate(who,!h.boxGate(who));paint[0].run();changed.run();});
            paint[0].run();draw.run();
            RideMenu.keepImmersive(a,sheet);sheet.show();
        }
        /** {@link #reads}, with a dot in its state's colour. {@code s} is null while nothing fresh arrives; {@code plays}: a show plays now. */
        static void follow(Ui u,TextView view,WatchGate rule,BikeTelemetry.Sample s,boolean plays){
            boolean fresh=s!=null;long rpm=fresh?s.cadence:0;double watts=fresh?s.watts:0;MainActivity.setText(view,reads(rule,fresh,rpm,watts,plays));
            int color=rule.off() || !fresh?IDLE:rule.meets(true,rpm,watts)?GREEN:GOLD;
            if(!Integer.valueOf(color).equals(view.getTag())){view.setTag(color);view.setTextColor(color==IDLE?TERTIARY:TEXT);u.dotted(view,color);}
        }
    }
    /** One of a few values with − and + at its sides, large enough while pedaling. */
    private static final class Pick extends LinearLayout {
        private final int[] values;private final String unit;private final boolean off;private final TextView figure,below;private final View less,more;private int now=-1;private IntConsumer chosen=n->{};
        /** {@code off}: 0 means it doesn't count. */
        Pick(Ui u,String name,String unit,boolean off,int[] values){
            super(u.context);this.values=values;this.unit=unit;this.off=off;setOrientation(VERTICAL);setGravity(Gravity.CENTER_HORIZONTAL);
            addView(u.text(name,sp(24),TERTIARY,MEDIUM),wrap());addView(u.space(10));
            LinearLayout r=u.row();
            less=u.iconButton(R.drawable.ic_remove,name+": lower",59,GLASS,TEXT,()->to(next(-1)));more=u.iconButton(R.drawable.rt_ic_add,name+": higher",59,GLASS,TEXT,()->to(next(1)));
            figure=u.number("",sp(84));figure.setGravity(Gravity.CENTER);figure.setSingleLine(true);
            r.addView(less);r.addView(figure,new LayoutParams(0,-2,1));r.addView(more);addView(r,new LayoutParams(-1,-2));
            below=u.text(" ",sp(22),TERTIARY,MEDIUM);addView(below,wrap());
        }
        void on(IntConsumer c){chosen=c;}
        void set(int value){
            now=value;boolean none=off && value==0;MainActivity.setText(figure,none?"Off":Integer.toString(value));MainActivity.setText(below,none?" ":unit);
            Ui.enable(less,next(-1)>=0);Ui.enable(more,next(1)>=0);
        }
        /** The nearest value on that side, -1 when there is none. A value from elsewhere that isn't in the list counts from where it stands. */
        private int next(int way){int best=-1;for(int v:values)if(way>0?v>now && (best<0 || v<best):v<now && v>best)best=v;return best;}
        private void to(int value){if(value>=0)chosen.accept(value);}
    }

    // ---------------------------------------------------------------- Over a show (Watch mode and Scenic)
    /** The way out, first in the deck. */
    static View back(Ui u,Runnable leave){return u.iconButton(R.drawable.ic_back,"Back to app",56,GLASS,TEXT,leave);}
    /** The state of the show in a few large words, in the middle of the page while it's held. Touches go through it to the page. */
    static TextView held(Ui u,FrameLayout root,RideDeck deck){
        TextView card=u.text("",sp(44),TEXT,BOLD);card.setGravity(Gravity.CENTER);card.setBackground(u.shape(0xa3000000,R_SHEET/1.5f));
        card.setPadding(u.m(68),u.m(46),u.m(68),u.m(48));card.setVisibility(View.GONE);
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER);at.bottomMargin=deck.barHeight()/2;root.addView(card,at);return card;
    }
    /** The video box's one line, clear of the box's own buttons. */
    static TextView boxNote(Ui u,FrameLayout root){
        TextView note=u.text("",13,TEXT,SEMIBOLD);note.setBackground(u.shape(0xf21c1c1e,200));note.setPadding(u.dp(12),u.dp(5),u.dp(12),u.dp(5));note.setVisibility(View.GONE); // nearly solid: a web page's own header lies under it
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);at.topMargin=u.dp(8);root.addView(note,at);return note;
    }
    /** Going into the box: "Riding as Alex" would cover most of it, and nothing in a box can be tapped. */
    static void justVideo(FrameLayout root){View who=root.findViewWithTag("rider-banner");if(who!=null)who.setVisibility(View.GONE);}
    /** QA app only: the page's readings, small at the top left. Null in every other build. */
    static TextView qaLine(Ui u,FrameLayout root){
        if(!qa(u.context))return null;
        TextView line=Ui.lines(u.caption(""),1);line.setTextSize(11);line.setTextColor(GOLD);root.addView(line,new FrameLayout.LayoutParams(-2,-2));return line;
    }
}
