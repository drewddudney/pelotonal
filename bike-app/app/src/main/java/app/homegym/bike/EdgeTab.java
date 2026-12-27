package app.homegym.bike;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * One side panel: a full-height panel on SURFACE, 560 px wide, sliding in from the left or right edge over a dimmed
 * scrim. Its handle is a slim, quiet tab on that edge (32×128 px, SURFACE with a hairline, a small monochrome glyph); a tabless
 * panel (the race, opened from More or Home) has none. Tap the tab, or drag it inward and the panel follows the finger. Tapping
 * the scrim, swiping the panel back or Back closes it. 240 ms ease-out, instant when animations are off. It only shows things:
 * opening or closing never touches the ride.
 */
final class EdgeTab {
    /** Hears the drawer move (0 closed … 1 open) and settle fully open or fully closed. */
    interface Listener {void moved(EdgeTab tab,float progress);void opened(EdgeTab tab);void closed(EdgeTab tab);}
    // The tab is slim to stay out of the way; its touch target is wider and taller, so a moving rider still finds it.
    /** Mockup px: the tab, its (wider) touch target, the panel's width and its inner corners. */
    static final int TAB_W=32,TAB_H=128,TOUCH_W=72,TOUCH_H=160,PANEL_W=560,RADIUS=28;
    private static final long MOTION_MS=240;
    final boolean left;
    final View scrim;
    /** Holds the drawer's content. */
    final FrameLayout panel;
    /** The touch target that carries the visible tab; it rides on the panel's edge as it opens. */
    final FrameLayout handle;
    final FrameLayout tab;
    final ImageView icon;
    private final Ui u;
    private final Listener listener;
    private final int slop,travel;
    private float progress,startProgress,downX,downY;
    private boolean dragging,opened,shown=true,covered;private final boolean tabless;
    private VelocityTracker velocity;
    private ValueAnimator motion;

    EdgeTab(Ui u,FrameLayout layer,boolean left,String name,int iconRes,Listener listener){this(u,layer,left,name,iconRes,listener,false);}
    /** {@code tabless}: a panel with no handle on its edge, opened only from elsewhere ({@link #open}). */
    EdgeTab(Ui u,FrameLayout layer,boolean left,String name,int iconRes,Listener listener,boolean tabless){
        this.u=u;this.left=left;this.listener=listener;this.tabless=tabless;Context c=u.context;
        slop=ViewConfiguration.get(c).getScaledTouchSlop();travel=u.m(PANEL_W)+u.dp(16);
        int edge=left?Gravity.LEFT:Gravity.RIGHT;

        scrim=new View(c);scrim.setBackgroundColor(0x8c000000);scrim.setAlpha(0f);scrim.setVisibility(View.GONE);
        scrim.setContentDescription("Close "+name.toLowerCase(java.util.Locale.ROOT));scrim.setOnClickListener(v->close());
        scrim.setOnTouchListener((v,e)->track(v,e,false));
        layer.addView(scrim,new FrameLayout.LayoutParams(-1,-1));

        panel=new Panel(c);
        GradientDrawable bg=new GradientDrawable();bg.setColor(SURFACE);float r=u.m(RADIUS);
        bg.setCornerRadii(left?new float[]{0,0,r,r,r,r,0,0}:new float[]{r,r,0,0,0,0,r,r});panel.setBackground(bg);
        panel.setElevation(u.dp(16));panel.setClipToOutline(true);panel.setVisibility(View.INVISIBLE);
        // Full height, flat against its edge.
        layer.addView(panel,new FrameLayout.LayoutParams(u.m(PANEL_W),-1,edge));
        handle=new FrameLayout(c);handle.setContentDescription(name);handle.setClickable(true);handle.setFocusable(true);
        handle.setOnClickListener(v->{if(opened || progress>0)close();else if(live())open();});
        handle.setOnTouchListener((v,e)->track(v,e,!opened && progress==0));
        tab=new FrameLayout(c);tab.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        icon=new ImageView(c);icon.setImageDrawable(u.icon(iconRes,SECONDARY));icon.setScaleType(ImageView.ScaleType.FIT_CENTER);
        tab.addView(icon,new FrameLayout.LayoutParams(u.m(18),u.m(18),Gravity.CENTER));
        handle.addView(tab,new FrameLayout.LayoutParams(u.m(TAB_W),u.m(TAB_H),edge|Gravity.CENTER_VERTICAL));
        tint(SURFACE,RULE);
        layer.addView(handle,new FrameLayout.LayoutParams(u.m(TOUCH_W),u.m(TOUCH_H),edge|Gravity.CENTER_VERTICAL));
        if(tabless){shown=false;handle.setVisibility(View.GONE);}
        moveTo(0);
    }
    /** The tab: SURFACE with a hairline on its three free sides, 16 px corners on the inner side, flat against the edge. */
    void tint(int fill,int stroke){
        float r=u.m(16);GradientDrawable d=new GradientDrawable();d.setColor(fill);
        d.setCornerRadii(left?new float[]{0,0,r,r,r,r,0,0}:new float[]{r,r,0,0,0,0,r,r});
        if(stroke!=0)d.setStroke(1,stroke);
        // The edge side has no border: push it just past the screen's edge.
        android.graphics.drawable.InsetDrawable inset=new android.graphics.drawable.InsetDrawable(d,left?-2:0,0,left?0:-2,0);
        tab.setBackground(inset);
    }
    boolean isOpen(){return opened || progress>0;}
    void open(){if(live())animateTo(1f);}
    void close(){if(progress>0 || motion!=null)animateTo(0f);}
    /** Closes at once, with no motion (the host is about to hide the edges or change what's under them). */
    void closeNow(){stop();moveTo(0f);settled(0f);}
    /** Shows or hides the tab itself; hiding closes the drawer first. A tab on its way out already ignores touches. */
    void show(boolean on,boolean animate){
        if(!on && isOpen())closeNow();
        if(tabless){if(!on)closeNow();return;}
        if(on==shown)return;shown=on;apply(animate);
    }
    /** Another edge's drawer is open over this tab. */
    void cover(boolean on){if(on!=covered){covered=on;apply(false);}}
    boolean shown(){return shown;}
    private boolean live(){return (shown || tabless) && !covered;}
    private void apply(boolean animate){
        boolean on=live() && !tabless;handle.animate().cancel();
        if(!animate || !motion()){handle.setAlpha(on?1f:0f);handle.setVisibility(on?View.VISIBLE:View.GONE);return;}
        if(on){if(handle.getVisibility()!=View.VISIBLE){handle.setAlpha(0f);handle.setVisibility(View.VISIBLE);}handle.animate().alpha(1f).setDuration(200).setInterpolator(EASE).start();}
        else handle.animate().alpha(0f).setDuration(200).setInterpolator(EASE).withEndAction(()->{if(!live())handle.setVisibility(View.GONE);}).start();
    }

