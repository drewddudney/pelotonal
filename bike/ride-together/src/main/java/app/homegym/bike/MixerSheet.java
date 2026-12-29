package app.homegym.bike;

import android.animation.ValueAnimator;
import android.app.Activity;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.MixRules.Channel;
import static app.homegym.bike.Ui.*;

/**
 * The volume: Master, Music, Game, Video and Sounds under each other, each a wide track with a round white knob that carries its mark,
 * large enough to grab while pedalling. A change is heard at once, a tap on the knob mutes. Opened from the Control Center, the music
 * panel, the game, and Watch mode's and the class player's menus (which add their "Keep music playing" switch). The levels are the
 * Mixer's.
 */
final class MixerSheet {
    private MixerSheet(){}
    /** Where the levels live. */
    interface Store {float level(Channel c);boolean muted(Channel c);void set(Channel c,float level,boolean muted);}
    /** This visit's "Keep music playing" (Watch mode, the class player), shown under the levels when given. */
    interface Keep {boolean on();void toggle();}

    /** Ride Together's own process: the Mixer itself. */
    static Store local(Context c){
        Context app=c.getApplicationContext();
        return new Store(){
            public float level(Channel ch){return Mixer.level(app,ch);}
            public boolean muted(Channel ch){return Mixer.muted(app,ch);}
            public void set(Channel ch,float level,boolean muted){Mixer.set(app,ch,level,muted);}
        };
    }

