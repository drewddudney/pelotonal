package app.homegym.bike;

import android.animation.ValueAnimator;
import android.graphics.*;
import android.text.TextPaint;
import android.text.TextUtils;
import android.view.MotionEvent;
import android.view.View;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * A saved ride as four charts on one time axis: power as bars in the rider's colour like on the riding page, cadence, resistance, and
 * heart rate in the colour of each zone with the zones' floors as its grid. What each came to over the ride stands large at its left.
 * Pauses and changes of activity go through all four.
 *
 * A finger on the charts moves one line through them and shows every reading there; the line stays until a touch beside the charts.
 * Where nothing was read for a while there's a gap, never a zero and never a line across. Shapes and words are made once per size, so
 * a moving finger only draws.
 */
final class RideChartView extends View {
    static int zoneColor(int zone){return zone>=1 && zone<=5?Ui.ZONES[zone-1]:TEXT;}

    private static final class Lane {
        final String name,unit,missing;final int channel,color;final float share;
        boolean present;float least,most,lo,hi,top,bottom;
        /** What the ride came to (NaN when unknown), as it stands at the left. */
        double average=Double.NaN,highest=Double.NaN;String mean="—",best="";float wide;
        /** Its grid: the values, how they read, and the zone that starts there (0 for none). */
        float[] grid={};String[] numbers={};int[] floors={};
        final Path line=new Path();Path[] zones;float[] bars;
        /** The reading under the finger. */
        int value=RideTrace.MISSING,zone;String now="",after="";
        Lane(String name,String unit,int channel,float share,int color,String missing){this.name=name;this.unit=unit;this.channel=channel;this.share=share;this.color=color;this.missing=missing;}
        String of(double v){return HistoryScreen.whole(v)+(unit.isEmpty()?"":" "+unit);}
        void grid(float... values){grid=values;numbers=new String[values.length];floors=new int[values.length];for(int i=0;i<values.length;i++)numbers[i]=HistoryScreen.whole(values[i]);}
    }
    /** A pause or a change of activity, with its words where there's room for them. */
    private static final class Mark {final float x;final boolean pause;String words;float at;Mark(float x,boolean pause,String words){this.x=x;this.pause=pause;this.words=words;}}

    private final RideTrace trace;private final int n;private final long spanMs;private final int zoneMax;
    private final Lane[] lanes;private final List<Mark> marks=new ArrayList<>();
    /** Mockup pixels on this screen. */
    private final float k;
    private final Paint stroke=new Paint(Paint.ANTI_ALIAS_FLAG),hair=new Paint(),dash=new Paint(Paint.ANTI_ALIAS_FLAG),solid=new Paint(Paint.ANTI_ALIAS_FLAG);
    /** {@code said}: what a mark says, a title with its hyphens as they are. The others have figures of one width. */
    private final TextPaint name,figure,unit,small,said,value,note;
    private float left,right,axis;private float[] ticks={};private String[] times={};
    private int scrub=-1;private String moment="";private float reveal=1f;private boolean revealed;

