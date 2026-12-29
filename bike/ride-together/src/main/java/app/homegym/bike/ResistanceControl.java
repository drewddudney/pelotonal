package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.graphics.*;
import android.os.SystemClock;
import android.view.*;
import android.widget.*;
import java.util.function.Supplier;
import static app.homegym.bike.Ui.*;

/**
 * Auto resistance in the rider's hands. {@link #start} is one tap on Auto, {@link Nudge} is − and + beside the switch, and
 * {@link #show} is the page with everything Auto can do and the rider's own limit. They only state what Auto should do:
 * {@link AutoResistance} decides, and {@link RideService} alone speaks to the motor.
 *
 * The view itself is the switch ({@link AutoSwitch}) floating over the shell's pages, and over a dimmed page beside an open side panel,
 * only while Auto is on or was stopped by the knob or a fault. It stands where nothing covers it: over the right end of the ride bar,
 * at the left while a video box or a panel lies there, above the keyboard while somebody types. Manual is never more than one tap away.
 */
final class ResistanceControl extends FrameLayout {
    /** Mockup px: the switch, and what a page keeps free for it above the ride bar. */
    static final int WIDE=384,TALL=84,GAP=14;
    /** Mockup px above the lower edge: where it stands on the shell's pages, over the dock and the ride's figures. */
    static final int ABOVE=RideBar.LIFT+RideBar.TALL+GAP;
    /** What only the place it's in knows. */
    interface Shell {
        /** Another switch is in reach: this one steps aside. */
        boolean ownSwitch();
        /** How far above the lower edge of its place it stands now, in px. */
        int above();
        /** The left and right edge of a panel that lies over the page, in px; {0, 0} for none. */
        default int[] panel(){return new int[2];}
        /** It appeared, went away or changed its place. */
        default void moved(){}
    }
    private final Supplier<RideService> service;private final Ui u;private final AutoSwitch who;private final Shell shell;
    ResistanceControl(Activity a,Ui u,Supplier<RideService> service,Shell shell){
        super(a);this.u=u;this.service=service;this.shell=shell;who=new AutoSwitch(a,u,service,188,76,23,false).floating().reach(0);addView(who,new LayoutParams(-2,-2));setVisibility(GONE);
    }
    /** How it's added to its place; {@link #update} finds the spot there. */
    FrameLayout.LayoutParams place(){return new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.LEFT);}
    void update(){
        RideService r=service.get();who.update();boolean on=r!=null && (r.resistance.enabled || r.resistance.locked()) && !shell.ownSwitch();
        FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)getLayoutParams();boolean moved=on!=(getVisibility()==VISIBLE);
        if(on && p!=null){
            int above=shell.above(),x=spot(above);
            if(p.leftMargin!=x || p.bottomMargin!=above){p.leftMargin=x;p.bottomMargin=above;setLayoutParams(p);moved=true;}
        }
        if(!moved)return;
        setVisibility(on?VISIBLE:GONE);shell.moved();
    }
    private int spot(int above){View place=(View)getParent();int[] at=new int[2];place.getLocationOnScreen(at);return spot(u,at[1]+place.getHeight()-above,shell.panel());}
    /** Its left edge when its lower edge is {@code bottom} px down the screen: clear of an open panel, and of the video box when that lies over this row. */
    static int spot(Ui u,int bottom,int[] panel){
        int gap=u.m(24);Activity a=VideoBox.current();Rect box=a==null?new Rect():VideoBox.bounds(a);
        if(!box.isEmpty() && (box.bottom+gap<=bottom-u.m(TALL) || box.top-gap>=bottom))box=new Rect();
        return BoxRoom.spot(u.context.getResources().getDisplayMetrics().widthPixels,u.m(WIDE),u.m(Studio.EDGE),gap,panel[0],panel[1],box.left,box.right);
    }
    /** It stands at the left end of its row, where a note that passes over the page would be. */
    boolean atLeft(){return getVisibility()==VISIBLE && ((FrameLayout.LayoutParams)getLayoutParams()).leftMargin<u.m(WIDE);}

    /**
     * For a question that opens by itself over a page (a phone that wants to pair, a web page that asks). Auto goes on behind it, and the
     * page's switch lies under what dims the page, so the sheet has one of its own in the same place for as long as Auto is on.
     */
    static void beside(Ui.Sheet sheet,Ui u,Supplier<RideService> service){
        stand(sheet.frame,ABOVE,new AutoSwitch(u.context,u,service,188,76,23,false,new AutoSwitch.Does(){
            public void manual(RideService r){r.manualResistance();}
            public void start(RideService r){begin(r);}
            public void more(RideService r){} // the question comes first
        }),u,service);
    }
    /** The same for a whole page that lies over the shell (a ride's charts): {@code above} mockup px over its lower edge. */
    static void over(FrameLayout page,int above,Activity a,Ui u,Supplier<RideService> service){stand(page,above,new AutoSwitch(a,u,service,188,76,23,false),u,service);}
    private static void stand(FrameLayout place,int above,AutoSwitch who,Ui u,Supplier<RideService> service){
        who.floating().reach(0);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.LEFT);p.bottomMargin=u.m(above);who.setVisibility(GONE);place.addView(who,p);
        who.post(new Runnable(){public void run(){
            if(!who.isAttachedToWindow())return;
            RideService r=service.get();boolean on=r!=null && (r.resistance.enabled || r.resistance.locked());
            if(on){who.update();int x=spot(u,place.getHeight()-p.bottomMargin,new int[2]);if(p.leftMargin!=x){p.leftMargin=x;who.setLayoutParams(p);}}
            int show=on?VISIBLE:GONE;if(who.getVisibility()!=show)who.setVisibility(show);who.postDelayed(this,250);
        }});
    }

    private static Household house(Context c){return new Household(c.getSharedPreferences("household",0));}
    /** What keeps Auto from starting; "" when nothing does. */
    private static String problem(RideService r){
        AutoSource with=r.autoSource();
        if(with==AutoSource.NONE)return AutoWords.NO_TRACK;
        if(r.resistanceVersion()!=AutoResistance.CHECKED_VERSION)return AutoWords.UPDATED;
        if(r.latest==null || r.latest.hardware==null || !r.latest.hardware.problem(SystemClock.elapsedRealtime()).isEmpty())return AutoWords.UNREAD;
        return with==AutoSource.LESSON && !r.classAutoAvailable()?AutoWords.NO_CUES:"";
    }
    /**
     * One tap on Auto. By itself it holds the resistance the rider has right now, so nothing moves until they ask for more; with a
     * downloaded class, a track or this ride's intervals it goes on with those. When it can't, the page says why. After a class or a
     * game it's the rider's own again, in the same ride ({@link AutoSource}).
     */
    static boolean start(Activity a,Ui u,RideService r){
        if(r==null)return false;
        if(begin(r))return true;
        show(a,u,r);return false;
    }
    /** The same where there's no page to say why. */
    static boolean begin(RideService r){
        AutoResistance p=r.resistance;BikeTelemetry.Sample s=r.latest;
        if(r.autoSource()==AutoSource.OWN && !"intervals".equals(p.profile) && s!=null && s.fresh())r.resistanceSettings("hold",s.resistance,p.work,house(r).resistanceCeiling(r.rider));
        return r.enableResistance();
    }

    /** How long the finger rests before a level it chose goes to the ride: a row of taps is one change. */
    private static final long REST_MS=280;
    /**
     * − and + for the level Auto holds. It shows at once and goes to the ride when the finger rests, but only to the Auto it was
     * chosen for ({@link Touch.Choice}): the knob, Manual, another ride or program in the meantime wins, and so does leaving the page.
     */
    static final class Nudge {
        private final View on;private final Supplier<RideService> service;private final Runnable shown;private final Touch.Choice choice=new Touch.Choice();
        private final Runnable send=this::send;
        Nudge(View on,Supplier<RideService> service,Runnable shown){
            this.on=on;this.service=service;this.shown=shown;
            on.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
                public void onViewAttachedToWindow(View v){}
                public void onViewDetachedFromWindow(View v){on.removeCallbacks(send);choice.drop();}
            });
        }
        /** Where Auto is heading, what was just chosen included. */
        int goal(RideService r){return r==null?-1:choice.goal(r.resistance,r.sessionId,r.rider,r.engine.durationMs);}
        void by(int points){
            RideService r=service.get();if(r==null || !choice.by(points,r.resistance,r.sessionId,r.rider,r.engine.durationMs))return;
            on.removeCallbacks(send);on.postDelayed(send,REST_MS);shown.run();
        }
        private void send(){
            RideService r=service.get();if(r==null)return;
            AutoResistance p=r.resistance;int[] to=choice.take(p,r.sessionId,r.rider);if(to!=null)r.resistanceSettings(p.profile,to[0],to[1],p.ceiling);
        }
    }

    // ---------------------------------------------------------------- What Auto should do
    /**
     * Two programs as pictures (or the one a class or a track sets), their levels with − and +, and the rider's limit. The switch in
     * the foot is the one from the riding page: Auto begins with these levels, for this ride only, and Manual is always there. While
     * Auto is on, a change counts at once. Whatever happens behind the page wins: it shows what the ride does, and "Hold at" goes along
     * with the knob until the rider sets it here.
     */
    static Ui.Sheet show(Activity a,Ui u,RideService ride){
        AutoResistance p=ride.resistance;Household house=house(a);String rider=ride.rider;
        AutoSource with=ride.autoSource();boolean game=with==AutoSource.TRACK,own=with==AutoSource.OWN || with==AutoSource.NONE;
        final int[] limit={house.resistanceCeiling(rider)},hold={p.hold},easy={house.easyResistance(rider)},push={house.pushResistance(rider)};
        final boolean[] turns={own && "intervals".equals(p.profile)},set={false};
        if(turns[0]){easy[0]=p.hold;push[0]=p.work;}

        Ui.Sheet sheet=u.panel(Gravity.CENTER,.95f).wide(1240);
        LinearLayout page=u.column();page.setPadding(u.m(56),u.m(48),u.m(56),u.m(52));sheet.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        LinearLayout head=u.sheetHead("Auto Resistance"," ",u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->sheet.close(null)));page.addView(head);
        TextView state=(TextView)((ViewGroup)head.getChildAt(0)).getChildAt(2);state.setTextSize(sp(24));
        page.addView(u.space(32));

        LinearLayout programs=u.row();page.addView(programs,new LinearLayout.LayoutParams(-1,u.m(232)));
        LinearLayout levels=u.row();LinearLayout.LayoutParams below=new LinearLayout.LayoutParams(-1,-2);below.topMargin=u.m(40);
        Program flat=new Program(u,own?"Hold":game?"With the Track":"With the Instructor",own?"One level, as long as you like":game?"As steep as the road":"The range they call out",own?0:2);
        Program waves=own?new Program(u,"Intervals","2 min push, 2 min easy",1):null;
        Level first=new Level(u,"Hold at",0,100),second=new Level(u,"Push at",0,100),most=new Level(u,"Never above",1,100);

        View key=sheet.panel;final Runnable[] draw={null};final Touch.Mark[] mark={null};final AutoWords.Who[] seen={null};
        Runnable apply=()->{
            if(turns[0])house.setIntervalResistance(rider,easy[0],push[0]);
            ride.resistanceSettings(turns[0]?"intervals":"hold",turns[0]?easy[0]:hold[0],turns[0]?push[0]:p.work,limit[0]);
        };
        // While Auto is on the ride takes a change when the finger rests, if it's still the Auto the change was for. The limit is the
        // rider's own and always counts.
        Runnable send=()->{
            if(limit[0]!=house.resistanceCeiling(rider))house.setResistanceCeiling(rider,limit[0]);
            Touch.Mark on=mark[0];mark[0]=null;if(on!=null && on.still(p,ride.sessionId,ride.rider))apply.run();
        };
        Runnable changed=()->{
            if(own && p.enabled && (mark[0]==null || !mark[0].still(p,ride.sessionId,ride.rider)))mark[0]=new Touch.Mark(p,ride.sessionId,ride.rider);
            draw[0].run();key.removeCallbacks(send);key.postDelayed(send,REST_MS);
        };
        // Closed before the finger had rested: the level on the page counts, now and not from a page that's gone.
        key.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
            public void onViewAttachedToWindow(View v){}
            public void onViewDetachedFromWindow(View v){key.removeCallbacks(send);send.run();}
        });
        first.on(n->{if(turns[0])easy[0]=n;else{hold[0]=n;set[0]=true;}changed.run();});second.on(n->{push[0]=n;changed.run();});most.on(n->{limit[0]=n;changed.run();});
        if(own){
            u.tappable(flat,R_TILE/1.5f,()->{if(turns[0]){turns[0]=false;changed.run();}});u.tappable(waves,R_TILE/1.5f,()->{if(!turns[0]){turns[0]=true;changed.run();}});
            programs.addView(flat,new LinearLayout.LayoutParams(0,-1,1));programs.addView(Studio.gap(u,24));programs.addView(waves,new LinearLayout.LayoutParams(0,-1,1));
        }else programs.addView(flat,new LinearLayout.LayoutParams(-1,-1));
        for(Level l:new Level[]{first,second,most}){if(levels.getChildCount()>0)levels.addView(u.fill());levels.addView(l,new LinearLayout.LayoutParams(u.m(340),-2));}
        page.addView(levels,below);

        LinearLayout foot=u.row();LinearLayout.LayoutParams last=new LinearLayout.LayoutParams(-1,-2);last.topMargin=u.m(44);page.addView(foot,last);
        TextView note=u.text(game?"The knob always wins.":"Goes up only after the first 2 minutes, at a steady 50 rpm.\nThe knob always wins.",sp(22),TERTIARY,MEDIUM);foot.addView(note,Ui.weight(1));foot.addView(u.space(40));
        AutoSwitch who=new AutoSwitch(a,u,()->ride,188,88,27,false,new AutoSwitch.Does(){
            public void manual(RideService r){mark[0]=null;r.manualResistance();sheet.close(null);}
            public void start(RideService r){
                mark[0]=null;house.setResistanceCeiling(rider,limit[0]);apply.run();
                if(r.enableResistance())sheet.close(null);else draw[0].run();
            }
            public void more(RideService r){sheet.close(null);} // Auto is on, with the levels on this page
        });foot.addView(who);

        draw[0]=()->{
            boolean on=p.enabled;AutoWords.Who has=AutoWords.who(p);seen[0]=has;
            BikeTelemetry.Sample at=ride.latest;int reads=at!=null && at.fresh()?at.resistance:-1;
            if(own && mark[0]==null){
                if(on){set[0]=false;turns[0]="intervals".equals(p.profile);if(turns[0]){easy[0]=p.hold;push[0]=p.work;}else hold[0]=p.hold;}
                else if(!set[0] && reads>=0)hold[0]=reads;
            }
            // What keeps Auto from starting is said once, at the top, and nothing under it looks as if it were chosen.
            String wrong=problem(ride);boolean stuck=!on && !wrong.isEmpty();
            String line=stuck?wrong:AutoWords.line(p,ride.engine.durationMs,reads,at!=null?at.cadence:0,p.goal(ride.engine.durationMs),ride.autoJustResumed());
            MainActivity.setText(state,line.isEmpty()?reads<0?"Manual":"Manual · "+reads+" now":line);
            state.setTextColor(stuck || has==AutoWords.Who.STOPPED?WARN:on?TEXT:TERTIARY);
            int mine=readable(u.accent(),SURFACE);flat.set(!turns[0],own?hold[0]:-1,-1,limit[0],mine,stuck);if(waves!=null)waves.set(turns[0],easy[0],push[0],limit[0],mine,stuck);
            first.name(turns[0]?"Easy at":"Hold at");first.set(turns[0]?easy[0]:hold[0],limit[0]);second.set(push[0],limit[0]);most.set(limit[0],101);
            first.setVisibility(own && !stuck?View.VISIBLE:View.INVISIBLE);second.setVisibility(own && turns[0] && !stuck?View.VISIBLE:View.INVISIBLE);
            note.setVisibility(stuck?View.INVISIBLE:View.VISIBLE);who.able(!stuck);who.update();
        };
        draw[0].run();
        // The knob, a class or the bike can change things while this is open; who has the resistance shows at once.
        key.postDelayed(new Runnable(){private int n;public void run(){
            if(!sheet.dialog.isShowing())return;
            // Somebody else rides now, or the class or the game is over: this page is about something else.
            if(!ride.rider.equals(rider) || ride.autoSource()!=with){sheet.close(null);return;}
            if(++n%5==0 || AutoWords.who(p)!=seen[0])draw[0].run();key.postDelayed(this,100);
        }},100);
        RideMenu.keepImmersive(a,sheet);sheet.show();return sheet;
    }

    /** A program: what it's called, what it does, and a picture of it in bars as high as its levels. */
    private static final class Program extends FrameLayout {
        private final Ui u;private final android.graphics.drawable.GradientDrawable ground;private final Bars bars;private final View tick;
        Program(Ui u,String name,String says,int kind){
            super(u.context);this.u=u;ground=u.shape(RAISED,R_TILE/1.5f);setBackground(ground);
            TextView title=u.text(name,sp(30),TEXT,SEMIBOLD);u.at(this,title,32,26,-2,-2);
            TextView line=u.text(says,sp(22),TERTIARY,MEDIUM);line.setSingleLine(true);u.at(this,line,32,68,-2,-2);
            bars=new Bars(u,kind);FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,u.m(96),Gravity.BOTTOM);p.leftMargin=p.rightMargin=u.m(32);p.bottomMargin=u.m(24);addView(bars,p);
            FrameLayout mark=new FrameLayout(u.context);mark.setBackground(u.oval(TEXT));mark.addView(u.glyph(R.drawable.ic_check,BG,22),new FrameLayout.LayoutParams(u.m(22),u.m(22),Gravity.CENTER));tick=mark;u.end(this,mark,28,28,40,40);
            setContentDescription(name+". "+says);
        }
        /** {@code stuck}: Auto can't start, so no program is the chosen one. */
        void set(boolean on,int low,int high,int limit,int color,boolean stuck){
            if(stuck)on=false;ground.setColor(on?0xff3e3e41:RAISED);tick.setVisibility(on?VISIBLE:INVISIBLE);bars.set(on,low,high,limit,color);setSelected(on);
            bars.setVisibility(stuck?INVISIBLE:VISIBLE);if(isEnabled()==stuck)Ui.enable(this,!stuck);
        }
    }
    private static final class Bars extends View {
        private static final int[] ROAD={30,34,42,42,38,55,60,48,36,36,44,58,66,50,38};
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final int kind;private final float gap;private boolean on;private int low,high,limit,color;
        Bars(Ui u,int kind){super(u.context);this.kind=kind;gap=u.m(9);}
        void set(boolean chosen,int l,int h,int most,int c){if(chosen==on && l==low && h==high && most==limit && c==color)return;on=chosen;low=l;high=h;limit=most;color=c;invalidate();}
        @Override protected void onDraw(Canvas c){
            int n=15;float w=(getWidth()-(n-1)*gap)/n,h=getHeight();
            for(int i=0;i<n;i++){
                int level=Math.min(limit,kind==0?low:kind==1?(i/3%2==1?high:low):ROAD[i]);float top=h-Math.max(w*.6f,h*Math.min(1,(level-15)/(float)Math.max(25,limit-15)));
                paint.setColor(on?color:THUMB);c.drawRoundRect(i*(w+gap),top,i*(w+gap)+w,h,w*.3f,w*.3f,paint);
            }
        }
    }
    interface Chosen {void level(int value);}
    /** A level with − and + at its sides, large enough while pedalling; holding one of them runs on. */
    private static final class Level extends LinearLayout {
        private final TextView name,value;private final View less,more;private final int min,max;private int now=-1,top;private Chosen chosen=n->{};
        Level(Ui u,String says,int min,int max){
            super(u.context);this.min=min;this.max=top=max;setOrientation(VERTICAL);setGravity(Gravity.CENTER_HORIZONTAL);
            name=u.text(says,sp(24),TERTIARY,MEDIUM);addView(name,wrap());addView(u.space(10));
            LinearLayout r=u.row();r.setGravity(Gravity.CENTER);
            less=u.iconButton(R.drawable.ic_remove,"Lower",59,GLASS,TEXT,()->by(-1));more=u.iconButton(R.drawable.rt_ic_add,"Higher",59,GLASS,TEXT,()->by(1));
            u.runOn(less,()->by(-1));u.runOn(more,()->by(1));
            value=u.number("",sp(84));value.setGravity(Gravity.CENTER);value.setSingleLine(true);
            r.addView(less);r.addView(value,new LayoutParams(0,u.m(104),1));r.addView(more);addView(r,new LayoutParams(-1,-2));name(says);
        }
        void on(Chosen c){chosen=c;}
        void name(String says){MainActivity.setText(name,says);less.setContentDescription(says+": lower");more.setContentDescription(says+": higher");}
        /** {@code limit}: the rider's own; a level above it shows, and Auto stops at the limit. */
        void set(int v,int limit){
            if((v>=100)!=(now>=100) || now<0)value.setTextSize(sp(v>=100?72:84)); // three digits stay clear of the buttons
            now=v;top=Math.min(max,limit);MainActivity.setText(value,Integer.toString(v));value.setTextColor(v>limit?WARN:TEXT);Ui.enable(less,v>min);Ui.enable(more,v<top);
        }
        /** From a level above the limit, − goes straight to the limit: anything between changes nothing. */
        private void by(int n){int to=Math.max(min,Math.min(top,now+n));if(to!=now)chosen.level(to);}
    }
}
