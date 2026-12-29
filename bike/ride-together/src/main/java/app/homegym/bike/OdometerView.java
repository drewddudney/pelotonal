package app.homegym.bike;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.view.View;
import static app.homegym.bike.Ui.*;

/**
 * A ride figure whose digits roll like an odometer's: when the miles tick over, only the digits that changed slide up and the
 * new ones come in under them (240 ms). Its digits are tabular, so it is exactly as wide as a figure of its length and nothing
 * beside it moves until the figure gains a digit (or never, given a {@code widest} figure to hold room for); it sits on the
 * same baseline as a TextView of its size. A whole mile turns the figure gold with one small pop, then it fades back
 * ({@link #celebrate}). It draws only while a digit is rolling or the gold is fading; a still figure costs nothing.
 */
final class OdometerView extends View {
    private static final long ROLL_MS=240,GOLD_MS=1500,FADE_MS=450;
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint.FontMetrics metrics=new Paint.FontMetrics();
    private final android.graphics.Rect digit=new android.graphics.Rect();
    private final float density;
    private final String widest;
    private String text="—",old;
    private int mask,color=TEXT;
    private float roll=1,tint;
    private ValueAnimator roller,fader;
    private final Runnable fade=()->{
        if(!motion() || !isShown()){tint=0;invalidate();return;}
        if(fader==null){fader=ValueAnimator.ofFloat(1f,0f);fader.setDuration(FADE_MS);fader.addUpdateListener(a->{tint=(float)a.getAnimatedValue();invalidate();});}
        fader.start();
    };

    /** @param sizeSp the figure's size in sp (as u.number takes it); @param widest a figure to always keep room for ("0.00"), or "". */
    OdometerView(Context context,float sizeSp,String widest){
        super(context);this.widest=widest;density=context.getResources().getDisplayMetrics().scaledDensity;
        paint.setTypeface(face(NUMBER));paint.setLetterSpacing(-.02f);paint.setFontFeatureSettings("tnum");paint.setColor(TEXT);size(sizeSp);
    }
    /** Changes the figure's size (the deck's slim line). */
    void size(float sizeSp){paint.setTextSize(sizeSp*density);paint.getFontMetrics(metrics);paint.getTextBounds("0",0,1,digit);requestLayout();invalidate();}
    /** Trimmed to its digits exactly like {@link Ui#tight}, so that it stands on one line with other figures. */
    android.widget.LinearLayout.LayoutParams tight(float padEm){
        android.widget.LinearLayout.LayoutParams p=wrap();float pad=paint.getTextSize()*padEm;
        p.topMargin=-Math.max(0,Math.round(-metrics.ascent+digit.top-pad));p.bottomMargin=-Math.max(0,Math.round(metrics.descent-digit.bottom-pad));return p;
    }
    /** White while there is a reading, dimmed for "—". */
    void color(int c){if(c==color)return;color=c;invalidate();}
    String text(){return text;}

    /** Shows {@code next}; digits that changed roll in when it is the same length as the last figure, otherwise it just changes. */
    void set(String next){
        if(next.equals(text))return;
        int changed=RideStats.rolled(text,next);
        if(roller!=null)roller.cancel();
        if(next.length()!=text.length())requestLayout();
        old=text;text=next;
        if(changed<=0 || !motion() || !isShown() || getWidth()==0){roll=1;mask=0;invalidate();return;}
        mask=changed;
        if(roller==null){roller=ValueAnimator.ofFloat(0f,1f);roller.setDuration(ROLL_MS);roller.setInterpolator(EASE);roller.addUpdateListener(a->{roll=(float)a.getAnimatedValue();invalidate();});}
        roll=0;roller.start();
    }
    /** A whole mile: gold, one small pop, then back to white. */
    void celebrate(){
        removeCallbacks(fade);if(fader!=null)fader.cancel();
        tint=1;invalidate();postDelayed(fade,GOLD_MS);
        if(!motion() || !isShown())return;
        setPivotX(getWidth());setPivotY(-metrics.ascent); // grows up and away from its unit
        animate().cancel();animate().scaleX(1.08f).scaleY(1.08f).setDuration(140).setInterpolator(EASE)
            .withEndAction(()->animate().scaleX(1f).scaleY(1f).setDuration(420).setInterpolator(EASE).start()).start();
    }
    /** The characters are drawn one by one, so a figure is as wide as they are together: the font would set those beside the point closer. */
    private float wide(String s){float w=0;for(int i=0;i<s.length();i++)w+=paint.measureText(s,i,i+1);return w;}
    @Override protected void onMeasure(int w,int h){
        setMeasuredDimension((int)Math.ceil(Math.max(wide(widest),wide(text))),Math.round(-metrics.ascent)+Math.round(metrics.descent)); // as high as a TextView's line
    }
    @Override public int getBaseline(){return Math.round(-metrics.ascent);}
    @Override protected void onDetachedFromWindow(){
        super.onDetachedFromWindow();removeCallbacks(fade);if(roller!=null)roller.cancel();if(fader!=null)fader.cancel();
        animate().cancel();setScaleX(1);setScaleY(1);roll=1;tint=0;
    }
    @Override protected void onDraw(Canvas c){
        // A rolling digit travels its own height (plus a little air) inside a window just around the digits.
        float base=-metrics.ascent,pad=digit.height()*.12f,top=base-digit.height()-pad,bottom=base+pad,line=bottom-top,x=0;
        paint.setColor(tint<=0?color:tint>=1?GOLD:RideStats.blend(color,GOLD,tint));
        boolean rolling=roll<1 && mask!=0 && old!=null && old.length()==text.length();
        for(int i=0,n=text.length();i<n;i++){
            float w=paint.measureText(text,i,i+1);
            if(rolling && (mask&(1<<i))!=0){
                c.save();c.clipRect(x,top,x+Math.max(w,paint.measureText(old,i,i+1)),bottom);
                c.drawText(old,i,i+1,x,base-roll*line,paint);c.drawText(text,i,i+1,x,base+(1-roll)*line,paint);
                c.restore();
            }else c.drawText(text,i,i+1,x,base,paint);
            x+=w;
        }
    }
}