    RideChartView(Ui u,JSONObject ride,RideTrace trace){
        super(u.context);this.trace=trace;n=trace.count();k=u.m(1000)/1000f;
        spanMs=Math.max(RideTrace.STEP_MS,trace.durationMs>0?trace.durationMs:n*RideTrace.STEP_MS);zoneMax=trace.zoneMax;
        stroke.setStyle(Paint.Style.STROKE);stroke.setStrokeWidth(4*k);stroke.setStrokeJoin(Paint.Join.ROUND);stroke.setStrokeCap(Paint.Cap.ROUND);
        hair.setStrokeWidth(1);dash.setStyle(Paint.Style.STROKE);dash.setStrokeWidth(2*k);dash.setPathEffect(new DashPathEffect(new float[]{5*k,6*k},0));
        name=words(24,MEDIUM,TERTIARY);figure=words(46,NUMBER,TEXT);figure.setLetterSpacing(-.02f);unit=words(22,MEDIUM,TERTIARY);
        small=words(20,MEDIUM,TERTIARY);said=words(20,MEDIUM,TERTIARY);said.setFontFeatureSettings(null);value=words(32,SEMIBOLD,TEXT);note=words(26,MEDIUM,IDLE);note.setTextAlign(Paint.Align.CENTER);
        lanes=new Lane[]{
            new Lane("Power","W",RideTrace.POWER,1.45f,readable(riderColor(ride.optString("rider")),SURFACE),"No power readings on this ride"),
            new Lane("Cadence","rpm",RideTrace.CADENCE,.8f,SECONDARY,"No cadence readings on this ride"),
            new Lane("Resistance","",RideTrace.RESISTANCE,.8f,SECONDARY,"No resistance readings on this ride"),
            new Lane("Heart Rate","bpm",RideTrace.HEART,1.3f,TEXT,"No heart rate was heard on this ride")};
        for(Lane l:lanes){
            RideTrace.ChannelStats s=trace.stats(l.channel);l.present=s.count>0;if(!l.present)continue;
            l.least=s.min;l.most=l.channel==RideTrace.POWER && trace.has(RideTrace.POWER_MAX)?trace.max(RideTrace.POWER_MAX):s.max;l.average=s.average;l.highest=l.most;
        }
        // The ride's own totals count where it has them, as on every other page; the chart's points are rounded and can have gaps.
        boolean measured=HistoryScreen.measured(ride),beats=ride.optLong("heart_ms",0)>0;
        known(lanes[0],measured?HistoryScreen.watts(ride):0,ride.optDouble("max_watts",0));known(lanes[1],measured?ride.optDouble("average_cadence",0):0,0);
        known(lanes[3],beats?ride.optDouble("average_heart",0):0,beats?ride.optDouble("max_heart",0):0);
        scales();
        for(Lane l:lanes){
            if(Double.isFinite(l.average)){l.mean=HistoryScreen.whole(l.average);l.wide=figure.measureText(l.mean);}
            if(Double.isFinite(l.highest))l.best=HistoryScreen.whole(l.highest)+(l.channel==RideTrace.POWER?" best":" highest");
        }
        setContentDescription(summary());setFocusable(true);setClickable(true);
    }
    private TextPaint words(float px,String face,int color){
        TextPaint p=new TextPaint(Paint.ANTI_ALIAS_FLAG);p.setTypeface(Ui.face(face));p.setTextSize(px*k);p.setColor(color);p.setLetterSpacing(-.011f);p.setFontFeatureSettings("tnum");return p;
    }

    // ---------------------------------------------------------------- What each lane covers
    private static void known(Lane l,double average,double highest){if(average>0)l.average=average;if(highest>0)l.highest=highest;}
    private void scales(){
        Lane power=lanes[0],cadence=lanes[1],resistance=lanes[2],heart=lanes[3];
        if(power.present){power.hi=ceilTo((float)Math.max(100,Math.max(power.most,power.highest)),50);power.grid(0,power.hi/2,power.hi);}
        if(cadence.present){cadence.lo=Math.max(0,floorTo(cadence.least-10,20));cadence.hi=Math.max(cadence.lo+40,ceilTo(cadence.most+4,20));cadence.grid(cadence.lo,cadence.hi);}
        if(resistance.present){
            resistance.lo=Math.max(0,floorTo(resistance.least-4,10));resistance.hi=Math.min(100,Math.max(resistance.lo+20,ceilTo(resistance.most+4,10)));
            if(resistance.hi-resistance.lo<20)resistance.lo=resistance.hi-20;resistance.grid(resistance.lo,resistance.hi);
        }
        if(!heart.present)return;
        boolean zoned=Effort.validMax(zoneMax);float lo=heart.least-4,hi=heart.most+4;
        if(zoned){lo=Math.min(lo,Effort.zoneFloor(2,zoneMax)-6);hi=Math.max(hi,Effort.zoneFloor(5,zoneMax)+4);}
        heart.lo=Math.max(30,floorTo(lo,10));heart.hi=Math.min(230,ceilTo(hi,10));
        if(!zoned){heart.grid(heart.lo,(heart.lo+heart.hi)/2,heart.hi);return;}
        heart.grid(Effort.zoneFloor(2,zoneMax),Effort.zoneFloor(3,zoneMax),Effort.zoneFloor(4,zoneMax),Effort.zoneFloor(5,zoneMax));heart.floors=new int[]{2,3,4,5};
    }
    private static float ceilTo(float v,float step){return (float)Math.ceil(v/step)*step;}
    private static float floorTo(float v,float step){return (float)Math.floor(v/step)*step;}
    private String summary(){
        StringBuilder b=new StringBuilder("Ride charts over "+Ui.clock(spanMs)+". ");
        for(Lane l:lanes)b.append(l.name).append(": ").append(l.present?"average "+l.of(l.average)+", highest "+l.of(l.highest):"no readings").append(". ");
        return b.toString().trim();
    }

