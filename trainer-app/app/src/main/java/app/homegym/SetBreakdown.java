package app.homegym;

import android.view.View;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.TextView;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

import static app.homegym.GymScreen.place;
import static app.homegym.Look.*;

/** The chart uses the summary's paired sets. Keep the original group and index for the detailed set page. */
final class SetBreakdown extends FrameLayout {
    interface Open {void set(JSONObject group,int index);}
    enum Metric {
        POWER("Peak power","W"),VOLUME("Volume","lb"),REPS("Reps","reps"),TIME("Time","");
        final String label,unit;
        Metric(String label,String unit){this.label=label;this.unit=unit;}
        String format(long value){
            return value<0?"—":this==TIME?LiftSummary.span(value):LiftSummary.number(value)+" "+(this==REPS && value==1?"rep":unit);
        }
    }
    static final class Point {
        final JSONObject group,set;
        final int index;
        final String start;
        Point(JSONObject group,int index){
            this.group=group;this.index=index;
            set=group.optJSONArray("sets").optJSONObject(index);
            start=set.optString("beginTime","");
        }
        long value(Metric metric){
            switch(metric){
                case REPS:return set.optInt("offMachineModifiedRepCount",0)>0?
                        set.optInt("offMachineModifiedRepCount"):set.optInt("repCount",-1);
                case TIME:return set.optLong("duration",-1);
                case POWER:double peak=set.optDouble("maxConPower",0);
                    return peak>0?LiftHistory.round(peak*LiftHistory.JOULE):-1;
                default:return set.optLong("volume",set.optLong("totalVolume",-1));
            }
        }
        String name(){return group.optString("movementName","Movement");}
        String label(){return "Set "+(index+1);}
        boolean opens(){return set.optJSONArray("associatedSetActivityIds")!=null;}
    }
    static List<Point> points(JSONObject summary){
        List<Point> out=new ArrayList<>();
        JSONArray groups=summary.optJSONArray("movementSets");
        boolean timed=true;
        for(int i=0;groups!=null && i<groups.length();i++){
            JSONObject group=groups.optJSONObject(i);
            JSONArray sets=group.optJSONArray("sets");
            for(int j=0;j<sets.length();j++){
                Point point=new Point(group,j);
                if(point.value(Metric.REPS)<=0 && point.value(Metric.TIME)<=0 && point.value(Metric.VOLUME)<=0
                        && point.value(Metric.POWER)<=0)continue;
                out.add(point);
                if(point.start.isEmpty())timed=false;
            }
        }
        if(timed)Collections.sort(out,(l,r)->l.start.compareTo(r.start));
        return out;
    }
    private final MainActivity a;
    private final List<Point> points;
    private final int color;
    private final Open open;
    private final List<Metric> metrics=new ArrayList<>();
    private final ArrayList<FrameLayout> bars=new ArrayList<>();
    private final ArrayList<TextView> labels=new ArrayList<>();
    private final FrameLayout selection;
    private Metric metric;
    private int selected=-1;
    static final int HEIGHT=520;
    SetBreakdown(MainActivity a,List<Point> points,int color,Open open){
        super(a);
        this.a=a;this.points=points;this.color=color;this.open=open;
        for(Metric kind:Metric.values()){
            if(kind==Metric.TIME && metrics.size()==3)break;
            for(Point p:points)if(p.value(kind)>0){metrics.add(kind);break;}
        }
        selection=new FrameLayout(a);
        show(0);
    }
    private void show(int mode){
        removeAllViews();bars.clear();labels.clear();
        metric=metrics.get(mode);
        String[] titles=new String[metrics.size()];
        for(int i=0;i<titles.length;i++)titles[i]=metrics.get(i).label;
        words(this,"Set by set",0,0,352,78,49,heavy(a),LABEL);
        if(titles.length>1) {
            int width=214*titles.length;
            segments(a,this,titles,mode,WIDE-width,3,width,72,i->{if(i!=mode)show(i);});
        } else right(this,titles[0],480,0,520,76,32,semi(a),SECOND);

        long max=0;
        int peak=0;
        for(int i=0;i<points.size();i++){
            long value=points.get(i).value(metric);
            if(value>max){max=value;peak=i;}
        }
        place(this,selection,0,92,WIDE,118);
        HorizontalScrollView sc=place(this,new HorizontalScrollView(a),0,232,WIDE,285);
        sc.setHorizontalScrollBarEnabled(false);
        sc.setOverScrollMode(OVER_SCROLL_NEVER);
        int step=Math.max(74,WIDE/points.size()),width=step*points.size();
        FrameLayout plot=new FrameLayout(a);
        sc.addView(plot,width,285);
        for(int k=0;k<=2;k++)line(plot,0,12+106*k,width);
        int barWidth=Math.min(94,step*2/3);
        for(int i=0;i<points.size();i++){
            Point point=points.get(i);
            long v=point.value(metric);
            int h=v>0?Math.max(7,Math.round(212f*v/max)):4;
            FrameLayout cell=box(plot,step*i,0,step,285,0,0);
            box(cell,(step-barWidth)/2,224-h,barWidth,h,v>0?Dashboard.blend(GROUND,color,.46f):RAISED,Math.min(h/2,12));
            bars.add(cell);
            labels.add(middle(cell,Integer.toString(i+1),0,233,step,44,25,semi(a),SECOND));
            int at=i;
            tap(a,cell,point.name()+", "+point.label()+", "+metric.label+" "+(v<0?"unavailable":metric.format(v)),16,()->select(at));
        }
        int start=selected<0 || points.get(selected).value(metric)<0?peak:selected;
        selected=-1;
        select(start);
        if(width>WIDE)sc.post(()->sc.scrollTo(step*start+step/2-WIDE/2,0));
    }
    private void highlight(int at,boolean on){
        FrameLayout cell=bars.get(at);
        cell.setSelected(on);
        View b=cell.getChildAt(0);
        int h=b.getLayoutParams().height;
        b.setBackground(shape(on?color:h==4?RAISED:Dashboard.blend(GROUND,color,.46f),Math.min(h/2,12)));
        labels.get(at).setTextColor(on?color:SECOND);
    }
    private void select(int at){
        if(at==selected)return;
        if(selected>=0)highlight(selected,false);
        selected=at;
        highlight(at,true);
        Point point=points.get(at);
        selection.removeAllViews();
        String value=metric.format(point.value(metric));
        int end=point.opens()?940:WIDE;
        TextView n=right(selection,value,end-340,0,340,112,54,heavy(a),color);
        fit(n,335,54,.65f);
        int room=end-wide(n)-35;
        fit(words(selection,point.name(),0,0,room,62,39,title(a),LABEL),room,39,.73f);
        String details="Set "+(at+1)+" of "+points.size();
        if(metric!=Metric.TIME || point.value(Metric.REPS)>0)
            details=dots(details,LiftSummary.lb(LiftSummary.cell(point.group,point.set)));
        if(metric!=Metric.REPS)details=dots(details,LiftSummary.reps(point.group,point.set));
        words(selection,details,0,62,room,47,29,medium(a),SECOND);
        if(point.opens()){
            place(selection,new Art(a,Mark.NEXT,SECOND),953,30,46,54);
            tap(a,selection,"Open "+point.name()+", "+details+", "+value,18,()->open.set(point.group,point.index));
        }else {
            selection.setOnClickListener(null);
            selection.setClickable(false);
            selection.setContentDescription(point.name()+", "+details+", "+value);
        }
    }
}
