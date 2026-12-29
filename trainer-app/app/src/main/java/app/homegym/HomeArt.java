package app.homegym;

import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.view.View;

/** Drawn locally, including for workouts with a cover picture or demonstration. */
final class HomeArt extends View {
    enum Kind { MUSCLES, LIST, STREAK, KIT }
    private static final Path flame=new Path();
    static {
        flame.moveTo(13,0);flame.cubicTo(27,4,40,17,39,31);flame.cubicTo(37,53,5,52,5,33);
        flame.cubicTo(5,24,12,21,11,15);flame.lineTo(17,19);flame.quadTo(20,9,13,0);
        flame.moveTo(20,26);flame.cubicTo(21,34,14,33,15,39);flame.cubicTo(22,52,38,37,20,26);
        flame.setFillType(Path.FillType.EVEN_ODD);
    }
    private final Kind kind;
    private final int accent;
    private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final int[] colors=new int[Muscles.GROUPS.length];
    private boolean lower,full;
    private Shader glow,fade;
    private static final class Kit {
        static final Shader GLOW=new RadialGradient(274,165,210,0xff161f30,0,Shader.TileMode.CLAMP);
        static final Shader PAD=new LinearGradient(0,0,0,91,new int[]{0xff626b7b,0xff3d4554,0xff323946,0xff474e5a},null,Shader.TileMode.CLAMP);
        static final Shader EDGE=new LinearGradient(0,0,283,0,new int[]{0xff171b23,0xff454953,0xff161921,0xff282f39,0xff11151a},null,Shader.TileMode.CLAMP);
        static final android.graphics.Matrix ANGLE=new android.graphics.Matrix();
        static final int[] GRIP={0xff21242e,0xff626973,0xff30343c,0xff10141c,0xff282d38};
        static final Shader METAL=new LinearGradient(0,-6,0,6,new int[]{0xff313846,0xffdfe4eb,0xff747b85,0xff282c34,0xff9da5b0},null,Shader.TileMode.CLAMP);
        static final Shader RUBBER=new LinearGradient(0,-7,0,7,GRIP,null,Shader.TileMode.CLAMP);
        static final Shader END=new LinearGradient(0,-9.5f,0,9.5f,GRIP,null,Shader.TileMode.CLAMP);
        static {ANGLE.setValues(new float[]{1,.78f,34,-.296f,.393f,121,0,0,1});}
    }