    // ---------------------------------------------------------------- Geometry
    private float x(int i){return left+(float)Math.min(1,((i+.5)*RideTrace.STEP_MS)/spanMs)*(right-left);}
    private float xAt(long ms){return left+(float)Math.max(0,Math.min(1,ms/(double)spanMs))*(right-left);}
    private float y(Lane l,float v){float f=(v-l.lo)/Math.max(1e-3f,l.hi-l.lo);return l.bottom-Math.max(-.02f,Math.min(1.02f,f))*(l.bottom-l.top);}
    private int point(float px){return (int)Math.max(0,Math.min(n-1,Math.floor((px-left)/Math.max(1,right-left)*spanMs/RideTrace.STEP_MS)));}
    /** The room over each lane holds its reading while a finger is on the charts. */
    private static final float ROOM=48,FIGURES=212,NUMBERS=84,FOOT=72;
    @Override protected void onSizeChanged(int w,int h,int ow,int oh){
        super.onSizeChanged(w,h,ow,oh);left=FIGURES*k;right=w-NUMBERS*k;
        float all=0;for(Lane l:lanes)all+=l.share;
        float plots=Math.max(lanes.length*60*k,h-FOOT*k-lanes.length*ROOM*k),y=0;
        for(Lane l:lanes){l.top=y+ROOM*k;l.bottom=l.top+plots*l.share/all;y=l.bottom;if(l.channel==RideTrace.POWER)bars(l);else line(l);}
        axis=y;ticks();marks();
    }
    private static final long[] STEPS={60000,120000,300000,600000,900000,1200000,1800000,3600000,7200000,14400000};
    /** The start, a handful of round times, and the end. */
    private void ticks(){
        long every=STEPS[STEPS.length-1];for(long s:STEPS)if(spanMs/s<=6){every=s;break;}
        List<Long> at=new ArrayList<>();for(long t=0;t<=spanMs;t+=every)if(t==0 || xAt(t)<=right-84*k)at.add(t);
        ticks=new float[at.size()+1];times=new String[ticks.length];at.add(spanMs);
        for(int i=0;i<ticks.length;i++){times[i]=Ui.clock(at.get(i));float wide=small.measureText(times[i]);ticks[i]=Math.max(left,Math.min(right-wide,xAt(at.get(i))-wide/2));}
    }
    /** Each bar is the average of its stretch of the ride; NaN where nothing was read. */
    private void bars(Lane l){
        int count=Math.max(1,Math.min(n,(int)((right-left)/(9*k))));l.bars=new float[count];
        for(int b=0;b<count;b++)l.bars[b]=average(l,(int)((long)b*n/count),(int)((b+1L)*n/count));
    }
    /** A line through the averages of a few pixels each: a long ride has more readings than the screen has room for. */
    private void line(Lane l){
        l.line.reset();l.zones=null;if(!l.present)return;
        if(l.floors.length>0 && l.floors[0]>0){l.zones=new Path[5];for(int z=0;z<5;z++)l.zones[z]=new Path();}
        int few=Math.max(1,Math.round(3*k*n/Math.max(1,right-left))),run=0;float before=0,lastX=0,lastY=0;
        for(int i=0;i<n+few;i+=few){
            float v=average(l,i,Math.min(n,i+few));
            if(Float.isNaN(v)){
                // One alone between two gaps is a point.
                if(run==1)(l.zones!=null?l.zones[Math.max(1,Effort.zone(before,zoneMax))-1]:l.line).addCircle(lastX,lastY,k,Path.Direction.CW);
                run=0;continue;
            }
            float px=(x(i)+x(Math.min(n,i+few)-1))/2,py=y(l,v);
            if(run>0){
                Path p=l.zones!=null?l.zones[Math.max(1,Effort.zone((v+before)/2,zoneMax))-1]:l.line;
                if(l.zones!=null)p.moveTo(lastX,lastY);p.lineTo(px,py);
            }else if(l.zones==null)l.line.moveTo(px,py);
            run++;before=v;lastX=px;lastY=py;
        }
    }
    private float average(Lane l,int from,int to){
        long sum=0;int heard=0;for(int i=from;i<to;i++){int v=trace.value(l.channel,i);if(v!=RideTrace.MISSING){sum+=v;heard++;}}
        return heard==0?Float.NaN:sum/(float)heard;
    }
    /** A pause ends its words at its line, a new activity starts them there, so both can happen at once. Words without room stay out. */
    private void marks(){
        marks.clear();float gap=10*k,free=0;
        for(RideTrace.Mark m:trace.marks)if(m.pause() || m.segment() && m.t>0)
            marks.add(new Mark(xAt(m.t*1000L),m.pause(),m.pause()?"Paused"+(m.d>0?" "+Ui.clock(m.d*1000L):""):m.title==null?"":Ui.cleanTitle(RideText.title(m.title))));
        marks.sort((a,b)->a.x!=b.x?Float.compare(a.x,b.x):Boolean.compare(b.pause,a.pause));
        for(int i=0;i<marks.size();i++){
            Mark m=marks.get(i),next=i+1<marks.size()?marks.get(i+1):null;float wide=said.measureText(m.words),end=next==null?getWidth():next.x-gap;
            if(m.pause && m.x-gap-wide>=free)m.at=m.x-gap-wide;
            else{
                m.at=m.x+gap;if(next!=null && next.pause && !m.pause)end-=said.measureText(next.words)+gap;
                if(end-m.at<Math.min(wide,90*k))m.words="";else m.words=TextUtils.ellipsize(m.words,said,end-m.at,TextUtils.TruncateAt.END).toString();
            }
            if(!m.words.isEmpty())free=m.at+said.measureText(m.words)+gap;
        }
    }

