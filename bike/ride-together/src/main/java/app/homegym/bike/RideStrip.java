package app.homegym.bike;

import android.graphics.*;
import android.view.View;
import java.util.function.IntUnaryOperator;
import static app.homegym.bike.Ui.*;

/**
 * The last five minutes of the ride being recorded, one value every five seconds ({@link StripRules}): power as bars with the ride's
 * average as a dashed line, heart rate as a line. The places are fixed, so nothing shifts until the first five minutes are full. A
 * gap means no reading.
 */
final class RideStrip extends View {
    private static final int SLOTS=StripRules.SLOTS;
    private final int[] values=new int[SLOTS];private final boolean bars;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG),dashes=new Paint(Paint.ANTI_ALIAS_FLAG);private final Path path=new Path();
    private final float corner,thick,end,least;
    private int count,color,low,high;private double average;private long second=-1;

    RideStrip(Ui u,boolean bars){
        super(u.context);this.bars=bars;corner=u.m(4);thick=u.m(4);end=u.m(8);least=u.m(6);
        dashes.setStyle(Paint.Style.STROKE);dashes.setStrokeWidth(u.m(2));dashes.setColor(0x8cffffff);dashes.setPathEffect(new DashPathEffect(new float[]{u.m(5),u.m(6)},0));
    }
    /** Reads the last five minutes again, once a second. Returns whether it did. */
    boolean update(long rideMs,int mine,double mean,IntUnaryOperator from){
        if(second==rideMs/1000 && mine==color)return false;second=rideMs/1000;color=mine;average=mean;
        count=StripRules.read(rideMs,from,values);low=Integer.MAX_VALUE;high=RideTrace.MISSING;
        for(int i=0;i<count;i++)if(values[i]!=RideTrace.MISSING){low=Math.min(low,values[i]);high=Math.max(high,values[i]);}
        boolean none=high==RideTrace.MISSING;
        setContentDescription(none?(bars?"No power readings":"No heart rate"):bars?"Power in the last five minutes, up to "+high+" watts":"Heart rate in the last five minutes, "+low+" to "+high);
        invalidate();return true;
    }
    @Override protected void onDraw(Canvas c){
        float w=getWidth(),h=getHeight(),step=w/SLOTS;
        if(bars){
            float top=Math.max(100,Math.max(high,(float)average)),gap=step*.3f;paint.setStyle(Paint.Style.FILL);
            for(int i=0;i<SLOTS;i++){
                int v=i<count?values[i]:RideTrace.MISSING;boolean none=v==RideTrace.MISSING;
                float tall=none?least:Math.max(least,h*v/top);paint.setColor(none?RAISED:color);
                c.drawRoundRect(i*step,h-tall,(i+1)*step-gap,h,Math.min(corner,tall/2),Math.min(corner,tall/2),paint);
            }
            if(average>0){float y=h-h*(float)average/top;path.rewind();path.moveTo(0,y);path.lineTo(w,y);c.drawPath(path,dashes);}
            return;
        }
        if(high==RideTrace.MISSING)return;
        // At least forty beats from bottom to top, so a steady heart looks steady.
        float middle=(low+high)/2f,half=Math.max(20,(high-low)/2f+4),room=h-2*end;
        path.rewind();boolean open=false;float x=0,y=0;
        for(int i=0;i<count;i++){
            if(values[i]==RideTrace.MISSING){open=false;continue;}
            x=(i+.5f)*step;y=end+room*(1-(values[i]-middle+half)/(2*half));if(!open)path.moveTo(x,y);path.lineTo(x,y);open=true; // one alone between two gaps is a dot
        }
        paint.setColor(color);paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(thick);paint.setStrokeCap(Paint.Cap.ROUND);paint.setStrokeJoin(Paint.Join.ROUND);c.drawPath(path,paint);
        if(open){paint.setStyle(Paint.Style.FILL);c.drawCircle(Math.min(x,w-end),y,end,paint);} // whole in the last place too
    }
}
