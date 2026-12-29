package app.homegym.bike;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.*;
import android.view.View;
import static app.homegym.bike.Ui.*;

/**
 * The slim live gauge under a ride figure (RideDeck, a game's bar): a rounded bar filled to where the reading
 * sits on its scale, in the rider's colour, with a line as thick as itself under it for a target; or, for heart rate, five zone
 * segments lit up to the current one.
 *
 * It redraws only when what it shows moves by a pixel: small changes step, a jump eases over 180 ms, and a mile turning over
 * runs one short gold sweep ({@link #celebrate}). Nothing here runs between readings.
 */
final class StatMeter extends View {
    private static final long EASE_MS=180,SWEEP_MS=700,HOLD_MS=1500;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF r=new RectF();
    private final float bar,air;
    private float shown=-1,target=-1,bandLo=-1,bandHi=-1,sweep=-1;
    private int color=TEXT,bandColor,zone=-1;
    private boolean gold;
    private ValueAnimator ease,sweeper;
    private final Runnable settle=()->{gold=false;sweep=-1;float to=target;shown=0;target=-1;fill(to,color);invalidate();};

    /** @param barPx the bar's thickness; the view wants that plus room for the band's line under it. */
    StatMeter(Context context,float barPx){
        super(context);bar=Math.max(2,barPx);air=Math.max(2,Math.round(bar*.5f));
        setMinimumHeight((int)Math.ceil(bar+air+bar));
    }
    /** The view's own height: the bar, a gap and the band's line. */
    int thickness(){return getMinimumHeight();}

    /** Fills to {@code fraction} (0–1) in {@code color}; a negative fraction is no reading (an empty bar). */
    void fill(float fraction,int color){
        color=readable(color,RAISED); // a dark one couldn't be told from the empty bar
        float to=fraction<0?-1:Math.min(1,fraction);boolean recolor=color!=this.color;this.color=color;
        if(gold){target=to;return;} // the mile's sweep is showing; settle() picks this up
        int width=getWidth(); // before the first layout every reading counts
        if(width>0 && (to<0)==(target<0) && Math.abs(to-target)*width<.75f){if(recolor)invalidate();return;}
        boolean jump=shown>=0 && to>=0 && Math.abs(to-shown)>=.08f && isShown() && motion();
        target=to;
        if(ease!=null)ease.cancel();
        if(!jump){shown=to;invalidate();return;}
        if(ease==null){ease=new ValueAnimator();ease.setDuration(EASE_MS);ease.setInterpolator(EASE);ease.addUpdateListener(a->{shown=(float)a.getAnimatedValue();invalidate();});}
        ease.setFloatValues(shown,to);ease.start();
    }
    /** A target stretch (what a class asks for) as a line under the bar, both ends 0–1; a negative end hides it. */
    void band(float lo,float hi,int color){
        if(lo<0 || hi<lo){lo=hi=-1;}
        if(lo==bandLo && hi==bandHi && (lo<0 || color==bandColor))return;
        bandLo=lo;bandHi=hi;bandColor=color;invalidate();
    }
    /** Heart rate: five segments, lit up to {@code zone} (1–5; 0 with no reading or no max heart rate set). */
    void zone(int zone){zone=Math.max(0,zone);if(zone==this.zone)return;this.zone=zone;invalidate();}
    /** Makes this the heart-zone meter (five dark segments until a zone arrives). */
    StatMeter zones(){zone=0;return this;}
    /** A whole mile: the bar fills gold, a highlight runs along it once, and it holds before going back to the new mile. */
    void celebrate(){
        removeCallbacks(settle);gold=true;if(ease!=null)ease.cancel();
        if(sweeper!=null)sweeper.cancel();
        if(motion() && isShown()){
            if(sweeper==null){sweeper=ValueAnimator.ofFloat(0f,1f);sweeper.setDuration(SWEEP_MS);sweeper.setInterpolator(EASE);sweeper.addUpdateListener(a->{sweep=(float)a.getAnimatedValue();invalidate();});}
            sweeper.start();
        }else sweep=1;
        postDelayed(settle,HOLD_MS);invalidate();
    }
    @Override protected void onDetachedFromWindow(){
        super.onDetachedFromWindow();removeCallbacks(settle);if(ease!=null)ease.cancel();if(sweeper!=null)sweeper.cancel();
        if(gold){gold=false;sweep=-1;shown=target;}
    }
    @Override protected void onDraw(Canvas c){
        float w=getWidth(),round=bar/2;if(w<=0)return;
        if(zone>=0){ // heart zones
            float gap=Math.max(2,bar*.5f),each=(w-gap*4)/5;
            for(int i=0;i<5;i++){
                int lit=RideStats.zoneLit(zone,i+1),tone=RideStats.RAMP[i];
                paint.setColor(lit==2?tone:lit==1?alpha(tone,.5f):alpha(TEXT,.13f));
                float x=i*(each+gap);r.set(x,0,x+each,bar);c.drawRoundRect(r,round,round,paint);
            }
            return;
        }
        paint.setColor(alpha(TEXT,.13f));r.set(0,0,w,bar);c.drawRoundRect(r,round,round,paint);
        if(gold){
            paint.setColor(GOLD);c.drawRoundRect(r,round,round,paint);
            if(sweep>=0 && sweep<1){ // the highlight: a soft white stretch running left to right, fading as it arrives
                float span=w*.3f,x=-span+(w+span)*sweep;
                paint.setColor(alpha(0xffffff,.85f*(1-sweep)));r.set(Math.max(0,x),0,Math.min(w,x+span),bar);
                if(r.right>r.left)c.drawRoundRect(r,round,round,paint);
            }
            return;
        }
        if(shown>0){
            float end=Math.max(bar,w*shown);r.set(0,0,end,bar);paint.setColor(color);c.drawRoundRect(r,round,round,paint);
        }
        if(bandLo>=0){
            float[] at=RideStats.mark(bandLo,bandHi,w,bar*4);float top=bar+air;paint.setColor(bandColor);
            r.set(at[0],top,at[1],top+bar);c.drawRoundRect(r,round,round,paint);
        }
    }
}
