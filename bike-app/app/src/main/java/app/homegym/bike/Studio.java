package app.homegym.bike;

import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/** Shared type, pictures and full-width navigation for the bike's landscape display. */
final class Studio {
    private Studio(){}
    static final int EDGE=78;
    static final int NAV=104;

    /** Keep navigation accessible with an edge swipe, including when a sheet has focus. */
    static void fullScreen(android.view.Window window){
        window.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }

    static View tabs(MainActivity a,MainActivity.Screen selected){
        Ui u=a.u;
        LinearLayout tabs=u.row();
        tabs.setGravity(Gravity.CENTER_VERTICAL);
        ImageView logo=new ImageView(a);
        logo.setImageDrawable(u.icon(R.drawable.ic_bike,TEXT));
        logo.setContentDescription(a.getString(R.string.app_name)+" home");
        logo.setPadding(u.m(12),u.m(8),u.m(12),u.m(8));
        u.tappable(logo,10,()->a.show(MainActivity.Screen.HOME));
        tabs.addView(logo,new LinearLayout.LayoutParams(u.m(78),u.m(66)));
        if(BuildConfig.DEBUG){
            TextView debug=u.text("DEBUG",sp(15),GOLD,BOLD);
            debug.setContentDescription("Debug build");
            tabs.addView(debug);
        }
        tabs.addView(u.space(44));
        for(MainActivity.Screen destination:MainActivity.Screen.values()){
            boolean active=destination==selected;
            if(destination==MainActivity.Screen.BOARD){
                tabs.addView(u.space(20));
                tabs.addView(u.rule(),new LinearLayout.LayoutParams(1,u.m(30)));
                tabs.addView(u.space(20));
            }
            String name=destination.name().charAt(0)+destination.name().substring(1).toLowerCase(java.util.Locale.ROOT);
            TextView text=u.text(name,sp(25),active?TEXT:0xffb0b4bc,active?BOLD:MEDIUM);
            text.setSingleLine(true);
            text.setGravity(Gravity.CENTER);
            text.setPadding(u.m(25),0,u.m(25),0);
            FrameLayout button=new FrameLayout(a);
            button.addView(text,new FrameLayout.LayoutParams(-2,-1,Gravity.CENTER));
            if(active){
                View indicator=new View(a);
                indicator.setBackground(u.shape(TEXT,2));
                FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(u.m(34),u.m(4),Gravity.BOTTOM|Gravity.CENTER_HORIZONTAL);
                p.bottomMargin=u.m(9);
                button.addView(indicator,p);
            }
            button.setSelected(active);
            button.setContentDescription(name);
            u.tappable(button,12,()->{a.hideKeyboard();a.show(destination);});
            tabs.addView(button,new LinearLayout.LayoutParams(-2,u.m(84)));
        }
        return tabs;
    }

    /** A picture that fills its frame (Scenery). */
    static View picture(Ui u,Drawable art){
        View v=new View(u.context);v.setBackground(art);
        v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
        return v;
    }

    static void shade(FrameLayout frame,GradientDrawable.Orientation direction,int... colors){
        View layer=new View(frame.getContext());
        layer.setBackground(new GradientDrawable(direction,colors));
        frame.addView(layer,new FrameLayout.LayoutParams(-1,-1));
    }

    static FrameLayout scene(Ui u,String kind){
        FrameLayout stage=new FrameLayout(u.context);
        stage.addView(picture(u,new Scenery(kind)),new FrameLayout.LayoutParams(-1,-1));
        shade(stage,GradientDrawable.Orientation.LEFT_RIGHT,0xbd080a0c,0x22080a0c,0x00080a0c);
        shade(stage,GradientDrawable.Orientation.BOTTOM_TOP,0xd00b0c0e,0x180b0c0e,0x000b0c0e,0x000b0c0e);
        return stage;
    }

    static TextView headline(Ui u,String title,float size){
        TextView text=u.text(title,sp(size),TEXT,BOLD);
        text.setLetterSpacing(-.034f);
        text.setLineSpacing(0,1f);
        text.setAccessibilityHeading(true);
        return text;
    }

    static TextView lines(Ui u,CharSequence content,float size,int color,String face,int lines,int min){
        TextView text=u.text(content,sp(size),color,face);
        text.setMaxLines(lines);
        text.setEllipsize(TextUtils.TruncateAt.END);
        if(size>min)text.setAutoSizeTextTypeUniformWithConfiguration(u.m(min),u.m(size),1,android.util.TypedValue.COMPLEX_UNIT_PX);
        return text;
    }

    static TextView action(Ui u,String title,Runnable run){
        TextView t=u.text(title,sp(23),TEXT,SEMIBOLD);
        t.setPadding(u.m(20),0,u.m(20),0);
        t.setMinHeight(u.m(66));
        t.setGravity(Gravity.CENTER);
        t.setSingleLine(true);
        return u.tappable(t,12,run);
    }

    static View arrow(Ui u,boolean back,String hint,Runnable action){
        ImageView arrow=u.iconButton(R.drawable.ic_chevron,hint,46,0,SECONDARY,action);
        if(back)arrow.setRotation(180);
        return arrow;
    }

    static View gap(Ui u,int width){
        View space=new Space(u.context);
        space.setLayoutParams(new LinearLayout.LayoutParams(u.m(width),1));
        return space;
    }
}