    /** Drags from the tab (inward, to open) and from the scrim or panel (back toward the edge, to close); a still touch is a tap. */
    private boolean track(View v,MotionEvent e,boolean opening){
        float x=e.getRawX(),y=e.getRawY();
        switch(e.getActionMasked()){
            case MotionEvent.ACTION_DOWN:
                downX=x;downY=y;dragging=false;startProgress=progress;
                if(velocity!=null)velocity.recycle();velocity=VelocityTracker.obtain();velocity.addMovement(e);return true;
            case MotionEvent.ACTION_MOVE:{
                if(velocity!=null)velocity.addMovement(e);
                float in=(x-downX)*(left?1:-1),dy=y-downY;
                if(!dragging){
                    if(!(opening?in>slop:in<-slop) || Math.abs(in)<Math.abs(dy) || (opening && !live()))return true;
                    dragging=true;stop();startProgress=progress;downX=x; // start from here, so the panel doesn't jump by the slop
                    if(v.getParent()!=null)v.getParent().requestDisallowInterceptTouchEvent(true);
                    in=0;
                }
                moveTo(Math.max(0f,Math.min(1f,startProgress+in/travel)));return true;
            }
            case MotionEvent.ACTION_UP:
                if(velocity!=null)velocity.addMovement(e);
                if(dragging){
                    float fling=0;if(velocity!=null){velocity.computeCurrentVelocity(1000);fling=velocity.getXVelocity()*(left?1:-1);}
                    float fast=u.dp(500);
                    animateTo(fling>fast?1f:fling<-fast?0f:progress>(startProgress>.5f?.6f:.4f)?1f:0f);
                }else if(Math.hypot(x-downX,y-downY)<slop*2)v.performClick();
                release();return true;
            case MotionEvent.ACTION_CANCEL:
                if(dragging)animateTo(progress>.5f?1f:0f);release();return true;
            default:return true;
        }
    }
    private void release(){dragging=false;if(velocity!=null){velocity.recycle();velocity=null;}}
    private void stop(){if(motion!=null){ValueAnimator m=motion;motion=null;m.cancel();}}
    private void animateTo(float target){
        stop();
        if(!motion() || progress==target){moveTo(target);settled(target);return;}
        ValueAnimator a=ValueAnimator.ofFloat(progress,target);motion=a;
        a.setDuration(Math.max(120,Math.round(MOTION_MS*Math.abs(target-progress))));a.setInterpolator(EASE);
        a.addUpdateListener(x->{if(motion==a)moveTo((float)x.getAnimatedValue());});
        a.addListener(new android.animation.AnimatorListenerAdapter(){
            boolean cancelled;
            @Override public void onAnimationCancel(android.animation.Animator x){cancelled=true;}
            @Override public void onAnimationEnd(android.animation.Animator x){if(cancelled || motion!=a)return;motion=null;moveTo(target);settled(target);}
        });
        if(target>0)moveTo(Math.max(progress,.001f)); // the panel and scrim become visible (and touchable) from the first frame
        a.start();
    }
    private void settled(float target){
        boolean open=target>=1f;if(open==opened)return;opened=open;
        if(open){panel.sendAccessibilityEvent(android.view.accessibility.AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED);listener.opened(this);}
        else listener.closed(this);
    }
    /** Hidden parts are INVISIBLE or GONE, never just transparent, so a closed drawer can't catch a tap. */
    private void moveTo(float p){
        progress=p;float off=(1f-p)*travel;
        panel.setTranslationX(left?-off:off);panel.setVisibility(p>0?View.VISIBLE:View.INVISIBLE);
        scrim.setAlpha(p);scrim.setVisibility(p>0?View.VISIBLE:View.GONE);
        handle.setTranslationX((left?1:-1)*p*travel);
        listener.moved(this,p);
    }

    /** The panel takes its own taps, and turns a sideways swipe back toward the edge into a drag that closes it. */
    private final class Panel extends FrameLayout {
        private float ix,iy;
        Panel(Context c){super(c);}
        @Override public boolean onInterceptTouchEvent(MotionEvent e){
            switch(e.getActionMasked()){
                case MotionEvent.ACTION_DOWN:ix=e.getRawX();iy=e.getRawY();track(this,e,false);return false;
                case MotionEvent.ACTION_MOVE:{
                    float in=(e.getRawX()-ix)*(left?1:-1),dy=e.getRawY()-iy;
                    return in<-slop && Math.abs(in)>Math.abs(dy)*1.5f;
                }
                default:return false;
            }
        }
        @Override public boolean onTouchEvent(MotionEvent e){track(this,e,false);return true;}
    }
}