    static Ui.Sheet show(Activity a,Ui u,Store store,Keep keep){
        Ui.Sheet s=u.panel(Gravity.CENTER,.95f).wide(1240);
        LinearLayout page=u.column();page.setPadding(u.m(56),u.m(48),u.m(56),u.m(keep==null?56:36));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        page.addView(u.sheetHead("Volume",null,u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->s.close(null))));
        Channel[] all=Channel.values();Slide[] slides=new Slide[all.length];
        for(int i=0;i<all.length;i++){
            boolean first=i==0;slides[i]=new Slide(u,store,all[i],mark(all[i]),first?36:30,true);
            page.addView(u.space(first?36:i==1?28:20));page.addView(slides[i],new LinearLayout.LayoutParams(-1,u.m(first?104:84)));
        }
        if(keep!=null){
            FrameLayout slot=new FrameLayout(a);LinearLayout row=u.listRow("Keep music playing",null,slot,null);
            Runnable paint=()->{slot.removeAllViews();slot.addView(u.toggle(keep.on()));row.setContentDescription("Keep music playing: "+(keep.on()?"on":"off"));};
            paint.run();u.tappable(row,12,()->{keep.toggle();paint.run();});
            page.addView(u.space(28));page.addView(u.divider());page.addView(u.space(8));page.addView(row,new LinearLayout.LayoutParams(-1,-2));
        }
        // The bike's own volume keys can move them while this is open.
        View key=s.panel;
        key.postDelayed(new Runnable(){public void run(){if(!s.dialog.isShowing())return;for(Slide x:slides)x.update();key.postDelayed(this,500);}},500);
        RideMenu.keepImmersive(a,s);return s.show();
    }
    private static int mark(Channel c){
        switch(c){case MUSIC:return R.drawable.ic_music;case GAME:return R.drawable.ic_games;case VIDEO:return R.drawable.ic_tv;case SOUNDS:return R.drawable.ic_bell;default:return R.drawable.ic_volume;}
    }

    /** One channel: its name (in the mixer), its bar and how loud it is. The music panel has the music's. */
    static final class Slide extends LinearLayout {
        private final Store store;private final Channel channel;private final Bar bar;private final View mute;private final TextView name,figure;
        /** {@code px}: how large its figure is, in mockup px. */
        Slide(Ui u,Store store,Channel channel,int icon,float px,boolean named){
            super(u.context);this.store=store;this.channel=channel;setGravity(Gravity.CENTER_VERTICAL);
            name=named?u.text(channel.label,sp(px-2),TEXT,SEMIBOLD):null;if(named)addView(name,new LayoutParams(u.m(172),-2));
            // The knob as a button of its own for a screen reader; a finger always belongs to the bar.
            mute=new View(u.context){@Override public boolean onTouchEvent(MotionEvent e){return false;}};
            mute.setOnClickListener(v->{store.set(channel,store.level(channel),!store.muted(channel));update();});
            FrameLayout place=new FrameLayout(u.context);bar=new Bar(u,icon,mute);bar.setContentDescription(channel.label+" volume");
            place.addView(bar,new FrameLayout.LayoutParams(-1,-1));place.addView(mute,new FrameLayout.LayoutParams(0,-1));addView(place,new LayoutParams(0,-1,1));
            figure=u.number("",sp(px));figure.setGravity(Gravity.END);figure.setSingleLine(true);addView(figure,new LayoutParams(u.m(named?128:102),-2));
            bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
                public void onProgressChanged(SeekBar b,int p,boolean user){if(user){store.set(channel,p/100f,false);bar.place();update();}} // moving it brings the sound back
                public void onStartTrackingTouch(SeekBar b){}
                public void onStopTrackingTouch(SeekBar b){update();}
            });
            update();
        }
        /** Cheap when nothing changed. */
        void update(){
            boolean off=store.muted(channel);int p=MixRules.percent(store.level(channel));
            if(!bar.held && bar.getProgress()!=p)bar.setProgress(p); // Master moves in the bike's own steps; under a finger the knob stays with it
            bar.lit(!off);MainActivity.setText(figure,off?"Off":p+"%");figure.setTextColor(off?TERTIARY:TEXT);if(name!=null)name.setTextColor(off?TERTIARY:TEXT);
            String says=(off?"Unmute ":"Mute ")+channel.label;if(!says.contentEquals(String.valueOf(mute.getContentDescription())))mute.setContentDescription(says);
        }
    }

    /** The trainer's slider: a 10 px track, filled in the colour of the person up to a 36 px white knob. For a thin line; a volume is a {@link Bar}. */
    static SeekBar slider(Ui u){
        SeekBar bar=new SeekBar(u.context);
        int h=u.m(10);float r=h/2f;
        GradientDrawable track=new GradientDrawable();track.setColor(RAISED);track.setCornerRadius(r);
        GradientDrawable fill=new GradientDrawable();fill.setColor(TEXT);fill.setCornerRadius(r);
        LayerDrawable layers=new LayerDrawable(new Drawable[]{track,new ClipDrawable(fill,Gravity.START,ClipDrawable.HORIZONTAL)});
        layers.setId(0,android.R.id.background);layers.setId(1,android.R.id.progress);
        bar.setProgressDrawable(layers);bar.setMinHeight(h);bar.setMaxHeight(h);
        GradientDrawable thumb=new GradientDrawable();thumb.setShape(GradientDrawable.OVAL);thumb.setColor(TEXT);int t=u.m(36);thumb.setSize(t,t);
        bar.setThumb(thumb);bar.setSplitTrack(false);bar.setThumbOffset(t/2);
        bar.setPadding(t/2,0,t/2,0);bar.setBackground(null);
        int lit=readable(u.accent(),RAISED);bar.setTag(R.id.slider_tint,lit);layers.getDrawable(1).setTint(lit);
        return bar;
    }
    /** In the person's colour while it's heard; quiet when muted. */
    static void tint(SeekBar bar,boolean on){
        Drawable d=bar.getProgressDrawable();Object lit=bar.getTag(R.id.slider_tint);
        if(d instanceof LayerDrawable){Drawable p=((LayerDrawable)d).findDrawableByLayerId(android.R.id.progress);if(p!=null)p.setTint(on?lit instanceof Integer?readable((Integer)lit,RAISED):TEXT:IDLE);}
        Drawable t=bar.getThumb();if(t!=null)t.setTint(on?TEXT:TERTIARY);
    }

    /**
     * A volume's track and knob, as high as its place. A finger moves the knob from where it takes hold, anywhere on the track, so nothing
     * jumps when a hand on a moving body grabs it; a short tap beside the knob sends it there, one on the knob is the {@link #knob}'s click.
     */
    private static final class Bar extends SeekBar {
        private final Ui u;private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final int slop;
        private final Drawable mark,off;private final View knob;
        private boolean on=true,held,onKnob;private int ground=SURFACE,from;private float grabbed;private ValueAnimator glide;private OnSeekBarChangeListener heard;
        Bar(Ui u,int icon,View knob){
            super(u.context);this.u=u;this.knob=knob;slop=ViewConfiguration.get(u.context).getScaledTouchSlop();mark=u.icon(icon,BG);off=u.icon(R.drawable.ic_volume_off,BG);
            setThumb(null);setProgressDrawable(null);setBackground(null);setPadding(0,0,0,0);setMax(100);
        }
        /** White while it counts; quiet when it's off. */
        void lit(boolean on){if(on!=this.on){this.on=on;invalidate();}}
        @Override protected void onAttachedToWindow(){super.onAttachedToWindow();ground=onSheet(this)?RAISED:SURFACE;}
        @Override public void setOnSeekBarChangeListener(OnSeekBarChangeListener l){super.setOnSeekBarChangeListener(l);heard=l;}
        @Override public void setProgress(int p){super.setProgress(p);place();}
        @Override protected void onMeasure(int w,int h){setMeasuredDimension(MeasureSpec.getSize(w),MeasureSpec.getSize(h));}
        @Override protected void onSizeChanged(int w,int h,int oldW,int oldH){
            super.onSizeChanged(w,h,oldW,oldH);knob.getLayoutParams().width=h;knob.post(knob::requestLayout);place();
            int half=Math.round(h*.2f);mark.setBounds(-half,-half,half,half);off.setBounds(-half,-half,half,half);
        }
        /** Where the knob's left side is. */
        private float at(){return (getWidth()-getHeight())*getProgress()/(float)Math.max(1,getMax());}
        private void place(){if(knob!=null)knob.setTranslationX(at());invalidate();} // null while SeekBar's own constructor runs
        @Override protected void onDraw(Canvas c){
            float h=getHeight(),r=h/2f,x=at();
            paint.setColor(ground);c.drawRoundRect(0,0,getWidth(),h,r,r,paint);
            if(on){paint.setColor(THUMB);c.drawRoundRect(0,0,x+h,h,r,r,paint);}
            paint.setColor(on?TEXT:IDLE);c.drawCircle(x+r,r,r-u.m(5),paint);
            c.save();c.translate(x+r,r);(on?mark:off).draw(c);c.restore();
        }
        @Override public boolean onTouchEvent(MotionEvent e){
            if(!isEnabled())return false;
            float x=e.getX(),way=getWidth()-getHeight();
            switch(e.getActionMasked()){
                case MotionEvent.ACTION_DOWN:
                    // A sheet or a side panel would take a slanted pull for the swipe that closes it.
                    getParent().requestDisallowInterceptTouchEvent(true);if(glide!=null)glide.cancel();
                    held=false;onKnob=x>=at() && x<=at()+getHeight();from=getProgress();grabbed=x;return true;
                case MotionEvent.ACTION_MOVE:{
                    if(!held){if(Math.abs(x-grabbed)<slop)return true;held=true;grabbed=x;if(heard!=null)heard.onStartTrackingTouch(this);}
                    int to=from+Math.round((x-grabbed)*getMax()/way),in=Math.max(0,Math.min(getMax(),to));
                    if(to!=in){from=in;grabbed=x;} // at an end: turning back counts at once
                    move(in);return true;
                }
                case MotionEvent.ACTION_UP:
                    // A hand that rested on the knob and let go changes nothing.
                    if(!held && e.getEventTime()-e.getDownTime()<400){if(onKnob)knob.performClick();else glide(Math.max(0,Math.min(getMax(),Math.round((x-getHeight()/2f)*getMax()/way))));}
                case MotionEvent.ACTION_CANCEL:
                    if(held){held=false;if(heard!=null)heard.onStopTrackingTouch(this);}return true;
                default:return true;
            }
        }
        private void move(int to){if(to==getProgress() && on)return;setProgress(to);if(heard!=null)heard.onProgressChanged(this,to,true);}
        private void glide(int to){
            if(!motion()){move(to);return;}
            glide=ValueAnimator.ofInt(getProgress(),to);glide.setDuration(180);glide.setInterpolator(EASE);glide.addUpdateListener(a->move((int)a.getAnimatedValue()));glide.start();
        }
    }
}
