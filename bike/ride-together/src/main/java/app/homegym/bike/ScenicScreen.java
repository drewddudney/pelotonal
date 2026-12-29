package app.homegym.bike;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.view.*;
import android.widget.*;
import org.json.*;
import static app.homegym.bike.Ui.*;

/**
 * Scenic rides, outside the ride itself: the Watch page's pictures, the panel where a route is picked (from Home, and over a
 * ride), and each rider's settings (their "1×" cadence, the video's sound). The ride plays in ScenicActivity.
 * Kept on this bike: "scenic-base:<rider>", "scenic-sound:<rider>", "scenic-memory:<rider>".
 */
final class ScenicScreen {
    private ScenicScreen(){}

    // ---------------------------------------------------------------- per-rider settings and memory
    static int base(SharedPreferences p,String rider){return ScenicRules.clampBase(p.getInt("scenic-base:"+rider,ScenicRules.DEFAULT_BASE));}
    static void setBase(SharedPreferences p,String rider,int rpm){p.edit().putInt("scenic-base:"+rider,ScenicRules.clampBase(rpm)).apply();}
    /** The video's own sound: off by default, so Ride Together's music plays over the ride. */
    static boolean sound(SharedPreferences p,String rider){return p.getBoolean("scenic-sound:"+rider,false);}
    static void setSound(SharedPreferences p,String rider,boolean on){p.edit().putBoolean("scenic-sound:"+rider,on).apply();}

    /** Where a rider was: the video, its name, the position and length (s) and when. Within 30 days, as Watch mode keeps places. */
    static final class Memory {
        final String id,title;final double position,length;final long savedAt;
        Memory(String id,String title,double position,double length,long savedAt){this.id=id;this.title=title==null?"":title;this.position=position;this.length=length;this.savedAt=savedAt;}
        double resumeAt(){return ScenicRules.resumeAt(position,length);}
        /** How far they got, 0 to 1, or -1 when that isn't known or the route begins again. */
        double far(){return resumeAt()>0?position/length:-1;}
        /** This rider is in the middle of that route. */
        boolean in(ScenicRules.Video v){return v.id.equals(id) && resumeAt()>0;}
        String label(){return title.isEmpty()?"Continue where you left off":"Continue · "+title;}
        static String key(String rider){return "scenic-memory:"+rider;}
        static Memory load(SharedPreferences p,String rider){
            String raw=p.getString(key(rider),null);if(raw==null)return null;
            try{
                JSONObject o=new JSONObject(raw);Memory m=new Memory(o.optString("id"),ScenicRules.name(o.optString("id"),o.optString("title")),o.optDouble("position",-1),o.optDouble("length",0),o.optLong("saved_at"));
                boolean valid=ScenicRules.videoId(m.id)!=null || (BuildFlags.QA && "qa".equals(m.id));
                return valid && WatchResume.fresh(m.savedAt,System.currentTimeMillis())?m:null;
            }catch(JSONException e){return null;}
        }
        void save(SharedPreferences p,String rider){
            try{JSONObject o=new JSONObject();o.put("id",id).put("title",title).put("saved_at",savedAt);if(length>0 && position>=0){o.put("position",position).put("length",length);}
                p.edit().putString(key(rider),o.toString()).apply();}catch(JSONException ignored){}
        }
    }

    // ---------------------------------------------------------------- opening a ride
    /** Opens Scenic (its own task, like Watch mode, so it can pop out into a box). The current cycling session carries on, unless it's a class or a game. */
    static void open(MainActivity a,Intent pick){
        a.hideKeyboard();if(!a.mayTake("scenic",""))return;
        VideoBox.close(); // one video at a time; Ride Together's music keeps playing (the ride's video starts muted)
        a.startVideo(new Intent(a,ScenicActivity.class).putExtras(pick==null?new Intent():pick));
    }
    static Intent video(String id,String title){return new Intent().putExtra("video",id).putExtra("title",title==null?"":title);}
    static Intent search(ScenicRules.Category c){return new Intent().putExtra("query",c.query).putExtra("category",c.id);}

