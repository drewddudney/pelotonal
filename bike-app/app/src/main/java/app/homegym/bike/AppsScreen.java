package app.homegym.bike;

import android.content.Context;
import android.content.Intent;
import android.view.*;
import android.widget.*;
import java.util.List;
import static app.homegym.bike.Ui.*;

/** Launcher icons and common bike actions. Storage and default app settings live under More. */
final class AppsScreen {
    private AppsScreen(){}
    private static final int COLUMNS=8;
    /** Icon size in design px. */
    private static final float ICON=88;

    static View build(MainActivity a){
        Ui u=a.u;
        LinearLayout page=u.column();
        page.setPadding(a.padL(),u.m(24),a.padR(),u.m(44));
        LinearLayout head=u.row();
        head.addView(Studio.headline(u,"Apps",47),Ui.weight(1));
        head.addView(Studio.action(u,"Bike settings",()->open(a,BikeHome.bikeSettings())));
        head.addView(u.iconButton(R.drawable.ic_more,"More bike settings",48,0,TEXT,()->more(a)));
        page.addView(head);
        page.addView(u.space(58));
        List<HomeRules.App> apps=BikeHome.apps(a);
        int columns=Math.min(COLUMNS,Math.max(4,a.getResources().getDisplayMetrics().widthPixels/u.m(220)));
        IconGrid grid=new IconGrid(a,columns,u.m(ICON),u.m(40));
        for(HomeRules.App app:apps)grid.addView(tile(a,app));
        LinearLayout launcher=u.column();launcher.setPadding(u.m(66),0,u.m(66),0);
        launcher.setClipToPadding(false);launcher.setClipChildren(false);
        launcher.addView(grid,new LinearLayout.LayoutParams(-1,-2));
        ScrollView scroll=new ScrollView(a);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.addView(launcher);
        page.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        u.enter(grid,40);
        return page;
    }

    private static void more(MainActivity a){
        Ui u=a.u;
        Ui.Sheet s=u.sheet("This bike",null);
        s.body.addView(u.space(22));
        s.body.addView(u.listRow("Storage",StorageSheet.bytes(StorageSheet.free(a))+" free",null,()->s.close(()->StorageSheet.show(a))));
        s.body.addView(u.listRow("Home app",BikeHome.isDefault(a)?a.getString(R.string.app_name):BikeHome.defaultLabel(a),null,()->s.close(()->open(a,BikeHome.homeSettings(a)))));
        s.action("Done",Style.PRIMARY,null,true).show(520);
    }
    /** An app as a launcher shows it: its own icon, its name under it. */
    private static View tile(MainActivity a,HomeRules.App app){
        Ui u=a.u;LinearLayout t=u.column();t.setGravity(Gravity.CENTER_HORIZONTAL);t.setPadding(u.m(8),u.m(12),u.m(8),u.m(12));
        ImageView icon=new ImageView(a);icon.setImageDrawable(BikeHome.icon(a,app));icon.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        t.addView(icon,new LinearLayout.LayoutParams(u.m(ICON),u.m(ICON)));t.addView(u.space(14));
        TextView label=Studio.lines(u,app.label,20,SECONDARY,MEDIUM,2,16);label.setGravity(Gravity.CENTER_HORIZONTAL);t.addView(label,new LinearLayout.LayoutParams(-1,-2));
        t.setContentDescription("Open "+app.label);u.tappable(t,12,()->open(a,BikeHome.launch(app)));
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
        private int pitch(int width){return columns>1?(width-icon)/(columns-1):width;}
        @Override protected void onMeasure(int w,int h){
            int width=MeasureSpec.getSize(w),pitch=pitch(width),height=0,rowHeight=0;
            for(int i=0;i<getChildCount();i++){
                View v=getChildAt(i);v.measure(MeasureSpec.makeMeasureSpec(pitch,MeasureSpec.EXACTLY),MeasureSpec.makeMeasureSpec(0,MeasureSpec.UNSPECIFIED));
                rowHeight=Math.max(rowHeight,v.getMeasuredHeight());
                if(i%columns==columns-1 || i==getChildCount()-1){height+=rowHeight+(i<getChildCount()-1?rowGap:0);rowHeight=0;}
            }
            setMeasuredDimension(width,height);
        }
        @Override protected void onLayout(boolean changed,int l,int t,int r,int b){
            int pitch=pitch(r-l),y=0,rowHeight=0;
            for(int i=0;i<getChildCount();i++){
                View v=getChildAt(i);int col=i%columns,centre=icon/2+col*pitch,left=centre-v.getMeasuredWidth()/2;
                v.layout(left,y,left+v.getMeasuredWidth(),y+v.getMeasuredHeight());rowHeight=Math.max(rowHeight,v.getMeasuredHeight());
                if(col==columns-1){y+=rowHeight+rowGap;rowHeight=0;}
            }
        }
    }
}
