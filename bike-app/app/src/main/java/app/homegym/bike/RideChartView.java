package app.homegym.bike;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.*;
import android.text.TextUtils;
import android.view.MotionEvent;
import android.view.View;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * A saved ride's stacked charts on one Canvas, sharing one time axis: output (with average and max lines), cadence,
 * resistance and heart rate (the line in each zone's colour, the zone floors as gridlines). Pauses and changes of activity are
 * marked across all four. A finger anywhere on the charts moves one scrub line through all of them and shows each value at
 * that moment. Missing readings are gaps, never zero and never joined across. Paths are built once per size, so scrubbing
 * only redraws.
 */
final class RideChartView extends View {
    interface ScrubListener {void scrubbed(int point);}

    private static final class Lane {
        final String label,unit,missing;final int channel;int color;
        boolean present;float lo,hi,top,bottom,headerTop;
        final Path line=new Path();Path[] zones;
        String stats="",shown="";float avgLine=Float.NaN,maxLine=Float.NaN;
        Lane(String label,String unit,int channel,int color,String missing){this.label=label;this.unit=unit;this.channel=channel;this.color=color;this.missing=missing;}
    }

    private final RideTrace trace;private final int n;private final long spanMs;private final int zoneMax;
    private final Lane[] lanes;
    private final float d;
    private final Paint stroke=new Paint(Paint.ANTI_ALIAS_FLAG),grid=new Paint(Paint.ANTI_ALIAS_FLAG),
        dash=new Paint(Paint.ANTI_ALIAS_FLAG),label=new Paint(Paint.ANTI_ALIAS_FLAG),small=new Paint(Paint.ANTI_ALIAS_FLAG),
        note=new Paint(Paint.ANTI_ALIAS_FLAG),value=new Paint(Paint.ANTI_ALIAS_FLAG),solid=new Paint(Paint.ANTI_ALIAS_FLAG);
    private float left,right,axisTop;
    private int scrub=-1;private float reveal=1f;private boolean revealed;
    private ScrubListener listener;

    /**
     * @param averageWatts the ride's measured average power (NaN to use the chart's points)
     * @param maxWatts     the ride's peak power reading (NaN to use the chart's points)
     */
    RideChartView(Context c,RideTrace trace,double averageWatts,double maxWatts){
        super(c);this.trace=trace;n=trace.count();d=c.getResources().getDisplayMetrics().density;
        spanMs=Math.max(RideTrace.STEP_MS,trace.durationMs>0?trace.durationMs:n*RideTrace.STEP_MS);zoneMax=trace.zoneMax;
        lanes=new Lane[]{
            new Lane("Output","W",RideTrace.POWER,TEXT,"No power readings on this ride"),
            new Lane("Cadence","rpm",RideTrace.CADENCE,SECONDARY,"No cadence readings on this ride"),
            new Lane("Resistance","",RideTrace.RESISTANCE,SECONDARY,"No resistance readings on this ride"),
            new Lane("Heart rate","bpm",RideTrace.HEART,TEXT,"No heart rate was heard on this ride")};
        configureOutput(lanes[0], averageWatts, maxWatts);
        configureCadence(lanes[1]);
        configureResistance(lanes[2]);
        configureHeart(lanes[3]);
        float sd=getResources().getDisplayMetrics().scaledDensity;
        stroke.setStyle(Paint.Style.STROKE);stroke.setStrokeWidth(2.2f*d);stroke.setStrokeJoin(Paint.Join.ROUND);stroke.setStrokeCap(Paint.Cap.ROUND);
        grid.setColor(LINE);grid.setStrokeWidth(1);
        dash.setStyle(Paint.Style.STROKE);dash.setStrokeWidth(Math.max(1,d));dash.setPathEffect(new DashPathEffect(new float[]{5*d,4*d},0));
        // The lane's name: an eyebrow (17 px SemiBold, letterspaced, tertiary).
        label.setTypeface(Ui.face(SEMIBOLD));label.setTextSize(Ui.sp(17)*sd);label.setLetterSpacing(3/17f);label.setColor(TERTIARY);
        // Its numbers beside it, and the axis labels: Barlow.
        note.setTypeface(Ui.face(MEDIUM));note.setTextSize(Ui.sp(20)*sd);note.setColor(SECONDARY);
        small.setTypeface(Ui.face(REGULAR));small.setTextSize(Ui.sp(17)*sd);small.setColor(TERTIARY);
        value.setTypeface(Ui.face(SEMIBOLD));value.setTextSize(Ui.sp(24)*sd);
        solid.setStyle(Paint.Style.FILL);
        setContentDescription(summary());setFocusable(true);setClickable(true);
    }
    void setScrubListener(ScrubListener l){listener=l;}
    /** The output line's colour (the rider's, by default white). */
    RideChartView accent(int color){lanes[0].color=color;invalidate();return this;}

    private static void describe(Lane lane, double average, double maximum) {
        lane.present = true;
        String unit = lane.unit.isEmpty() ? "" : " " + lane.unit;
        String avg = num(average) + unit;
        String max = num(maximum) + unit;
        lane.stats = "AVG " + avg + "   MAX " + max;
        lane.shown = "avg " + avg + "  ·  max " + max;
    }

    private void configureOutput(Lane lane, double averageWatts, double maxWatts) {
        RideTrace.ChannelStats power = trace.stats(lane.channel);
        int peak = trace.has(RideTrace.POWER_MAX) ? trace.max(RideTrace.POWER_MAX) : power.max;
        double average = Double.isFinite(averageWatts) && averageWatts > 0 ? averageWatts : power.average;
        double maximum = Double.isFinite(maxWatts) && maxWatts > 0 ? maxWatts
                : peak == RideTrace.MISSING ? Double.NaN : peak;
        double ceiling = Math.max(peak, Double.isFinite(maximum) ? maximum : 0);
        lane.lo = 0;
        lane.hi = ceilTo((float) Math.max(100, ceiling) * 1.08f, 50);
        if (power.count == 0) return;
        lane.avgLine = (float) average;
        lane.maxLine = (float) maximum;
        describe(lane, average, maximum);
    }

    private void configureCadence(Lane lane) {
        RideTrace.ChannelStats cadence = trace.stats(lane.channel);
        lane.lo = 0;
        lane.hi = Math.max(120, ceilTo(cadence.max + 10, 20));
        if (cadence.count > 0) describe(lane, cadence.average, cadence.max);
    }

    private void configureResistance(Lane lane) {
        RideTrace.ChannelStats resistance = trace.stats(lane.channel);
        if (resistance.count == 0) {
            lane.lo = 0;
            lane.hi = 100;
            return;
        }
        lane.lo = Math.max(0, floorTo(resistance.min - 8, 10));
        lane.hi = Math.min(100, ceilTo(resistance.max + 8, 10));
        if (lane.hi - lane.lo < 20) lane.hi = Math.min(100, lane.lo + 20);
        describe(lane, resistance.average, resistance.max);
    }

    private void configureHeart(Lane lane) {
        RideTrace.ChannelStats heart = trace.stats(lane.channel);
        if (heart.count == 0) {
            lane.lo = 60;
            lane.hi = 180;
            return;
        }
        float lo = heart.min - 8, hi = heart.max + 8;
        if (Effort.validMax(zoneMax)) {
            lo = Math.min(lo, Effort.zoneFloor(2, zoneMax) - 6);
            hi = Math.max(hi, Effort.zoneFloor(5, zoneMax) + 4);
        }
        lane.lo = Math.max(30, floorTo(lo, 10));
        lane.hi = Math.min(230, ceilTo(hi, 10));
        describe(lane, heart.average, heart.max);
    }

    private static float ceilTo(float v,float step){return (float)Math.ceil(v/step)*step;}
    private static float floorTo(float v,float step){return (float)Math.floor(v/step)*step;}
    private static String num(double v){return Double.isFinite(v)?String.format(Locale.US,"%.0f",v):"—";}
    private String summary(){
        StringBuilder b=new StringBuilder("Ride charts over "+Ui.clock(spanMs)+". ");
        for(Lane l:lanes)b.append(l.label).append(": ").append(l.present?l.stats.toLowerCase(Locale.US):"no readings").append(". ");
        return b.toString().trim();
    }

    // ---------------------------------------------------------------- Geometry
    private float x(int i){return left+(float)Math.min(1,((i+.5)*RideTrace.STEP_MS)/spanMs)*(right-left);}
    private float xAt(long ms){return left+(float)Math.max(0,Math.min(1,ms/(double)spanMs))*(right-left);}
    private float y(Lane l,float v){float f=(v-l.lo)/Math.max(1e-3f,l.hi-l.lo);return l.bottom-Math.max(-.02f,Math.min(1.02f,f))*(l.bottom-l.top);}
    private int point(float px){
        if(n==0)return -1;
        double ms=(px-left)/Math.max(1,right-left)*spanMs;
        return (int)Math.max(0,Math.min(n-1,Math.floor(ms/RideTrace.STEP_MS)));
    }
    @Override protected void onSizeChanged(int w,int h,int ow,int oh){
        super.onSizeChanged(w,h,ow,oh);
        left=40*d;right=w-2*d;
        float header=32*d,gap=18*d,axis=46*d;
        // Output and heart rate get more height than cadence and resistance; heart rate's zone floors need the room.
        float[] share={1f,.8f,.8f,1.4f};float sum=0;for(float f:share)sum+=f;
        float plots=Math.max(lanes.length*30*d,h-axis-lanes.length*header-(lanes.length-1)*gap);
        float top=0;
        for(int i=0;i<lanes.length;i++){Lane l=lanes[i];l.headerTop=top;l.top=top+header;l.bottom=l.top+plots*share[i]/sum;top=l.bottom+gap;}
        axisTop=lanes[lanes.length-1].bottom+8*d;
        for(Lane l:lanes)build(l);
    }
    private boolean zoned(Lane l){return l.channel==RideTrace.HEART && Effort.validMax(zoneMax);}
    private void build(Lane l){
        l.line.reset();l.zones=null;
        if(!l.present)return;
        boolean zoned=zoned(l);
        if(zoned){l.zones=new Path[5];for(int z=0;z<5;z++)l.zones[z]=new Path();}
        int run=0,prev=RideTrace.MISSING;float lastX=0,lastY=0;
        for(int i=0;i<=n;i++){
            int v=i<n?trace.value(l.channel,i):RideTrace.MISSING;
            if(v==RideTrace.MISSING){
                if(run==1){Path p=zoned?l.zones[Math.max(0,Effort.zone(prev,zoneMax)-1)]:l.line;p.addCircle(lastX,lastY,1.6f*d,Path.Direction.CW);}
                run=0;prev=RideTrace.MISSING;continue;
            }
            float px=x(i),py=y(l,v);
            if(run==0)l.line.moveTo(px,py);
            else{
                l.line.lineTo(px,py);
                if(zoned){int z=Math.max(1,Effort.zone((v+prev)/2.0,zoneMax));Path p=l.zones[z-1];p.moveTo(lastX,lastY);p.lineTo(px,py);}
            }
            run++;prev=v;lastX=px;lastY=py;
        }
    }

    // ---------------------------------------------------------------- Drawing
    @Override protected void onAttachedToWindow(){
        super.onAttachedToWindow();
        if(revealed || !Ui.motion())return;revealed=true;
        ValueAnimator a=ValueAnimator.ofFloat(0f,1f);a.setDuration(750);a.setStartDelay(120);a.setInterpolator(Ui.EASE);
        a.addUpdateListener(v->{reveal=(float)v.getAnimatedValue();invalidate();});reveal=0f;a.start();
    }
    @Override protected void onDraw(Canvas c){
        if(right<=left)return;
        for(Lane l:lanes)drawLane(c,l);
        drawMarks(c);drawAxis(c);
        if(scrub>=0)drawScrub(c);
    }
    private void drawLane(Canvas c,Lane l){
        float base=l.headerTop+20*d;
        // Header: the lane's name as an eyebrow, its numbers after it (or, scrubbing, the value at that moment on the right).
        label.setTextAlign(Paint.Align.LEFT);String name=l.label.toUpperCase(Locale.US);c.drawText(name,0,base,label);
        if(scrub<0){note.setTextAlign(Paint.Align.RIGHT);note.setColor(l.present?SECONDARY:IDLE);c.drawText(l.present?l.shown:"—",right,base,note);}
        small.setTextAlign(Paint.Align.RIGHT);small.setColor(TERTIARY);
        if(zoned(l) && l.present){
            // Heart rate: the zone floors are the gridlines, named on the right in their zone's colour.
            c.drawLine(left,l.bottom,right,l.bottom,grid);c.drawText(num(l.lo),left-8*d,l.bottom+5*d,small);
            for(int z=2;z<=5;z++){
                float f=Effort.zoneFloor(z,zoneMax);if(f<=l.lo || f>=l.hi)continue;
                float yy=y(l,f);c.drawLine(left,yy,right,yy,grid);
                small.setColor(TERTIARY);small.setTextAlign(Paint.Align.RIGHT);c.drawText(num(f),left-8*d,yy+5*d,small);
                small.setColor(HeartSheet.zoneColor(z));c.drawText("Z"+z,right,yy-5*d,small);
            }
            small.setColor(TERTIARY);
        }else{
            // Gridlines: bottom, middle and top, labelled at the left.
            for(int k=0;k<3;k++){
                float v=l.lo+(l.hi-l.lo)*k/2f,yy=y(l,v);
                c.drawLine(left,yy,right,yy,grid);
                c.drawText(num(v),left-8*d,yy+5*d,small);
            }
        }
        if(!l.present){
            small.setTextAlign(Paint.Align.CENTER);small.setColor(IDLE);
            c.drawText(l.missing,(left+right)/2,(l.top+l.bottom)/2+5*d,small);small.setTextAlign(Paint.Align.LEFT);small.setColor(TERTIARY);return;
        }
        // Output: dashed average and max lines, under the line itself.
        if(Float.isFinite(l.avgLine))refLine(c,l,l.avgLine);
        if(Float.isFinite(l.maxLine))refLine(c,l,l.maxLine);
        int saved=c.save();c.clipRect(left-4*d,l.top-6*d,left+(right-left)*reveal+4*d,l.bottom+2*d);
        if(l.zones!=null)for(int z=0;z<5;z++){stroke.setColor(HeartSheet.zoneColor(z+1));c.drawPath(l.zones[z],stroke);}
        else{stroke.setColor(l.color);c.drawPath(l.line,stroke);}
        c.restoreToCount(saved);
    }
    /** A dashed line at the average or the max (their numbers are in the lane's header). */
    private void refLine(Canvas c,Lane l,float v){float yy=y(l,v);dash.setColor(IDLE);c.drawLine(left,yy,right,yy,dash);}
    /** Pauses (dashed) and changes of activity (solid), through every chart, named along the time axis. */
    private void drawMarks(Canvas c){
        float top=lanes[0].top,bottom=lanes[lanes.length-1].bottom;
        for(RideTrace.Mark m:trace.marks){
            float xx=xAt(m.t*1000L);
            if(m.pause()){
                dash.setColor(IDLE);c.drawLine(xx,top,xx,bottom,dash);
                small.setColor(TERTIARY);small.setTextAlign(Paint.Align.CENTER);
                c.drawText("Paused"+(m.d>0?" "+Ui.clock(m.d*1000L):""),Math.max(left+40*d,Math.min(right-40*d,xx)),axisTop+28*d,small);
            }else if(m.segment() && m.t>0){
                grid.setColor(RULE);c.drawLine(xx,top,xx,bottom,grid);grid.setColor(LINE);
                small.setColor(TERTIARY);small.setTextAlign(Paint.Align.LEFT);
                String name=TextUtils.ellipsize(m.title==null?"":m.title,new android.text.TextPaint(small),160*d,TextUtils.TruncateAt.END).toString();
                c.drawText(name,Math.min(right-170*d,xx+4*d),axisTop+28*d,small);
            }
        }
        small.setColor(TERTIARY);
    }
    private void drawAxis(Canvas c){
        long[] steps={60000,120000,300000,600000,900000,1200000,1800000,3600000};
        long every=steps[steps.length-1];for(long s:steps)if(spanMs/s<=6){every=s;break;}
        small.setColor(TERTIARY);
        for(long t=0;t<=spanMs;t+=every){
            float xx=xAt(t);small.setTextAlign(t==0?Paint.Align.LEFT:Paint.Align.CENTER);
            if(xx>right-30*d && t>0)continue;
            c.drawText(Ui.clock(t),xx,axisTop+10*d,small);
        }
        small.setTextAlign(Paint.Align.RIGHT);c.drawText(Ui.clock(spanMs),right,axisTop+10*d,small);
    }
    private void drawScrub(Canvas c){
        float xx=x(scrub);
        solid.setColor(TEXT);c.drawRect(xx-.75f*d,lanes[0].top-4*d,xx+.75f*d,lanes[lanes.length-1].bottom,solid);
        for(Lane l:lanes){
            int v=l.present?trace.value(l.channel,scrub):RideTrace.MISSING;
            int zone=l.channel==RideTrace.HEART && v!=RideTrace.MISSING?Effort.zone(v,zoneMax):0;
            int color=zone>0?HeartSheet.zoneColor(zone):l.color;
            String text=v==RideTrace.MISSING?"—":v+(l.unit.isEmpty()?"":" "+l.unit);
            if(zone>0)text+="  ·  zone "+zone;
            value.setColor(v==RideTrace.MISSING?IDLE:TEXT);value.setTextAlign(Paint.Align.RIGHT);
            c.drawText(text,right,l.headerTop+21*d,value);
            if(v!=RideTrace.MISSING){
                float yy=y(l,v);solid.setColor(BG);c.drawCircle(xx,yy,6*d,solid);solid.setColor(color);c.drawCircle(xx,yy,4.2f*d,solid);
            }
        }
        // The moment, on the time axis, over the page's own colour (no pill).
        String at=Ui.clock(scrub*RideTrace.STEP_MS);
        value.setColor(TEXT);value.setTextAlign(Paint.Align.CENTER);
        float w=value.measureText(at)+20*d,cx=Math.max(left+w/2,Math.min(right-w/2,xx));
        solid.setColor(BG);c.drawRect(cx-w/2,axisTop-6*d,cx+w/2,axisTop+16*d,solid);
        c.drawText(at,cx,axisTop+11*d,value);
    }

    // ---------------------------------------------------------------- Scrubbing
    @Override public boolean onTouchEvent(MotionEvent e){
        if(n==0)return false;
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:
                if(getParent()!=null)getParent().requestDisallowInterceptTouchEvent(true);
                scrubTo(point(e.getX()));return true;
            case MotionEvent.ACTION_MOVE:scrubTo(point(e.getX()));return true;
            case MotionEvent.ACTION_UP:performClick();return true;
            case MotionEvent.ACTION_CANCEL:return true;
        }
        return super.onTouchEvent(e);
    }
    @Override public boolean performClick(){return super.performClick();}
    /** Moves the scrub line to this point (-1 hides it), and says what's there for accessibility and checks. */
    void scrubTo(int i){
        if(i==scrub)return;scrub=Math.max(-1,Math.min(n-1,i));
        if(scrub<0)setContentDescription(summary());
        else{
            StringBuilder b=new StringBuilder("At "+Ui.clock(scrub*RideTrace.STEP_MS)+":");
            for(Lane l:lanes){int v=l.present?trace.value(l.channel,scrub):RideTrace.MISSING;
                b.append(' ').append(l.label.toLowerCase(Locale.US)).append(' ').append(v==RideTrace.MISSING?"missing":v+(l.unit.isEmpty()?"":" "+l.unit)).append(',');}
            b.setLength(b.length()-1);setContentDescription(b.toString());
        }
        if(listener!=null)listener.scrubbed(scrub);
        invalidate();
    }
}