    // ---------------------------------------------------------------- the pictures
    private static Scene art(String id){
        switch(id){
            case "mountains":return Scene.MOUNTAINS;
            case "cities":return Scene.CITIES;
            case "forest":return Scene.FOREST;
            case "night":return Scene.NIGHT;
            default:return Scene.COAST;
        }
    }
    /** Under a picture one word is enough. */
    private static String name(ScenicRules.Category c){return "night".equals(c.id)?"Night":c.name;}
    /** A kind of road: its picture, clean, and under it what it is. {@code w} and {@code h} are the picture's, in mockup px. */
    private static View place(Ui u,ScenicRules.Category c,float w,float h,float words,Runnable open){
        LinearLayout p=u.column();Ui.Picture art=Studio.picture(u,art(c.id),R_PICTURE,Math.max(w,h*1.5f),.5f,.5f);p.addView(art,Ui.lp(-1,u.m(h)));
        TextView name=u.text(name(c),sp(words),TEXT,SEMIBOLD);name.setSingleLine(true);LinearLayout.LayoutParams under=Ui.lp(-1,-2);under.topMargin=u.m(14);p.addView(name,under);
        p.setContentDescription("Scenic rides, "+c.name);u.tappable(p,R_PICTURE/1.5f,open);
        // The ripple belongs to the picture alone.
        android.graphics.drawable.Drawable wave=p.getForeground();p.setForeground(null);art.setForeground(wave);art.setDuplicateParentStateEnabled(true);
        return p;
    }

    /** On the Watch page: a tap leads to its two routes. */
    static void kind(MainActivity a,FrameLayout page,ScenicRules.Category c,float x,float wide,float high){a.u.at(page,place(a.u,c,wide,high,28,()->browse(a,c)),x,0,wide,-2);}