    // ---------------------------------------------------------------- Drawing
    @Override protected void onAttachedToWindow(){
        super.onAttachedToWindow();
        if(revealed || !Ui.motion())return;revealed=true;
        ValueAnimator a=ValueAnimator.ofFloat(0f,1f);a.setDuration(700);a.setStartDelay(120);a.setInterpolator(Ui.EASE);
        a.addUpdateListener(v->{reveal=(float)v.getAnimatedValue();invalidate();});reveal=0f;a.start();
    }
    @Override protected void onDraw(Canvas c){
        if(right<=left)return;
        for(int i=0;i<lanes.length;i++)drawLane(c,lanes[i]);
        for(int i=0;i<marks.size();i++){
            Mark m=marks.get(i);if(m.pause){dash.setColor(IDLE);c.drawLine(m.x,lanes[0].top,m.x,axis,dash);}else{hair.setColor(IDLE);c.drawLine(m.x,lanes[0].top,m.x,axis,hair);}
            c.drawText(m.words,m.at,axis+64*k,said);
        }
        drawAxis(c);if(scrub>=0)drawScrub(c);
    }
    private void drawLane(Canvas c,Lane l){
        // What the whole ride came to.
        c.drawText(l.name,0,l.top+14*k,name);figure.setColor(l.wide>0?TEXT:IDLE);c.drawText(l.mean,-2*k,l.top+64*k,figure);hair.setColor(LINE);
        if(l.wide>0)c.drawText(l.unit,l.wide+6*k,l.top+64*k,unit);c.drawText(l.best,0,l.top+97*k,unit);
        if(!l.present){c.drawLine(left,l.bottom,right,l.bottom,hair);c.drawText(l.missing,(left+right)/2,(l.top+l.bottom)/2+9*k,note);return;}
        for(int i=0;i<l.grid.length;i++){
            float y=y(l,l.grid[i]);c.drawLine(left,y,right,y,hair);c.drawText(l.numbers[i],right+14*k,y+7*k,small);
            if(l.floors[i]>0){small.setColor(zoneColor(l.floors[i]));c.drawText(ZONE[l.floors[i]],right+58*k,y+7*k,small);small.setColor(TERTIARY);}
        }
        int saved=c.save();c.clipRect(left-6*k,l.top-8*k,left+(right-left)*reveal+6*k,l.bottom+6*k);
        if(l.bars!=null){
            float step=(right-left)/l.bars.length,wide=step*.7f,corner=Math.min(4*k,wide/2);
            for(int b=0;b<l.bars.length;b++){
                boolean none=Float.isNaN(l.bars[b]);solid.setColor(none?RAISED:l.color);float x=left+b*step;
                c.drawRoundRect(x,none?l.bottom-6*k:Math.min(l.bottom-6*k,y(l,l.bars[b])),x+wide,l.bottom,corner,corner,solid);
            }
        }
        else if(l.zones!=null)for(int z=0;z<5;z++){stroke.setColor(zoneColor(z+1));c.drawPath(l.zones[z],stroke);}
        else{stroke.setColor(l.color);c.drawPath(l.line,stroke);}
        c.restoreToCount(saved);
        // The average and the best power, dashed; their numbers stand at the left.
        if(l.bars!=null){float mean=y(l,(float)l.average),best=y(l,(float)l.highest);dash.setColor(0x8cffffff);c.drawLine(left,mean,right,mean,dash);dash.setColor(THUMB);c.drawLine(left,best,right,best,dash);}
    }
    private static final String[] ZONE={"","Z1","Z2","Z3","Z4","Z5"};
    /** The times on the axis; the ones under the moment at the finger make room for it. */
    private void drawAxis(Canvas c){
        float wide=scrub<0?0:value.measureText(moment),from=scrub<0?0:beside(x(scrub),wide),room=12*k;
        for(int i=0;i<ticks.length;i++)if(scrub<0 || ticks[i]>from+wide+room || ticks[i]+small.measureText(times[i])<from-room)c.drawText(times[i],ticks[i],axis+32*k,small);
        if(scrub>=0){value.setColor(TEXT);c.drawText(moment,from,axis+36*k,value);}
    }
    private void drawScrub(Canvas c){
        float x=x(scrub);solid.setColor(TEXT);c.drawRect(x-k,lanes[0].top-4*k,x+k,axis+6*k,solid);
        for(int i=0;i<lanes.length;i++){
            Lane l=lanes[i];boolean none=l.value==RideTrace.MISSING;int color=l.zone>0?zoneColor(l.zone):l.color;
            float a=value.measureText(l.now),b=l.after.isEmpty()?0:unit.measureText(l.after)+6*k,from=beside(x,a+b),base=l.top-14*k;
            solid.setColor(BG);c.drawRect(from-10*k,l.top-46*k,from+a+b+10*k,l.top-6*k,solid);
            value.setColor(none?IDLE:TEXT);c.drawText(l.now,from,base,value);
            unit.setColor(l.zone>0?color:TERTIARY);c.drawText(l.after,from+a+6*k,base,unit);unit.setColor(TERTIARY);
            if(!none){float y=y(l,l.value);solid.setColor(BG);c.drawCircle(x,y,11*k,solid);solid.setColor(color);c.drawCircle(x,y,8*k,solid);}
        }
    }
    /** Where words around the line start, so they stay inside the charts. */
    private float beside(float x,float wide){return Math.max(left,Math.min(right-wide,x-wide/2));}

