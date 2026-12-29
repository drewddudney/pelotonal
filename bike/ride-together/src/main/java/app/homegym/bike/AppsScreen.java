package app.homegym.bike;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.*;
import java.util.*;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import static app.homegym.bike.Ui.*;

/** The bike's own apps, large and all in one shape. Above them the things of the bike itself, as the Control Center has them: a phone as its keyboard where a build has that, updates, settings, and the bike with its storage. */
final class AppsScreen {
    private AppsScreen(){}
    private static final int COLUMNS=8;
    /** An icon's size and corners in mockup px. */
    private static final int ICON=128,CORNER=30;

    static View build(MainActivity a){
        Ui u=a.u;Studio.Page page=Studio.page(u,"Apps");LinearLayout body=u.column(),tools=u.row();
        Runnable keyboard=BuildFlags.EXTRAS.phoneKeyboard(a);
        ControlCenter.Tile phone=keyboard==null?null:ControlCenter.Tile.lying(u,R.drawable.ic_keyboard,"Phone Keyboard",112,keyboard),
            updates=ControlCenter.Tile.lying(u,R.drawable.rt_ic_refresh,"Updates",112,()->UpdateSheet.show(a)),
            settings=ControlCenter.Tile.lying(u,R.drawable.ic_gear,"Bike Settings",112,()->open(a,BikeHome.bikeSettings())),
            bike=ControlCenter.Tile.lying(u,0,"This Bike",164,()->more(a));
        if(phone!=null)phone.set("Type with your phone",false,false);
        settings.set("Wi-Fi, sound, display",false,false);
        UpdateLink.Ready ready=UpdateLink.ready(a);updates.set(UpdateLink.paired(a)?"From your Mac":"No Mac paired yet",false,false);if(ready!=null)updates.says(ready.name+" is ready",readable(u.accent(),SURFACE)); // the page's one coloured word
        ImageView drawing=new ImageView(a);drawing.setImageResource(R.drawable.gym_peloton_bike);u.at(bike,drawing,2,16,156,117);Ui.Meter used=u.at(bike,u.meter(),164,118,238,6);
        for(View tile:new View[]{phone,updates,settings,bike})if(tile!=null){if(tools.getChildCount()>0)tools.addView(u.space(24));tools.addView(tile,new LinearLayout.LayoutParams(0,-1,1));}
        u.shellLayer(tools);body.addView(tools,Ui.lp(-1,u.m(ControlCenter.Tile.LYING)));body.addView(u.space(40));
        IconGrid grid=new IconGrid(a,COLUMNS,u.m(ICON),u.m(36));body.addView(grid,Ui.lp(-1,-2));
        body.setClipChildren(false);page.scroll(body).setClipChildren(false); // a long name under the first or the last icon reaches into the margin
        show(a,grid);read(a,grid);
        Runnable free=()->{
            long left=StorageSheet.free(a);boolean low=StorageSheet.low(left);bike.says(StorageSheet.bytes(left)+" free",low?WARN:TERTIARY);
            used.set(1-left/(float)StorageSheet.total(a),low?WARN:SECONDARY);
        };free.run();
        page.postDelayed(new Runnable(){public void run(){if(page.isAttachedToWindow()){free.run();page.postDelayed(this,5000);}}},5000); // as true as the Control Center's while the page stands
        return page;
    }
    private static void more(MainActivity a){
        Ui u=a.u;
        Ui.Sheet s=u.sheet("This Bike",null);
        s.body.addView(u.space(22));
        s.body.addView(u.listRow("Storage",StorageSheet.bytes(StorageSheet.free(a))+" free",null,()->s.close(()->StorageSheet.show(a))));s.body.addView(u.divider());
        s.body.addView(u.listRow("Home App",BikeHome.isDefault(a)?"Pelotonal":BikeHome.defaultLabel(a),null,()->s.close(()->open(a,BikeHome.homeSettings(a)))));
        if(BuildFlags.QA){
            s.body.addView(u.listRow("QA browser engine",null,null,()->s.close(()->{
                if(GeckoHost.ready(a))a.startActivity(new android.content.Intent(a,GeckoCheckActivity.class));
                else a.notice(GeckoHost.MISSING);
            })));
            Runnable lesson=BuildFlags.EXTRAS.classPreview(a);if(lesson!=null)s.body.addView(u.listRow("QA class player",null,null,()->s.close(lesson)));
        }
        s.action("Done",Style.PRIMARY,null,true).show(520);
    }
    // ---------------------------------------------------------------- The apps
    private static final ExecutorService READER=Executors.newSingleThreadExecutor(r->{Thread t=new Thread(r,"Apps");t.setDaemon(true);return t;});
    private static final Handler MAIN=new Handler(Looper.getMainLooper());
    /** What the last visit read (main thread): the page stands with it at once, and only what is new since follows. */
    private static List<HomeRules.App> known=Collections.emptyList();
    private static final Map<String,Bitmap> ICONS=new HashMap<>();
    /** The package file each picture came from (the reader's thread): an app that has been updated is read again. */
    private static final Map<String,String> FROM=new HashMap<>();
    private static String key(HomeRules.App app){return app.pkg+"/"+app.cls;}

