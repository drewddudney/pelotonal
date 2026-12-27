package app.homegym.bike;

import android.graphics.*;
import android.graphics.drawable.Drawable;
import java.util.Random;

/**
 * The app's background pictures, drawn in code: a sky, a sun or a moon, a few layers of hills, water, trees or buildings, and
 * a road running to the horizon. Each kind has its own colours. The shapes come from fixed seeds, so a scene looks the same
 * every time.
 */
final class Scenery extends Drawable {
    private static final class Palette {
        final int top,bottom,light,road;final int[] layers;
        Palette(int top,int bottom,int light,int road,int... layers){this.top=top;this.bottom=bottom;this.light=light;this.road=road;this.layers=layers;}
    }
    private static final class Layer {final Path path;final Paint paint;Layer(Path path,Paint paint){this.path=path;this.paint=paint;}}

    private final String kind;
    private final Palette p;
    private final Paint sky=new Paint(),glow=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final java.util.ArrayList<Layer> layers=new java.util.ArrayList<>();
    private float glowX,glowY,glowR;

    /** @param kind mountains, cities, coast, forest, night, or anything else for the open road on the home screen. */
    Scenery(String kind){
        this.kind=kind;
        switch(kind){
            case "mountains":p=new Palette(0xff16233f,0xffd98f6a,0xffffd9a8,0xff20242c,0xff5b6c92,0xff3d4d74,0xff263450,0xff151d2c);break;
            case "cities":p=new Palette(0xff1a2142,0xffe0815c,0xffffc48a,0xff1c1f27,0xff4c4b70,0xff33365a,0xff1c2038);break;
            case "coast":p=new Palette(0xff123a55,0xfff0b182,0xffffe1b0,0xff272a30,0xff3f7f93,0xff245a70,0xff173c4c);break;
            case "forest":p=new Palette(0xff17332f,0xffa9b98a,0xfff2edc4,0xff22261f,0xff4d7058,0xff2c4d3b,0xff162c22);break;
            case "night":p=new Palette(0xff070a18,0xff28264d,0xffe8ecff,0xff12141c,0xff232448,0xff161833,0xff0c0e1f);break;
            default:p=new Palette(0xff101b30,0xffe0785a,0xffffcf9a,0xff1a1d24,0xff57496a,0xff38334f,0xff1d1f33,0xff10131d);
        }
    }

    @Override protected void onBoundsChange(Rect b){
        layers.clear();
        float w=b.width(),h=b.height();if(w<=0 || h<=0)return;
        float horizon=h*.62f;
        sky.setShader(new LinearGradient(0,0,0,horizon,p.top,p.bottom,Shader.TileMode.CLAMP));
        glowX=w*.68f;glowY="night".equals(kind)?h*.24f:horizon-h*.10f;glowR=Math.max(w,h)*("night".equals(kind)?.16f:.34f);
        glow.setShader(new RadialGradient(glowX,glowY,glowR,new int[]{p.light,(p.light&0xffffff)|0x66000000,p.light&0xffffff},new float[]{0f,.16f,1f},Shader.TileMode.CLAMP));
        boolean city="cities".equals(kind) || "night".equals(kind);
        for(int i=0;i<p.layers.length;i++){
            float depth=i/(float)Math.max(1,p.layers.length-1),base=horizon+h*.03f*i;
            Random r=new Random(41+kind.hashCode()+i*977L);
            Path path=city?towers(r,w,h,base,h*(.34f-.12f*depth),w*(.045f+.02f*depth))
                :"forest".equals(kind) && i>0?trees(r,w,h,base+h*.04f*i,h*(.14f+.12f*depth),w*(.022f+.02f*depth))
                :"coast".equals(kind)?ridge(r,w,h,base+h*.02f*i,h*(.13f-.04f*depth),i==0?1.1f:.7f,i>0)
                :ridge(r,w,h,base+h*.03f*i,h*(.30f-.17f*depth),1.6f+depth,false);
            layers.add(new Layer(path,fill(p.layers[i])));
        }
        // The road: from the horizon toward the rider, with its centre line.
        float vx=w*.60f,vy=horizon+h*.05f;
        Path ground=new Path();ground.addRect(0,horizon+h*.16f,w,h,Path.Direction.CW);
        layers.add(new Layer(ground,fill(p.layers[p.layers.length-1])));
        Path road=new Path();road.moveTo(vx-w*.004f,vy);road.lineTo(vx+w*.004f,vy);
        road.quadTo(w*.63f,h*.80f,w*.94f,h);road.lineTo(w*.34f,h);road.quadTo(w*.57f,h*.80f,vx-w*.004f,vy);road.close();
        layers.add(new Layer(road,fill(p.road)));
        for(int i=0;i<6;i++){
            float a=i/6f,t0=a*a,t1=t0+.05f+.09f*a;
            float y0=vy+(h-vy)*t0,y1=vy+(h-vy)*Math.min(1,t1),x0=centre(w,vx,t0),x1=centre(w,vx,Math.min(1,t1));
            float s0=w*.0006f+w*.006f*t0,s1=w*.0006f+w*.006f*Math.min(1,t1);
            Path dash=new Path();dash.moveTo(x0-s0,y0);dash.lineTo(x0+s0,y0);dash.lineTo(x1+s1,y1);dash.lineTo(x1-s1,y1);dash.close();
            layers.add(new Layer(dash,fill((p.light&0xffffff)|0x8c000000)));
        }
    }
    /** The middle of the road at {@code t} (0 at the horizon, 1 at the bottom): the mean of its two edges' curves. */
    private static float centre(float w,float vx,float t){
        double q=Math.sqrt(t);float left=(float)((1-q)*(1-q)*vx+2*q*(1-q)*w*.57+q*q*w*.34),right=(float)((1-q)*(1-q)*vx+2*q*(1-q)*w*.63+q*q*w*.94);
        return (left+right)/2;
    }
    private static Paint fill(int color){Paint x=new Paint(Paint.ANTI_ALIAS_FLAG);x.setColor(color);return x;}

