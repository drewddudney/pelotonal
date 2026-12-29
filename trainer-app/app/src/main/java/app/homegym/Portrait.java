package app.homegym;

import android.annotation.SuppressLint;
import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Shader;
import android.view.View;
import android.widget.FrameLayout;

/** A person, the same on every page: the picture in a circle, else the exact colour with the first letters. A picture that arrives or
 *  changes while the page is open draws itself. */
@SuppressLint("ViewConstructor")
final class Portrait extends View implements People.Watcher {
    /** Only the drawing, for pages that paint themselves. One for each person: it keeps the last picture ready to draw. */
    static final class Disc {
        private static final float R=100;                  // the picture is laid out once, for this radius
        private final Paint picture=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.FILTER_BITMAP_FLAG),flat=new Paint(Paint.ANTI_ALIAS_FLAG);
        private Bitmap now;
        Disc(Context c) {
            flat.setTypeface(Look.title(c));
            flat.setTextAlign(Paint.Align.CENTER);
            flat.setLetterSpacing(-.018f);
        }
        void picture(Canvas c,Bitmap b,float x,float y,float r,int alpha) {
            if(b!=now) {
                Matrix fit=new Matrix();
                fit.setScale(2*R/b.getWidth(),2*R/b.getHeight());
                fit.postTranslate(-R,-R);
                BitmapShader round=new BitmapShader(b,Shader.TileMode.CLAMP,Shader.TileMode.CLAMP);
                round.setLocalMatrix(fit);
                picture.setShader(round);
                now=b;
            }
            picture.setAlpha(alpha);
            int level=c.save();
            c.translate(x,y);
            c.scale(r/R,r/R);
            c.drawCircle(0,0,R,picture);
            c.restoreToCount(level);
        }
        void letters(Canvas c,String letters,float x,float y,float r,int fill,int ink) {
            flat.setColor(fill);
            c.drawCircle(x,y,r,flat);
            float size=.84f*r;                             // 42 % of the disc
            flat.setColor(ink);
            flat.setTextSize(size);
            c.drawText(letters,x,y+.364f*size,flat);       // half the height of a capital
        }
    }

    private final int size;
    private final Disc disc;
    private final Paint line=new Paint(Paint.ANTI_ALIAS_FLAG);
    private String uid="",letters="";
    private int color,ring;
    private boolean away;
    private Bitmap now;

    private Portrait(Context c,int size) {
        super(c);
        this.size=size;
        disc=new Disc(c);
        line.setStyle(Paint.Style.STROKE);
        line.setStrokeWidth(3);
    }
    /** uid "" = somebody without a picture here: a guest, a friend from another home. */
    static Portrait place(FrameLayout p,String uid,String letters,int color,int x,int y,int size) {
        Portrait v=GymScreen.place(p,new Portrait(p.getContext(),size),x,y,size,size);
        v.show(uid,letters,color,false);
        return v;
    }
    /** away: not here at the moment. The picture is dim then, and the letters stand on grey. */
    void show(String uid,String letters,int color,boolean away) {
        if(!this.uid.equals(uid))now=null;
        this.uid=uid;this.letters=letters;this.color=color;this.away=away;
        people();
        invalidate();
    }
    /** Chosen: a line in this colour inside the edge. 0 = none. */
    Portrait ring(int color){ring=color;invalidate();return this;}

    /** What is on the page stays until something better is ready. */
    @Override public void people() {
        Bitmap b=People.picture(uid,size);
        if(b==now || People.coming(uid) && (b==null || now!=null && b.getWidth()<size))return;
        now=b;
        invalidate();
    }
    @Override protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        People.watch(this);
        people();
    }
    @Override protected void onDetachedFromWindow() {
        People.unwatch(this);
        super.onDetachedFromWindow();
    }
    @Override protected void onDraw(Canvas c) {
        float r=size/2f;
        if(now!=null)disc.picture(c,now,r,r,r,away?0x66:0xff);
        else disc.letters(c,letters,r,r,r,away?Look.RAISED:color,away?Look.SECOND:GymScreen.ink(color));
        if(ring!=0){line.setColor(ring);c.drawCircle(r,r,r-1.5f,line);}
    }
}