    /** The names, and the pictures already read; the others stand as grey squares, so that nothing moves when they come. */
    private static void show(MainActivity a,IconGrid grid){grid.removeAllViews();for(HomeRules.App app:known)grid.addView(tile(a,app));}
    /** Asking Android for every app's name and picture takes several frames, so it happens away from the main thread. */
    private static void read(MainActivity a,IconGrid grid){
        Context c=a.getApplicationContext();int size=a.u.m(ICON);
        READER.execute(()->{
            List<HomeRules.App> now=BikeHome.apps(c);
            MAIN.post(()->{if(!same(now,known)){known=now;show(a,grid);}});
            Map<String,Bitmap> fresh=new HashMap<>();
            for(HomeRules.App app:now){
                String key=key(app),from="";try{from=c.getPackageManager().getApplicationInfo(app.pkg,0).sourceDir;}catch(PackageManager.NameNotFoundException gone){/* its picture is Android's own */}
                if(!Objects.equals(from,FROM.put(key,from)))fresh.put(key,picture(BikeHome.icon(c,app),size));
            }
            if(!fresh.isEmpty())MAIN.post(()->{
                ICONS.putAll(fresh);
                for(Map.Entry<String,Bitmap> e:fresh.entrySet()){Ui.Picture icon=grid.findViewWithTag(e.getKey());if(icon!=null)icon.setImageBitmap(e.getValue());}
            });
        });
    }
    private static boolean same(List<HomeRules.App> x,List<HomeRules.App> y){
        if(x.size()!=y.size())return false;
        for(int i=0;i<x.size();i++)if(!key(x.get(i)).equals(key(y.get(i))) || !x.get(i).label.equals(y.get(i).label))return false;
        return true;
    }
    /** An app's picture as a whole square, which the page rounds: everything an adaptive icon has behind a launcher's mask. An older icon with a shape of its own stands on grey. */
    private static Bitmap picture(Drawable icon,int size){
        Bitmap b=Bitmap.createBitmap(size,size,Bitmap.Config.ARGB_8888);Canvas c=new Canvas(b);
        if(icon instanceof AdaptiveIconDrawable){
            AdaptiveIconDrawable two=(AdaptiveIconDrawable)icon;int over=Math.round(size*AdaptiveIconDrawable.getExtraInsetFraction());
            for(Drawable layer:new Drawable[]{two.getBackground(),two.getForeground()})if(layer!=null){layer.setBounds(-over,-over,size+over,size+over);layer.draw(c);}
            return b;
        }
        icon.setBounds(0,0,size,size);icon.draw(c);int end=size-1;
        if((b.getPixel(0,0)&b.getPixel(end,0)&b.getPixel(0,end)&b.getPixel(end,end))>>>24==255)return b;
        b.eraseColor(RAISED);int in=Math.round(size*.15f);icon.setBounds(in,in,size-in,size-in);icon.draw(c);return b;
    }
    /** An app: its picture and its name under it. */
    private static View tile(MainActivity a,HomeRules.App app){
        Ui u=a.u;LinearLayout t=u.column();t.setGravity(Gravity.CENTER_HORIZONTAL);t.setPadding(u.m(8),0,u.m(8),u.m(4));
        Ui.Picture icon=new Ui.Picture(a,u.m(CORNER));icon.setTag(key(app));Bitmap read=ICONS.get(key(app));if(read!=null)icon.setImageBitmap(read);
        t.addView(icon,new LinearLayout.LayoutParams(u.m(ICON),u.m(ICON)));t.addView(u.space(14));
        TextView label=Studio.lines(u,app.label,22,SECONDARY,MEDIUM,2,18);label.setGravity(Gravity.CENTER_HORIZONTAL);t.addView(label,new LinearLayout.LayoutParams(-1,-2));
        t.setContentDescription("Open "+app.label);u.tappable(t,24,()->open(a,BikeHome.launch(app)));
        return t;
    }
    private static void open(MainActivity a,Intent i){if(!BikeHome.open(a,i))a.notice("That isn’t available on this bike");}

    /**
     * A launcher grid: {@code columns} icons a row, each centred on its column, spaced so the first and last icons' outer edges sit
     * on the content's edges (names under the edge icons may reach a little past them, into the page margin).
     */
    private static final class IconGrid extends ViewGroup {
        private final int columns,icon,rowGap;
        IconGrid(Context c,int columns,int iconPx,int rowGapPx){super(c);this.columns=columns;icon=iconPx;rowGap=rowGapPx;setClipChildren(false);setClipToPadding(false);}
        private float pitch(int width){return columns>1?(width-icon)/(columns-1f):width;}
        @Override protected void onMeasure(int w,int h){
            int width=MeasureSpec.getSize(w),pitch=(int)pitch(width),height=0,rowHeight=0;
            for(int i=0;i<getChildCount();i++){
                View v=getChildAt(i);v.measure(MeasureSpec.makeMeasureSpec(pitch,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED));
                rowHeight=Math.max(rowHeight,v.getMeasuredHeight());
                if(i%columns==columns-1 || i==getChildCount()-1){height+=rowHeight+(i<getChildCount()-1?rowGap:0);rowHeight=0;}
            }
            setMeasuredDimension(width,height);
        }
        @Override protected void onLayout(boolean changed,int l,int t,int r,int b){
            float pitch=pitch(r-l);int y=0,rowHeight=0;
            for(int i=0;i<getChildCount();i++){
                View v=getChildAt(i);int col=i%columns,centre=Math.round(icon/2f+col*pitch),left=centre-v.getMeasuredWidth()/2;
                v.layout(left,y,left+v.getMeasuredWidth(),y+v.getMeasuredHeight());rowHeight=Math.max(rowHeight,v.getMeasuredHeight());
                if(col==columns-1){y+=rowHeight+rowGap;rowHeight=0;}
            }
        }
    }
}