    // ---------------------------------------------------------------- the chooser: one panel, from the shell and over a ride
    interface Chooser {
        /** A route, a search, or where they left off. */
        void pick(Intent pick);
        /** Their 1× cadence. */
        void base();
        void close();
    }
    /** Its width in mockup px, and beside an open Mini Player: all the room there is. */
    static final int WIDE=1480,BESIDE=1272;
    private static int wide(){return VideoBox.current()!=null?BESIDE:WIDE;}
    static Ui.Sheet panel(Ui u){return u.panel(Gravity.CENTER,.95f).wide(wide());}
    static void browse(MainActivity a){browse(a,null);}
    private static void browse(MainActivity a,ScenicRules.Category first){
        if(!a.mayTake("scenic",""))return;Ui.Sheet s=panel(a.u);
        s.body.addView(chooser(a,a.u,a.prefs,a.rider,first,new Chooser(){
            public void pick(Intent intent){s.close(()->open(a,intent));}
            public void base(){s.close(()->pace(a,()->browse(a)));}
            public void close(){s.close(null);}
        }),new LinearLayout.LayoutParams(-1,-2));
        s.show();
    }
    /** The five pictures, or with {@code first} the two routes of that one. */
    static View chooser(Activity a,Ui u,SharedPreferences prefs,String rider,ScenicRules.Category first,Chooser cb){return new Picker(a,u,prefs,rider,cb).show(first);}
    /** Where to ride: the pictures, then in the same place the chosen one's routes. Both are equally high, so the panel stands still. */
    private static final class Picker extends FrameLayout {
        private static final int TALL=430,HEAD=90; // a title with a line under it is a little higher than the buttons beside it
        private final int wide=wide()-2*56;
        private final Activity a;private final Ui u;private final SharedPreferences prefs;private final Memory memory;private final String rider;private final Chooser cb;
        Picker(Activity a,Ui u,SharedPreferences prefs,String rider,Chooser cb){
            super(a);this.a=a;this.u=u;this.prefs=prefs;this.rider=rider;this.cb=cb;memory=Memory.load(prefs,rider);setPadding(u.m(56),u.m(48),u.m(56),u.m(52));
        }
        View show(ScenicRules.Category c){
            View old=getChildCount()>0?getChildAt(0):null;removeAllViews();LinearLayout page=u.column();
            page.addView(c==null?head("Scenic Rides",null,false,button("Open Link",()->WatchScreen.link(a,u,null,id->cb.pick(video(id,"")))),button("1× at "+base(prefs,rider)+" rpm",cb::base))
                :head(name(c),c.blurb,true,button("Search YouTube",()->cb.pick(search(c)))),Ui.lp(-1,u.m(HEAD)));
            page.addView(u.space(26));page.addView(c==null?places():routes(c),Ui.lp(-1,u.m(TALL)));addView(page,new LayoutParams(-1,-2));
            if(old!=null && Ui.motion()){page.setAlpha(0f);page.animate().alpha(1f).setDuration(180).start();}
            return this;
        }
        private TextView button(String label,Runnable run){TextView b=u.button(label,0,Style.SECONDARY,run);b.setMinHeight(u.m(84));b.setMinimumHeight(u.m(84));return b;}
        private View head(String title,String note,boolean back,View... tools){
            LinearLayout end=u.row();for(View t:tools){end.addView(t);end.addView(u.space(16));}
            if(BuildFlags.QA && WatchScreen.qa(a))end.addView(u.quietLink("QA scenic video",()->cb.pick(new Intent().putExtra("qa",true))),0);
            end.addView(u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,cb::close));
            LinearLayout h=u.sheetHead(title,note,end);
            if(back){h.addView(u.iconButton(R.drawable.ic_back,"All scenic rides",56,GLASS,TEXT,()->show(null)),0);h.addView(u.space(28),1);}
            return h;
        }
        /** The pictures and, where this rider has been before, the way back to it as the one thing to press. */
        private View places(){
            FrameLayout f=new FrameLayout(a);int n=ScenicRules.CATEGORIES.length;float gap=18,w=(wide-(n-1)*gap)/n,h=memory==null?TALL-48:w;
            for(int i=0;i<n;i++){ScenicRules.Category c=ScenicRules.CATEGORIES[i];u.at(f,place(u,c,w,h,26,()->show(c)),i*(w+gap),0,w,-2);}
            if(memory==null)return f;
            LinearLayout words=u.column();words.setGravity(Gravity.CENTER_VERTICAL);double from=memory.resumeAt();
            TextView title=u.text(memory.title.isEmpty()?"Where you left off":memory.title,sp(30),TEXT,SEMIBOLD);title.setSingleLine(true);title.setEllipsize(android.text.TextUtils.TruncateAt.END);words.addView(title);
            if(from>0){words.addView(u.space(5));words.addView(u.text(time(from)+" of "+time(memory.length),sp(24),TERTIARY,MEDIUM));}
            u.at(f,words,0,TALL-88,wide-320,88);
            TextView go=u.button("Continue",0,Style.START,()->cb.pick(new Intent().putExtra("continue",true)));go.setContentDescription(memory.label());u.end(f,go,0,TALL-88,260,88);
            return f;
        }
        private static String time(double seconds){return Ui.clock((long)(seconds*1000));}
        /** Its picture, large, and the two routes checked for it. */
        private View routes(ScenicRules.Category c){
            FrameLayout f=new FrameLayout(a);float w=wide*.45f;u.at(f,Studio.picture(u,art(c.id),R_PICTURE,w,.5f,.5f),0,0,w,TALL);
            LinearLayout list=u.column();View[] rows=new View[c.videos.length];for(int i=0;i<rows.length;i++)rows[i]=route(c.videos[i]);
            for(View r:rows){if(list.getChildCount()>0)list.addView(u.divider());list.addView(r,new LinearLayout.LayoutParams(-1,0,1));}
            u.at(f,list,w+56,0,wide-w-56,TALL);return f;
        }
        private View route(ScenicRules.Video v){
            LinearLayout r=u.row();LinearLayout words=u.column();boolean begun=memory!=null && memory.in(v);
            TextView title=Ui.lines(u.text(v.title,sp(34),TEXT,SEMIBOLD),2);words.addView(title);words.addView(u.space(10));
            TextView facts=u.text(begun?time(memory.resumeAt())+" of "+time(memory.length):v.length()+" · "+v.channel,sp(24),TERTIARY,MEDIUM);facts.setSingleLine(true);facts.setEllipsize(android.text.TextUtils.TruncateAt.END);words.addView(facts);
            if(begun){words.addView(u.space(16));Ui.Meter far=u.meter().set((float)memory.far(),riderColor(rider));words.addView(far,Ui.lp(-1,u.m(6)));}
            r.addView(words,Ui.weight(1));r.addView(u.space(32));
            FrameLayout play=new FrameLayout(a);play.setBackground(u.oval(RAISED));play.addView(u.glyph(R.drawable.rt_ic_play,TEXT,40),new LayoutParams(u.m(40),u.m(40),Gravity.CENTER));r.addView(play,Ui.lp(u.m(96),u.m(96)));
            r.setContentDescription(v.title);return u.tappable(r,24/1.5f,()->cb.pick(video(v.id,v.title)));
        }
    }

    // ---------------------------------------------------------------- the rider's 1× cadence
    static void pace(MainActivity a){pace(a,()->{});}
    /** From the shell, where nothing follows the pedaling yet: this sheet listens for it while it's open. */
    private static void pace(MainActivity a,Runnable done){
        ScenicRules.Calibrator steady=new ScenicRules.Calibrator();
        Ui.Sheet s=pace(a,a.u,a.prefs,a.rider,()->{
            BikeTelemetry.Sample now=a.latest;boolean fresh=now!=null && now.fresh();steady.add(android.os.SystemClock.elapsedRealtime(),fresh,fresh?now.cadence:0);return fresh?now:null;
        },steady::suggestion);
        s.dialog.setOnDismissListener(d->{if(!a.isFinishing() && !a.isDestroyed())done.run();});
    }
    /**
     * Scenic Pace: the cadence that plays a video at its own speed, with − and + in steps of 5, or from the last 20 s of steady
     * pedaling. Under it what every cadence plays, filled as far as the legs are now. A change is saved at once.
     * {@code bike}: the latest reading while it's fresh, else null.
     */
    static Ui.Sheet pace(Activity a,Ui u,SharedPreferences prefs,String rider,java.util.function.Supplier<BikeTelemetry.Sample> bike,java.util.function.IntSupplier steady){
        Ui.Sheet s=u.panel(Gravity.CENTER,.95f).wide(1120);
        LinearLayout page=u.column();page.setPadding(u.m(56),u.m(48),u.m(56),u.m(52));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        LinearLayout head=u.sheetHead("Scenic Pace"," ",u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->s.close(null)));page.addView(head);
        TextView state=(TextView)((ViewGroup)head.getChildAt(0)).getChildAt(2);state.setTextSize(sp(24));state.setContentDescription("Scenic preview");

        LinearLayout r=u.row();r.setGravity(Gravity.CENTER);TextView value=u.number("",N_HERO);value.setGravity(Gravity.CENTER);value.setSingleLine(true);Speeds speeds=new Speeds(u);
        TextView says=u.text("",sp(24),TERTIARY,MEDIUM),match=u.button("Match My Pedaling",R.drawable.ic_cadence,Style.SECONDARY,()->{});match.setContentDescription("Match my pedaling");
        ImageView[] ends=new ImageView[2];
        Runnable draw=()->{
            int b=base(prefs,rider),own=steady.getAsInt();BikeTelemetry.Sample now=bike.get();double rate=now==null?0:ScenicRules.target(true,now.cadence,b);
            MainActivity.setText(state,now==null?"No bike readings":now.cadence+" rpm now · "+ScenicRules.label(rate));state.setTextColor(now==null?TERTIARY:TEXT);
            MainActivity.setText(value,Integer.toString(b));value.setContentDescription("1× cadence "+b+" rpm");speeds.set(b,(float)rate,readable(riderColor(rider),RAISED));
            Ui.enable(ends[0],b>ScenicRules.MIN_BASE);Ui.enable(ends[1],b<ScenicRules.MAX_BASE);
            MainActivity.setText(says,"At "+b+" rpm a video plays at its own speed."+(own>0?"":"\nPedal steadily for 10 seconds to match your pace."));
            u.relabel(match,own>0?"Match My Pedaling · "+own+" rpm":"Match My Pedaling",R.drawable.ic_cadence);Ui.enable(match,own>0);
        };
        ends[0]=u.iconButton(R.drawable.ic_remove,"Lower 1× cadence",59,GLASS,TEXT,()->{setBase(prefs,rider,ScenicRules.stepBase(base(prefs,rider),-1));draw.run();});
        ends[1]=u.iconButton(R.drawable.rt_ic_add,"Raise 1× cadence",59,GLASS,TEXT,()->{setBase(prefs,rider,ScenicRules.stepBase(base(prefs,rider),1));draw.run();});
        u.runOn(ends[0],ends[0]::performClick);u.runOn(ends[1],ends[1]::performClick);
        match.setOnClickListener(v->{int own=steady.getAsInt();if(own>0){setBase(prefs,rider,own);draw.run();}});
        r.addView(ends[0]);r.addView(value,Ui.lp(u.m(236),-2));r.addView(ends[1]);
        page.addView(u.space(30));page.addView(r,Ui.lp(-1,-2));TextView unit=u.text("rpm",sp(24),TERTIARY,MEDIUM);unit.setGravity(Gravity.CENTER_HORIZONTAL);page.addView(unit,Ui.lp(-1,-2));
        page.addView(u.space(26));page.addView(speeds,Ui.lp(-1,u.m(Speeds.TALL)));page.addView(u.space(40));
        LinearLayout foot=u.row();foot.addView(says,Ui.weight(1));foot.addView(u.space(32));foot.addView(match,Ui.lp(-2,u.m(88)));page.addView(foot,Ui.lp(-1,-2));

        draw.run();View key=s.panel;
        key.postDelayed(new Runnable(){public void run(){if(!s.dialog.isShowing())return;draw.run();key.postDelayed(this,500);}},500);
        RideMenu.keepImmersive(a,s);return s.show();
    }
    /** A line from standing still to twice the speed: which cadence plays what, filled up to what the legs do now. */
    private static final class Speeds extends View {
        static final int TALL=112;
        private static final double[] RATES={.5,1,1.5,2};private static final String[] NAMES={"0.5×","1×","1.5×","2×"};
        private final android.graphics.Paint paint=new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG),words=new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);
        private final Ui u;private final String[] at=new String[4];private int base=-1,color;private float rate;
        Speeds(Ui u){super(u.context);this.u=u;words.setLetterSpacing(-.011f);words.setFontFeatureSettings("tnum");setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        void set(int b,float now,int mine){
            if(b==base && now==rate && mine==color)return;
            if(b!=base)for(int i=0;i<4;i++)at[i]=RATES[i]==1?"":ScenicRules.cadenceFor(RATES[i],b)+" rpm";
            base=b;rate=now;color=mine;invalidate();
        }
        @Override protected void onDraw(android.graphics.Canvas c){
            float w=getWidth(),h=u.m(14),y=u.m(46),r=h/2;paint.setColor(RAISED);c.drawRoundRect(0,y,w,y+h,r,r,paint);
            if(rate>0){paint.setColor(color);c.drawRoundRect(0,y,Math.max(h,Math.min(1,rate/2)*w),y+h,r,r,paint);}
            for(int i=0;i<4;i++){
                float x=(i+1)*w/4;boolean one=i==1,last=i==3;
                paint.setColor(one?TEXT:THUMB);if(!last)c.drawRoundRect(x-u.m(2),y-u.m(8),x+u.m(2),y+h+u.m(8),u.m(2),u.m(2),paint);
                words.setTextAlign(last?android.graphics.Paint.Align.RIGHT:android.graphics.Paint.Align.CENTER);
                words.setTypeface(face(SEMIBOLD));words.setTextSize(u.m(26));words.setColor(one?TEXT:SECONDARY);c.drawText(NAMES[i],x,u.m(26),words);
                words.setTypeface(face(MEDIUM));words.setTextSize(u.m(22));words.setColor(TERTIARY);c.drawText(at[i],x,u.m(104),words);
            }
        }
    }
}