    HomeArt(MainActivity a,Kind kind){
        super(a);
        this.kind=kind;
        accent=a.accent();
        if(kind==Kind.KIT)glow=Kit.GLOW;
    }
    HomeArt(MainActivity a,int index) {
        this(a,Kind.MUSCLES);
        String area=Library.focusName(a.area(index));
        double[] load=new double[colors.length];
        double most=0;
        for(Model.Move move:a.PLANS[index].moves) {
            if(move.movementId.isEmpty())continue;
            double[] points=Muscles.of(a,move.movementId);
            if(points!=null)for(int g=0;g<load.length;g++) {
                load[g]+=points[g]*move.sets;
                most=Math.max(most,load[g]);
            }
        }
        boolean legs=false,torso=false;
        for(int g=0;g<load.length;g++) {
            boolean hit=most>0?load[g]>=most*.34:
                    "Full".equals(area) || "Lower".equals(area) && g>=8 ||
                    "Upper".equals(area) && g<6 || "Core".equals(area) && (g==6 || g==7);
            if(hit){if(g>=8)legs=true;else torso=true;}
            colors[g]=hit?Dashboard.blend(0xff344053,accent,most==0?1:(float)(.6+.4*load[g]/most)):0xff394352;
        }
        lower=legs && !torso;
        full=legs && torso;
        BodyArt.prepare();
        glow=new RadialGradient(318,221,270,Dashboard.blend(0xff000000,accent,.24f),0,Shader.TileMode.CLAMP);
        fade=new LinearGradient(0,0,0,440,new int[]{lower?0xff000000:0,0,0,0xff000000},
                new float[]{0,.17f,full || lower?.88f:.68f,1},Shader.TileMode.CLAMP);
    }
    @Override protected void onDraw(Canvas c) {
        switch(kind) {
            case MUSCLES:
                p.setShader(glow);
                c.drawRect(0,0,636,440,p);
                p.setShader(null);
                BodyArt.preview(c,p,full?.59f:lower?1.04f:1.17f,full?0:lower?-299:10,colors);
                p.setShader(fade);
                c.drawRect(0,0,636,440,p);
                p.setShader(null);
                break;
            case LIST:
                p.setColor(Look.LABEL);
                for(int y=42;y<80;y+=12){
                    c.drawCircle(37,y,3.3f,p);
                    c.drawRoundRect(46,y-2,74,y+2,2,2,p);
                }
                break;
            case STREAK:
                p.setColor(0xffffae55);c.drawPath(flame,p);
                break;
            case KIT: kit(c);break;
        }
    }
    private void line(Canvas c,float x,float y,float xx,float yy,int color,float stroke) {
        p.setColor(color);p.setStrokeWidth(stroke);c.drawLine(x,y,xx,yy,p);
    }
    private void tube(Canvas c,int x,int width,int h,boolean grip) {
        p.setShader(!grip?Kit.METAL:h==19?Kit.END:Kit.RUBBER);
        c.drawRoundRect(x,-h/2f,x+width,h/2f,4,4,p);p.setShader(null);
    }
    private void kit(Canvas c) {
        c.scale(1.08f,1.08f);
        p.setShader(glow);
        c.drawRect(0,0,546,351,p);p.setShader(null);
        p.setStrokeCap(Paint.Cap.ROUND);
        for(int d=0;d<=212;d+=212) {
            c.save();c.translate(107+d,126-d*.296f);
            line(c,-54,64,46,112,0xff353a46,13);line(c,-54,61,46,109,0xff747b8a,2);
            line(c,-51,66,-45,69,0xff1d2229,16);line(c,38,109,45,112,0xff1d2229,16);
            line(c,0,15,0,82,0xff292d38,20);line(c,9,14,9,82,0xff505664,6);
            c.restore();
        }
        c.save();
        c.concat(Kit.ANGLE);
        p.setShader(Kit.EDGE);
        c.save();
        for(int i=0;i<23;i++){c.translate(1.25f,1.6f);c.drawRoundRect(0,0,283,91,16,16,p);}
        c.restore();
        p.setShader(Kit.PAD);
        c.drawRoundRect(0,0,283,91,16,16,p);p.setShader(null);
        p.setStyle(Paint.Style.STROKE);p.setStrokeWidth(1.4f);p.setColor(0xff929cad);
        c.drawRoundRect(0,0,283,91,16,16,p);p.setStyle(Paint.Style.FILL);c.restore();
        line(c,108,169,157,155,accent,3);
        c.save();c.translate(74,304);c.rotate(-16.5f);
        tube(c,0,307,12,false);tube(c,35,77,14,true);tube(c,195,77,14,true);
        for(int x=0;x<=292;x+=292){tube(c,x,15,19,true);line(c,x+6,-8,x+6,8,accent,2);}
        c.restore();
        for(int i=0;i<2;i++){
            c.save();c.translate(410+39*i,177+72*i);c.rotate(-17);
            for(int sign=-1;sign<=1;sign+=2)line(c,0,-48,sign*35,0,0xff454d5b,9);
            p.setColor(0xff939ba8);c.drawCircle(0,-52,7,p);p.setColor(0xff121620);c.drawCircle(0,-52,5,p);
            tube(c,-37,74,14,true);
            for(int x=-34;x<=34;x+=68)line(c,x,-4,x,4,accent,2);
            c.restore();
        }
    }
}
