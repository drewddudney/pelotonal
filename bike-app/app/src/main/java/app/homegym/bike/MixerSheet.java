package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.graphics.drawable.*;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.MixRules.Channel;
import static app.homegym.bike.Ui.*;

/**
 * The volume mixer: Master, Music, Video and Sounds, each a slim slider with a mute glyph, changes heard at once. Opened from the
 * Control Center, the music panel, and Watch mode (which adds its "Keep music playing"
 * switch). The levels are the Mixer's.
 */
final class MixerSheet {
    private MixerSheet(){}
    /** Where the levels live. */
    interface Store {float level(Channel c);boolean muted(Channel c);void set(Channel c,float level,boolean muted);}
    /** This visit's "Keep music playing" (Watch mode), shown at the top when given. */
    interface Keep {boolean on();void toggle();}

    /** The Mixer itself. */
    static Store local(Context c){
        Context app=c.getApplicationContext();
        return new Store(){
            public float level(Channel ch){return Mixer.level(app,ch);}
            public boolean muted(Channel ch){return Mixer.muted(app,ch);}
            public void set(Channel ch,float level,boolean muted){Mixer.set(app,ch,level,muted);}
        };
    }

    static Ui.Sheet show(Activity a,Ui u,Store store,Keep keep){
        Ui.Sheet s=u.sheet("Volume",null);
        LinearLayout list=u.column();s.body.addView(u.space(20));s.body.addView(list,new LinearLayout.LayoutParams(-1,-2));
        if(keep!=null){
            FrameLayout slot=new FrameLayout(a);
            LinearLayout row=u.listRow("Keep music playing",null,slot,null);
            Runnable paint=()->{slot.removeAllViews();slot.addView(u.toggle(keep.on()));row.setContentDescription("Keep music playing: "+(keep.on()?"on":"off"));};
            paint.run();u.tappable(row,8,()->{keep.toggle();paint.run();});
            list.addView(row,new LinearLayout.LayoutParams(-1,-2));list.addView(u.divider());list.addView(u.space(12));
        }
        for(Channel ch:Channel.values())list.addView(row(a,u,store,ch),new LinearLayout.LayoutParams(-1,-2));
        s.action("Done",Style.PRIMARY,null,true);
        return s.show(700);
    }
    /** [mute] Name ……… 70%, then the slider across. */
    private static View row(Activity a,Ui u,Store store,Channel ch){
        LinearLayout r=u.column();r.setPadding(0,u.m(10),0,u.m(10));
        LinearLayout top=u.row();
        ImageView mute=u.iconButton(R.drawable.ic_volume,"",44,0,TEXT,null);
        TextView name=u.text(ch.label,sp(24),TEXT,MEDIUM);TextView pct=u.text("",sp(22),TERTIARY,REGULAR);
        top.addView(mute);top.addView(u.space(8));top.addView(name,Ui.weight(1));top.addView(pct);
        SeekBar bar=slider(u);bar.setMax(100);bar.setContentDescription(ch.label+" volume");
        Runnable paint=()->{
            boolean m=store.muted(ch);int p=MixRules.percent(store.level(ch));
            if(bar.getProgress()!=p)bar.setProgress(p);
            MainActivity.setText(pct,m?"Off":p+"%");pct.setTextColor(m?IDLE:TERTIARY);name.setTextColor(m?TERTIARY:TEXT);
            mute.setImageDrawable(u.icon(m?R.drawable.ic_volume_off:R.drawable.ic_volume,m?TERTIARY:TEXT));mute.setContentDescription((m?"Unmute ":"Mute ")+ch.label);
            tint(bar,!m);
        };
        mute.setOnClickListener(v->{store.set(ch,store.level(ch),!store.muted(ch));paint.run();});
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onProgressChanged(SeekBar b,int p,boolean user){if(user){store.set(ch,p/100f,false);paint.run();}} // moving a slider unmutes it
            public void onStartTrackingTouch(SeekBar b){}
            public void onStopTrackingTouch(SeekBar b){}
        });
        r.addView(top);r.addView(u.space(4));
        r.addView(bar,new LinearLayout.LayoutParams(-1,u.m(48)));
        paint.run();
        return r;
    }

    /** A slim slider: a 4 px LINE track with a white fill and a white thumb. Shared with the Auto resistance sheet. */
    static SeekBar slider(Ui u){
        SeekBar bar=new SeekBar(u.context);
        int h=u.m(4);float r=h/2f;
        GradientDrawable track=new GradientDrawable();track.setColor(LINE);track.setCornerRadius(r);
        GradientDrawable fill=new GradientDrawable();fill.setColor(TEXT);fill.setCornerRadius(r);
        LayerDrawable layers=new LayerDrawable(new Drawable[]{track,new ClipDrawable(fill,Gravity.START,ClipDrawable.HORIZONTAL)});
        layers.setId(0,android.R.id.background);layers.setId(1,android.R.id.progress);
        bar.setProgressDrawable(layers);bar.setMinHeight(h);bar.setMaxHeight(h);
        GradientDrawable thumb=new GradientDrawable();thumb.setShape(GradientDrawable.OVAL);thumb.setColor(TEXT);int t=u.m(26);thumb.setSize(t,t);
        bar.setThumb(thumb);bar.setSplitTrack(false);bar.setThumbOffset(t/2);
        bar.setPadding(t/2,0,t/2,0);bar.setBackground(null);
        return bar;
    }
    /** White while it's heard; quiet when muted. */
    static void tint(SeekBar bar,boolean on){
        Drawable d=bar.getProgressDrawable();
        if(d instanceof LayerDrawable){Drawable p=((LayerDrawable)d).findDrawableByLayerId(android.R.id.progress);if(p!=null)p.setTint(on?TEXT:IDLE);}
        Drawable t=bar.getThumb();if(t!=null)t.setTint(on?TEXT:TERTIARY);
    }
}
