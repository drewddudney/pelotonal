package app.homegym.bike;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;
import android.widget.TextView;
import static app.homegym.bike.Ui.*;

/** Recent five-second averages from the ride already being recorded. A gap means no reading. */
final class PowerStrip extends View {
    private final int[] watts=new int[(int)(300_000L/RideTrace.STEP_MS)];
    private final int color;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final TextView label;
    private final int dash;
    private int count,peak;
    private long lastSecond=-1;

    PowerStrip(MainActivity a,TextView label){
        super(a);
        this.label=label;
        color=riderColor(a.rider);
        dash=a.u.m(5);
    }

    void update(RideService service,long rideMs){
        if(service==null || lastSecond==rideMs/1000)return;
        lastSecond=rideMs/1000;
        int last=(int)Math.min(RideTrace.MAX_POINTS-1,rideMs/RideTrace.STEP_MS);
        count=Math.min(watts.length,last+1);
        peak=RideTrace.MISSING;
        for(int i=0;i<count;i++){
            watts[i]=service.powerAt(last-count+1+i);
            peak=Math.max(peak,watts[i]);
        }
        String window=rideMs>=300_000L?"Last 5 min":"This ride";
        MainActivity.setText(label,peak==RideTrace.MISSING?"Waiting for readings":window+"  ·  "+peak+" W high");
        setContentDescription(peak==RideTrace.MISSING?"No power readings":window+", highest five-second power "+peak+" watts");
        invalidate();
    }

    @Override protected void onDraw(Canvas canvas){
        super.onDraw(canvas);
        // Show at least a minute of time slots. Only a measured zero gets a coloured dash.
        int slots=Math.max(count,12);
        float step=getWidth()/(float)slots;
        float gap=Math.min(dash,step*.23f);
        for(int i=0;i<slots;i++){
            int value=i<count?watts[i]:RideTrace.MISSING;
            float height=dash;
            if(value>0)height=Math.max(dash,value*(float)getHeight()/peak);
            paint.setColor(value==RideTrace.MISSING?DARK_EDGE:color);
            canvas.drawRoundRect(i*step+gap/2,getHeight()-height,(i+1)*step-gap/2,getHeight(),gap,gap,paint);
        }
    }
}