    /** A line of hills: a few waves added together. {@code flat} keeps the right side low, for the sea. */
    private static Path ridge(Random r,float w,float h,float base,float height,float roughness,boolean flat){
        double[] phase=new double[5];for(int i=0;i<phase.length;i++)phase[i]=r.nextDouble()*Math.PI*2;
        Path path=new Path();path.moveTo(0,h);
        for(int x=0;x<=120;x++){
            double t=x/120.0,v=0,size=1,sum=0;
            for(int i=0;i<phase.length;i++){v+=size*(1-Math.abs(Math.sin(t*Math.PI*(1.3+i*1.9)*roughness+phase[i])));sum+=size;size*=.52;}
            double y=v/sum;if(flat)y*=Math.max(0,1-t*1.35);
            path.lineTo((float)(w*t),(float)(base-height*y));
        }
        path.lineTo(w,h);path.close();return path;
    }
    private static Path towers(Random r,float w,float h,float base,float height,float width){
        Path path=new Path();float x=-width*r.nextFloat();
        while(x<w){
            float each=width*(.6f+r.nextFloat()*.9f),tall=height*(.25f+.75f*r.nextFloat()*r.nextFloat());
            path.addRect(x,base-tall,x+each,h,Path.Direction.CW);
            if(r.nextInt(4)==0)path.addRect(x+each*.45f,base-tall-height*.12f,x+each*.55f,base-tall,Path.Direction.CW);
            x+=each+width*.12f*r.nextFloat();
        }
        return path;
    }
    private static Path trees(Random r,float w,float h,float base,float height,float width){
        Path path=new Path();path.addRect(0,base,w,h,Path.Direction.CW);
        for(float x=-width;x<w+width;x+=width*(.7f+r.nextFloat()*.6f)){
            float tall=height*(.55f+.45f*r.nextFloat());
            path.moveTo(x,base-tall);path.lineTo(x+width*.75f,base+1);path.lineTo(x-width*.75f,base+1);path.close();
        }
        return path;
    }

    @Override public void draw(Canvas c){
        Rect b=getBounds();c.save();c.translate(b.left,b.top);c.clipRect(0,0,b.width(),b.height());
        c.drawRect(0,0,b.width(),b.height(),sky);
        c.drawCircle(glowX,glowY,glowR,glow);
        for(Layer l:layers)c.drawPath(l.path,l.paint);
        c.restore();
    }
    @Override public void setAlpha(int alpha){}
    @Override public void setColorFilter(ColorFilter filter){}
    @Override public int getOpacity(){return PixelFormat.OPAQUE;}
}