    // ---------------------------------------------------------------- The finger
    @Override public boolean onTouchEvent(MotionEvent e){
        if(n==0)return false;
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:
                if(e.getX()<left-40*k)return false; // beside the charts: the page lets the line go
                if(getParent()!=null)getParent().requestDisallowInterceptTouchEvent(true);
                scrubTo(point(e.getX()));return true;
            case MotionEvent.ACTION_MOVE:scrubTo(point(e.getX()));return true;
            case MotionEvent.ACTION_UP:performClick();return true;
            case MotionEvent.ACTION_CANCEL:return true;
        }
        return super.onTouchEvent(e);
    }
    @Override public boolean performClick(){return super.performClick();}
    /** Moves the line to this point (-1 lets it go), and says what's there for accessibility and checks. */
    void scrubTo(int i){
        i=Math.max(-1,Math.min(n-1,i));if(i==scrub)return;scrub=i;invalidate();
        if(i<0){setContentDescription(summary());return;}
        moment=Ui.clock(i*RideTrace.STEP_MS);StringBuilder b=new StringBuilder("At "+moment+":");
        for(Lane l:lanes){
            l.value=l.present?trace.value(l.channel,i):RideTrace.MISSING;boolean none=l.value==RideTrace.MISSING;l.zone=!none && l.channel==RideTrace.HEART?Effort.zone(l.value,zoneMax):0;
            l.now=none?"—":HistoryScreen.whole(l.value);l.after=none?"":l.unit+(l.zone>0?" · Zone "+l.zone:"");
            b.append(' ').append(l.name.toLowerCase(Locale.US)).append(' ').append(none?"missing":l.of(l.value)).append(',');
        }
        b.setLength(b.length()-1);setContentDescription(b.toString());
    }
}
