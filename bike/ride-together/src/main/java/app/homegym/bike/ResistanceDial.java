package app.homegym.bike;

import android.graphics.*;
import android.view.View;
import static app.homegym.bike.Ui.*;

/**
 * The bike's own sign: its resistance as the scale around a knob, lit from easy blue to hard red as far as the knob is turned, a
 * white mark where it stands and the number in the middle. What lies above the rider's own limit is nearly dark. When Auto has the
 * resistance the dial glows in the rider's colour and shows outside the scale where Auto is heading: a point, or the stretch a
 * class or a track asks for.
 *
 * One drawing for every size: large on the riding page, small in the deck under a show, a class or a scenic ride, and over a game
 * ({@link #over}), where the boost prompt fills a ring around it. It draws again only when something it shows has changed.
 */
final class ResistanceDial extends View {
    private static final int OFF=0xff363639, BEYOND=0xff202022;
    private final Ui u;
    private final Paint line=new Paint(Paint.ANTI_ALIAS_FLAG),words=new Paint(Paint.ANTI_ALIAS_FLAG),paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF oval=new RectF();private final Rect digit=new Rect();
    private int reading=-1,lo=-1,hi=-1,goal=-1,limit=100,mine=TEXT,stretch,ring;private float progress;
    private AutoWords.Who who=AutoWords.Who.MANUAL;private String foot="";private int footColor=TERTIARY,footFill;
    private boolean over;private Bitmap glow;private int glowColor;

