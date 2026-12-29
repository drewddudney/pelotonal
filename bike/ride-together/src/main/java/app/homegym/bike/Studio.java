package app.homegym.bike;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.LruCache;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.util.*;
import java.util.concurrent.*;
import static app.homegym.bike.Ui.*;

/**
 * How the shell's pages stand on the bike's landscape screen: the title at the top left, the page itself, and one glass dock that
 * floats over its end, as on the Tonal. Also the pictures, read off the main thread and kept while they're in use.
 */
final class Studio {
    private Studio(){}
    /** Mockup px: the margin at both sides, where a page starts under its title, and what the dock covers at the bottom. */
    static final int EDGE=64, TOP=140, FOOT=150;
    /** What Manual and Auto cover over the dock while Auto is on. */
    private static final int CHIP=94;
    /** The room a page that scrolls keeps free at its end: the dock, and Manual and Auto over it while they may be there. */
    static int foot(Ui u){return FOOT+(u.context instanceof MainActivity && ((MainActivity)u.context).switchDue()?CHIP:0);}
    /** The width between the margins. */
    static final int WIDE=1920-2*EDGE;

    /** Keep navigation accessible with an edge swipe, including when a sheet has focus. */
    static void fullScreen(android.view.Window window){
        window.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }

    // ---------------------------------------------------------------- Pages
    /**
     * A page of the shell. It has the whole screen: its title stands at the top left (the status, the Control Center and the person
     * are the shell's, at the top right), {@link #scroll} puts a page that can be longer than the screen under it, {@link #fill} one
     * that can't. A page that draws its own top places its parts with {@link Ui#at}.
     */
    static final class Page extends FrameLayout {
        final Ui u;
        /** The title and what stands beside it, on one line. */
        final LinearLayout head;
        Page(Ui u){
            super(u.context);this.u=u;head=u.row();
        }
        /** Something beside the title: a segment bar, a small button. */
        Page beside(View v){head.addView(u.space(36));head.addView(v);return this;}
        /** The page under the title, scrolling behind the dock. {@code body} is a column that already knows its own side margins or has none. */
        ScrollView scroll(View body){return scroll(body,true);}
        ScrollView scroll(View body,boolean margins){
            ScrollView s=new ScrollView(u.context){
                /** Android forgets the room at the foot here. Without this a page only a little longer than the space above the dock can't be dragged by its buttons. */
                @Override protected int computeVerticalScrollExtent(){return super.computeVerticalScrollExtent()-getPaddingBottom();}
            };
            s.setVerticalScrollBarEnabled(false);s.setOverScrollMode(View.OVER_SCROLL_NEVER);
            s.setClipToPadding(false);int side=margins?u.m(EDGE):0;s.setPadding(side,0,side,u.m(foot(u)));
            s.addView(body,new FrameLayout.LayoutParams(-1,-2));under(s,0);return s;
        }
        /** The page under the title, ending above the dock. */
        <T extends View> T fill(T body){
            FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,-1);p.leftMargin=p.rightMargin=u.m(EDGE);p.topMargin=u.m(TOP);p.bottomMargin=u.m(FOOT);addView(body,p);return body;
        }
        private void under(View v,int bottom){
            FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,-1);p.topMargin=u.m(TOP);p.bottomMargin=bottom;addView(v,p);
        }
    }
    /** A page with its name in 60 px at the top left. */
    static Page page(Ui u,String title){
        Page p=new Page(u);p.head.addView(u.pageTitle(title));
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-2,u.m(84));at.leftMargin=u.m(EDGE);at.topMargin=u.m(44);p.addView(p.head,at); // room for the tail of a "y", and for a finger on what stands beside it
        return p;
    }
    /** Nothing here yet: what it's for, when it fills, and at most one thing to do. In the middle of the page. */
    static View empty(Ui u,String title,String line,String action,Runnable run){
        LinearLayout c=u.column();c.setGravity(Gravity.CENTER);
        TextView t=u.text(title,sp(44),TEXT,BOLD);t.setGravity(Gravity.CENTER);t.setAccessibilityHeading(true);c.addView(t,Ui.wrap());
        if(line!=null){c.addView(u.space(16));TextView l=u.text(line,sp(26),TERTIARY,MEDIUM);l.setGravity(Gravity.CENTER);l.setMaxWidth(u.m(900));c.addView(l,Ui.wrap());}
        if(action!=null){TextView go=u.button(action,0,Style.START,run);go.setMinHeight(u.m(88));go.setMinimumHeight(u.m(88));c.addView(u.space(36));c.addView(go,Ui.wrap());}
        return c;
    }

    // ---------------------------------------------------------------- The dock
    /** What a page is called, everywhere it's named. */
    static String name(MainActivity.Screen s){return s.name().charAt(0)+s.name().substring(1).toLowerCase(Locale.ROOT);}
    static int mark(MainActivity.Screen s){
        switch(s){
            case HOME:return R.drawable.ic_home;case CLASSES:return R.drawable.ic_classes;case WATCH:return R.drawable.ic_tv;case MUSIC:return R.drawable.ic_music;
            case GAMES:return R.drawable.ic_games;case BOARD:return R.drawable.ic_board;case HISTORY:return R.drawable.ic_history;default:return R.drawable.ic_apps;
        }
    }
    /** The pages this bike has for somebody. Classes only once a class library is connected (or can be), games only in a build with some, the Board only where there's a race. */
    static List<MainActivity.Screen> screens(android.content.Context c,String rider){
        List<MainActivity.Screen> all=new ArrayList<>(Arrays.asList(MainActivity.Screen.values()));
        if(!BuildFlags.EXTRAS.classes(c))all.remove(MainActivity.Screen.CLASSES);
        if(!BuildFlags.EXTRAS.games())all.remove(MainActivity.Screen.GAMES);
        if(!Household.board(rider))all.remove(MainActivity.Screen.BOARD);
        return all;
    }
    interface Go {void to(MainActivity.Screen screen);}
    /**
     * One glass capsule with every page in it, the open one lit in the colour of the person. Before a ride each has its name under its
     * mark. During one the marks stand alone, larger and closer, so that the ride's own figures have room at both sides.
     */
    static final class Dock extends LinearLayout {
        static final int HEIGHT=98;
        private final Ui u;private final Go go;private MainActivity.Screen on;private int color;private boolean named;private List<MainActivity.Screen> shown;
        Dock(Ui u,Go go){
            super(u.context);this.u=u;this.go=go;setGravity(Gravity.CENTER_VERTICAL);setBackground(u.note(200));setClickable(true);
        }
        /** Cheap to call on every navigation: it only rebuilds when the page, the person's colour, the names or the list of pages changed. */
        void show(MainActivity.Screen selected,String rider,boolean names){
            List<MainActivity.Screen> screens=screens(u.context,rider);int mine=readable(u.accent(),LIT);
            if(selected==on && mine==color && names==named && screens.equals(shown))return;
            on=selected;shown=screens;color=mine;named=names;removeAllViews();int in=u.m(names?5:7);setPadding(in,in,in,in);
            for(MainActivity.Screen s:screens){
                boolean lit=s==selected;LinearLayout item=u.column();item.setGravity(Gravity.CENTER);
                item.addView(u.glyph(mark(s),lit?mine:0xffe5e5ea,names?34:40));
                if(names){item.addView(u.space(7));TextView label=u.text(name(s),sp(18),lit?mine:SECONDARY,SEMIBOLD);label.setSingleLine(true);item.addView(label,Ui.wrap());}
                item.setContentDescription(name(s));item.setSelected(lit);if(lit)item.setBackground(u.shape(LIT,200));
                u.tappable(item,200,()->go.to(s));
                addView(item,new LinearLayout.LayoutParams(u.m(names?BarRules.NAMED:BarRules.MARK),u.m(names?HEIGHT-10:BarRules.MARK)));
            }
        }
    }
    /** The ground of the open page in the dock. */
    static final int LIT=0xff3d3d41;
    /** A fade into the page's black under what floats at the bottom. */
    static View fade(Ui u){
        View v=new View(u.context);v.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP,new int[]{BG,0xb8000000,0}));
        v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);return v;
    }

    // ---------------------------------------------------------------- Pictures
    /** Decoded scenes, 12 MB at most: Home's and a few more. Every page keeps its own while it's open. */
    private static final LruCache<String,Bitmap> SCENES=new LruCache<String,Bitmap>(12*1024*1024){@Override protected int sizeOf(String k,Bitmap b){return b.getByteCount();}};
    /** Nobody sees the pages now: the next one reads its pictures again. */
    static void forget(){SCENES.evictAll();}
    private static final ExecutorService READER=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"Scenes");t.setDaemon(true);return t;});
    private static final Handler MAIN=new Handler(Looper.getMainLooper());
    /**
     * A scene with round corners ({@code radius} in mockup px), cropped around a point (fractions across and down) and decoded no
     * larger than {@code width} mockup px needs. A build without a picture for it gets the drawn one, cropped around its road and
     * its light. A scene that isn't in memory is read or drawn off the main thread; until then its place is grey.
     */
    static Ui.Picture picture(Ui u,Scene scene,float radius,float width,float x,float y){
        int resource=BuildFlags.EXTRAS.picture(scene);
        if(resource==0)return drawn(u,scene.drawn,radius,width);
        Ui.Picture art=new Ui.Picture(u.context,u.m(radius)).focus(x,y);
        android.content.res.Resources res=u.context.getResources();
        int sample=1;BitmapFactory.Options size=new BitmapFactory.Options();size.inJustDecodeBounds=true;size.inScaled=false;
        BitmapFactory.decodeResource(res,resource,size);
        while(size.outWidth/(sample*2)>=u.m(width))sample*=2;
        String key=resource+"/"+sample;Bitmap ready=SCENES.get(key);
        if(ready!=null){art.setImageBitmap(ready);return art;}
        BitmapFactory.Options o=new BitmapFactory.Options();o.inSampleSize=sample;o.inScaled=false;
        READER.execute(()->{
            Bitmap known=SCENES.get(key);Bitmap b=known!=null?known:BitmapFactory.decodeResource(res,resource,o);
            if(b==null)return;if(known==null)SCENES.put(key,b);
            MAIN.post(()->art.setImageBitmap(b));
        });
        return art;
    }
    private static Ui.Picture drawn(Ui u,String kind,float radius,float width){
        Ui.Picture art=new Ui.Picture(u.context,u.m(radius)).focus(.64f,.6f);
        int wide=Math.max(320,Math.min(1600,u.m(width))),high=wide*9/16;String key=kind+"/"+wide;Bitmap ready=SCENES.get(key);
        if(ready!=null){art.setImageBitmap(ready);return art;}
        READER.execute(()->{
            Bitmap known=SCENES.get(key),b=known!=null?known:Bitmap.createBitmap(wide,high,Bitmap.Config.ARGB_8888);
            if(known==null){Scenery s=new Scenery(kind);s.setBounds(0,0,wide,high);s.draw(new android.graphics.Canvas(b));SCENES.put(key,b);}
            MAIN.post(()->art.setImageBitmap(b));
        });
        return art;
    }
    /** Soft light in people's colours behind a dark page. It is worked out once, small, and only scaled when the page draws. */
    static final class Glow extends View {
        private static final int SMALL=4;private android.graphics.Bitmap light;private String key="";
        private final android.graphics.Paint paint=new android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG|android.graphics.Paint.DITHER_FLAG);
        Glow(Ui u){super(u.context);setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        /** One light per colour, centred at {@code x}, {@code y} and {@code rx} by {@code ry} large, in mockup px. */
        void set(int[] colors,float[] x,float y,float rx,float ry){
            String now=java.util.Arrays.toString(colors)+java.util.Arrays.toString(x)+y+rx+ry;if(now.equals(key))return;key=now;
            light=android.graphics.Bitmap.createBitmap(1920/SMALL,1080/SMALL,android.graphics.Bitmap.Config.ARGB_8888);
            android.graphics.Canvas c=new android.graphics.Canvas(light);android.graphics.Paint p=new android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG);
            for(int i=0;i<colors.length;i++){
                int tone=colors[i];c.save();c.translate(x[i]/SMALL,y/SMALL);c.scale(rx/SMALL,ry/SMALL);
                p.setShader(new android.graphics.RadialGradient(0,0,.7f,new int[]{alpha(tone,.30f),alpha(tone,.17f),alpha(tone,.05f),alpha(tone,0)},new float[]{0,.4f,.75f,1},android.graphics.Shader.TileMode.CLAMP));
                c.drawRect(-1,-1,1,1,p);c.restore();
            }
            invalidate();
        }
        @Override protected void onDraw(android.graphics.Canvas c){if(light!=null)c.drawBitmap(light,null,new android.graphics.Rect(0,0,getWidth(),getHeight()),paint);}
    }

    // ---------------------------------------------------------------- Words
    static TextView headline(Ui u,String title,float size){
        TextView text=u.text(title,sp(size),TEXT,BOLD);
        text.setFontFeatureSettings(null);
        text.setLineSpacing(0,1f);
        text.setAccessibilityHeading(true);
        return text;
    }

    static TextView lines(Ui u,CharSequence content,float size,int color,String face,int lines,int min){
        TextView text=u.text(content,sp(size),color,face);
        text.setMaxLines(lines);
        text.setEllipsize(TextUtils.TruncateAt.END);
        if(size>min)text.setAutoSizeTextTypeUniformWithConfiguration(u.m(min),u.m(size),1,android.util.TypedValue.COMPLEX_UNIT_PX);
        return text;
    }

    static View arrow(Ui u,boolean back,String hint,Runnable action){
        ImageView arrow=u.iconButton(R.drawable.ic_chevron,hint,46,0,SECONDARY,action);
        if(back)arrow.setRotation(180);
        return arrow;
    }

    static View gap(Ui u,int width){
        View space=new Space(u.context);
        space.setLayoutParams(new LinearLayout.LayoutParams(u.m(width),1));
        return space;
    }
}