    ResistanceDial(Ui u){
        super(u.context);this.u=u;line.setStyle(Paint.Style.STROKE);line.setStrokeCap(Paint.Cap.ROUND);
        words.setTextAlign(Paint.Align.CENTER);words.setFontFeatureSettings("tnum");setContentDescription("Resistance");
    }
    /** Over a game's picture: on a dark disc of its own. */
    ResistanceDial over(){over=true;return this;}
    /** The word under the number, in the scale's opening (small sizes). */
    void foot(String word,int color){foot(word,color,0);}
    /** The same as a small button filled with {@code fill}, like the selected half of the switch: over a game the dial is the switch. */
    void foot(String word,int color,int fill){if(word.equals(foot) && color==footColor && fill==footFill)return;foot=word;footColor=color;footFill=fill;invalidate();}
    /** The boost prompt's ring: {@code value} 0–1 of the way round in {@code color}; color 0 hides it. */
    void boost(float value,int color){
        value=Math.max(0,Math.min(1,value));if(color==ring && (color==0 || Math.abs(value-progress)<.005f))return;
        ring=color;progress=value;invalidate();
    }
    /** {@code heading}: where Auto is going, as the screen knows it (what − and + have just chosen included). */
    void set(int now,AutoResistance p,int heading,int color){
        color=readable(color);boolean ranged=p!=null && !AutoWords.chosen(p);AutoWords.Who has=AutoWords.who(p);
        set(now,has,ranged?p.lo:-1,ranged?p.hi:-1,has==AutoWords.Who.AUTO?color:alpha(TEXT,.45f),heading,p==null?100:p.ceiling,color);
    }
    /** A stretch {@code from}–{@code to} asked for by a class or a track (-1 for none) in its own colour, whoever has the resistance. */
    void set(int now,AutoWords.Who has,int from,int to,int stretchColor,int heading,int most,int color){
        if(from<0 || to<from)from=to=-1;int at=has==AutoWords.Who.AUTO?heading:-1;
        if(now==reading && has==who && from==lo && to==hi && (from<0 || stretchColor==stretch) && at==goal && most==limit && color==mine)return;
        reading=now;who=has;lo=from;hi=to;stretch=stretchColor;goal=at;limit=most;mine=color;
        setContentDescription("Resistance "+(now<0?"unavailable":Integer.toString(now))+(from>=0?", target "+AutoWords.range(from,to):"")+(at>=0?", Auto "+at:""));
        invalidate();
    }
    @Override protected void onDraw(Canvas c){
        float s=Math.min(getWidth(),getHeight());if(s<=0)return;
        boolean big=s>=u.m(400);float x=getWidth()/2f,y=getHeight()/2f;
        // Large: room around the scale for the light. Small: only for Auto's mark (and the boost ring).
        float r=big?s*.368f:s*(over?.42f:.452f),d=r/228;
        if(big && who==AutoWords.Who.AUTO){
            if(glow==null || glowColor!=mine || glow.getWidth()!=getWidth())glow();
            c.drawBitmap(glow,0,0,paint);
        }
        if(over){paint.setColor(alpha(BG,.82f));c.drawCircle(x,y,s/2f-(ring==0?0:u.m(5)),paint);}
        if(ring!=0){
            float o=s/2f-u.m(3);oval.set(x-o,y-o,x+o,y+o);line.setStrokeWidth(u.m(5));
            line.setColor(RAISED);c.drawOval(oval,line);
            if(progress>0){line.setColor(ring);c.drawArc(oval,-90,Math.max(1,progress*360),false,line);}
        }
        // The scale: a line for every second point, or every fourth where there's less room.
        int step=big?2:4;float thick=big?9*d:13*d;line.setStrokeWidth(thick);
        for(int v=0;v<=100;v+=step){
            if(reading>=0 && Math.abs(v-reading)<(big?2:3) && v!=reading)continue; // the white mark stands clear of its neighbours
            boolean lit=reading>=0 && v<=reading;float in=big?(v%10==0?46*d:34*d):44*d;
            line.setColor(lit?RideStats.ramp(v/100f):v>limit?BEYOND:OFF);tick(c,x,y,v,r-in,r);
        }
        if(reading>=0){line.setStrokeWidth(big?14*d:22*d);line.setColor(TEXT);tick(c,x,y,reading,r-(big?58*d:54*d),r+(big?4*d:0));}
        // Where Auto is heading, or what a class or a track asks for (quiet while the rider has the knob).
        float o=r+(big?26*d:24*d);boolean auto=who==AutoWords.Who.AUTO;
        if(lo>=0 && hi>=lo){
            oval.set(x-o,y-o,x+o,y+o);line.setStrokeWidth(big?8*d:14*d);line.setColor(stretch);
            c.drawArc(oval,RideStats.gearAngle(lo),Math.max(2,RideStats.gearAngle(hi)-RideStats.gearAngle(lo)),false,line);
        }else if(auto && goal>=0){
            double a=Math.toRadians(RideStats.gearAngle(goal));paint.setColor(mine);
            c.drawCircle(x+o*(float)Math.cos(a),y+o*(float)Math.sin(a),big?10*d:17*d,paint);
        }
        // The number, and what it is.
        words.setTypeface(face(NUMBER));words.setLetterSpacing(-.03f);words.setTextSize(big?172*d:r*.80f);words.setColor(reading<0?IDLE:TEXT);
        if(reading<0)words.setTextSize(words.getTextSize()*.6f);else if(reading>=100)words.setTextSize(words.getTextSize()*.88f); // three digits stay clear of the scale
        words.getTextBounds("0",0,1,digit);float mid=y+digit.height()/2f+(big?10*d:0);c.drawText(reading<0?"—":Integer.toString(reading),x,reading<0?y+digit.height()*.36f:mid,words);
        words.setTypeface(face(big?MEDIUM:SEMIBOLD));words.setLetterSpacing(-.011f);
        if(big){words.setTextSize(u.m(27));words.setColor(SECONDARY);c.drawText("Resistance",x,y-88*d,words);}
        else if(!foot.isEmpty()){
            float size=Math.max(u.m(22),r*.25f),base=y+r*.985f; // as large as the words under the other figures
            words.setTextSize(size);
            if(footFill!=0){
                float half=words.measureText(foot)/2+size*.62f,tall=size*.86f,at=base-size*.36f;paint.setColor(footFill);
                oval.set(x-half,at-tall,x+half,at+tall);c.drawRoundRect(oval,tall,tall,paint);
            }
            words.setColor(footColor);c.drawText(foot,x,base,words);
        }
    }
    private void tick(Canvas c,float x,float y,int value,float from,float to){
        double a=Math.toRadians(RideStats.gearAngle(value));float cos=(float)Math.cos(a),sin=(float)Math.sin(a);
        c.drawLine(x+from*cos,y+from*sin,x+to*cos,y+to*sin,line);
    }
    /** The light around the dial, drawn once per colour: the bike would have to work it out again for every reading otherwise. */
    private void glow(){
        int w=getWidth(),h=getHeight();if(w<=0 || h<=0)return;
        if(glow==null || glow.getWidth()!=w || glow.getHeight()!=h)glow=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888);else glow.eraseColor(0);
        float x=w/2f,y=h/2f,r=Math.min(w,h)/2f;Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setShader(new RadialGradient(x,y,r,new int[]{0,alpha(mine,0),alpha(mine,.42f),alpha(mine,0)},new float[]{0,.62f,.76f,1},Shader.TileMode.CLAMP));
        new Canvas(glow).drawCircle(x,y,r,p);glowColor=mine;
    }
}
