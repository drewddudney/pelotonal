package app.homegym.bike;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.view.*;
import android.widget.*;
import org.json.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * Scenic rides, outside the ride itself: the Watch screen's section, the chooser (categories of first-person rides, a pasted YouTube link, where you left off) and each rider's settings (their "1×" cadence, the video's sound). The ride
 * plays in ScenicActivity. Kept on this bike: "scenic-base:<rider>", "scenic-sound:<rider>", "scenic-memory:<rider>".
 */
final class ScenicScreen {
    private ScenicScreen(){}

    // ---------------------------------------------------------------- per-rider settings and memory
    static int base(SharedPreferences p,String rider){return ScenicRules.clampBase(p.getInt("scenic-base:"+rider,ScenicRules.DEFAULT_BASE));}
    static void setBase(SharedPreferences p,String rider,int rpm){p.edit().putInt("scenic-base:"+rider,ScenicRules.clampBase(rpm)).apply();}
    /** The video's own sound: off by default, so the music plays over the ride. */
    static boolean sound(SharedPreferences p,String rider){return p.getBoolean("scenic-sound:"+rider,false);}
    static void setSound(SharedPreferences p,String rider,boolean on){p.edit().putBoolean("scenic-sound:"+rider,on).apply();}

    /** Where a rider was: the video, its name, the position and length (s) and when. Within 30 days, as Watch mode keeps places. */
    static final class Memory {
        final String id,title;final double position,length;final long savedAt;
        Memory(String id,String title,double position,double length,long savedAt){this.id=id;this.title=title==null?"":title;this.position=position;this.length=length;this.savedAt=savedAt;}
        double resumeAt(){return ScenicRules.resumeAt(position,length);}
        String label(){return title.isEmpty()?"Continue where you left off":"Continue · "+title;}
        static String key(String rider){return "scenic-memory:"+rider;}
        static Memory load(SharedPreferences p,String rider){
            String raw=p.getString(key(rider),null);if(raw==null)return null;
            try{
                JSONObject o=new JSONObject(raw);Memory m=new Memory(o.optString("id"),o.optString("title"),o.optDouble("position",-1),o.optDouble("length",0),o.optLong("saved_at"));
                return ScenicRules.videoId(m.id)!=null && WatchResume.fresh(m.savedAt,System.currentTimeMillis())?m:null;
            }catch(JSONException e){return null;}
        }
        void save(SharedPreferences p,String rider){
            try{JSONObject o=new JSONObject();o.put("id",id).put("title",title).put("saved_at",savedAt);if(length>0 && position>=0){o.put("position",position).put("length",length);}
                p.edit().putString(key(rider),o.toString()).apply();}catch(JSONException ignored){}
        }
    }

    // ---------------------------------------------------------------- opening a ride
    /** Opens Scenic (its own task, like Watch mode, so it can pop out into a box). The current cycling session carries on. */
    static void open(MainActivity a,Intent pick){
        a.hideKeyboard();
        VideoBox.close(); // one video at a time; the music keeps playing (the ride's video starts muted)
        a.startVideo(new Intent(a,ScenicActivity.class).putExtras(pick==null?new Intent():pick));
    }
    static Intent video(String id,String title){return new Intent().putExtra("video",id).putExtra("title",title==null?"":title);}
    static Intent search(ScenicRules.Category c){return new Intent().putExtra("query",c.query).putExtra("category",c.id);}

    // Watch, the Home shortcut and the in-player chooser share the same destinations.
    static View watchSection(MainActivity a){
        Ui u=a.u;
        LinearLayout section=u.column();
        LinearLayout head=u.row();
        head.addView(Studio.headline(u,"Scenic rides",42),Ui.weight(1));
        Memory m=Memory.load(a.prefs,a.rider);
        if(m!=null){
            TextView resume=Studio.action(u,m.label(),()->open(a,new Intent().putExtra("continue",true)));
            resume.setMaxWidth(u.m(470));resume.setEllipsize(android.text.TextUtils.TruncateAt.END);
            head.addView(resume);
        }
        head.addView(Studio.action(u,"YouTube link",()->linkSheet(a,u,id->open(a,video(id,"")))));
        head.addView(Studio.action(u,"1× at "+base(a.prefs,a.rider)+" rpm",()->cadence(a,()->a.show(a.screen))));
        section.addView(head);
        section.addView(u.space(25));
        section.addView(destinations(u,c->select(u,c,pick->open(a,pick))),new LinearLayout.LayoutParams(-1,0,1));
        return section;
    }

    static void browse(MainActivity a){
        Ui u=a.u;
        Ui.Sheet sheet=u.panel(Gravity.BOTTOM,.9f);
        sheet.body.addView(chooser(a,u,a.prefs,a.rider,new Chooser(){
            public void pick(Intent intent){sheet.close(()->open(a,intent));}
            public void base(){sheet.close(()->cadence(a,()->browse(a)));}
        }));
        sheet.show();
    }

    private static void cadence(MainActivity a,Runnable done){
        Ui u=a.u;
        Ui.Sheet s=u.sheet("Scenic pace","Choose the cadence that plays video at normal speed.");
        s.body.addView(u.space(28));
        s.body.addView(baseControls(a,u,a.prefs,a.rider,null,null));
        s.dialog.setOnDismissListener(d->{if(!a.isFinishing() && !a.isDestroyed())done.run();});
        s.action("Done",Style.PRIMARY,null,true).show(540);
    }

    private interface Picked {void category(ScenicRules.Category c);}

    private static LinearLayout destinations(Ui u,Picked picked){
        LinearLayout row=u.row();
        int i=0;
        for(ScenicRules.Category c:ScenicRules.CATEGORIES){
            if(i>0)row.addView(Studio.gap(u,18));
            FrameLayout scene=new FrameLayout(u.context);
            scene.setBackground(u.shape(BG,10));
            u.clip(scene);
            scene.addView(Studio.picture(u,new Scenery(c.id)),new FrameLayout.LayoutParams(-1,-1));
            Studio.shade(scene,android.graphics.drawable.GradientDrawable.Orientation.BOTTOM_TOP,
                    0xe606080c,0x35060a0e,0x00000000,0x00000000);
            LinearLayout label=u.row();
            label.setPadding(u.m(25),0,u.m(22),u.m(24));
            label.addView(Ui.fit(u.text(c.name,sp(32),0xffffffff,BOLD),15),Ui.weight(1));
            label.addView(u.glyph(R.drawable.ic_chevron,TEXT,21));
            scene.addView(label,new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM));
            scene.setContentDescription("Scenic rides, "+c.name);
            u.tappable(scene,10,()->picked.category(c));
            row.addView(scene,new LinearLayout.LayoutParams(0,-1,1));
            u.enter(scene,50+40L*i++);
        }
        return row;
    }

    /** Show only the chosen landscape and its two routes. Search is still available for every category. */
    private static void select(Ui u,ScenicRules.Category cat,java.util.function.Consumer<Intent> callback){
        Ui.Sheet s=u.sheet(cat.name,null);
        s.body.addView(u.space(26));
        FrameLayout scene=new FrameLayout(u.context);
        scene.setBackground(u.shape(BG,10));u.clip(scene);
        scene.addView(Studio.picture(u,new Scenery(cat.id)),new FrameLayout.LayoutParams(-1,-1));
        s.body.addView(scene,new LinearLayout.LayoutParams(-1,u.m(265)));
        s.body.addView(u.space(16));
        for(ScenicRules.Video route:cat.videos){
            s.body.addView(u.listRow(route.title,route.length()+" · "+route.channel,
                    u.glyph(R.drawable.ic_play,TEXT,28),
                    ()->s.close(()->callback.accept(video(route.id,route.title)))));
        }
        s.leading("Search YouTube",Style.GHOST,()->callback.accept(search(cat)));
        s.action("Cancel",Style.SECONDARY,null,true).show(570);
    }

    interface Link {void video(String id);}
    /** "YouTube link": any YouTube video link (or its ID). */
    static void linkSheet(Activity a,Ui u,Link chosen){
        Ui.Sheet s=u.sheet("YouTube link","Playback follows your cadence and starts muted.");
        EditText url=u.input("youtube.com/watch?v=…");url.setInputType(android.text.InputType.TYPE_CLASS_TEXT|android.text.InputType.TYPE_TEXT_VARIATION_URI);
        android.content.ClipboardManager clip=(android.content.ClipboardManager)a.getSystemService(Activity.CLIPBOARD_SERVICE);
        try{if(clip!=null && clip.hasPrimaryClip() && clip.getPrimaryClip().getItemCount()>0){CharSequence t=clip.getPrimaryClip().getItemAt(0).getText();if(t!=null && ScenicRules.videoId(t.toString())!=null)url.setText(t);}}catch(RuntimeException ignored){}
        s.body.addView(u.space(28));s.body.addView(url,new LinearLayout.LayoutParams(-1,-2));
        s.action("Cancel",Style.SECONDARY,null,true);
        s.action("Ride it",Style.PRIMARY,()->{
            String id=ScenicRules.videoId(url.getText().toString());
            if(id==null){url.setError("Paste a YouTube video link, such as youtu.be/…");return;}
            s.dialog.dismiss();chosen.video(id);
        },false);
        s.show(620);
    }

    // ---------------------------------------------------------------- the chooser (in ScenicActivity)
    interface Chooser {void pick(Intent pick);void base();}
    static View chooser(Activity a,Ui u,SharedPreferences prefs,String rider,Chooser cb){
        LinearLayout page=u.column();
        page.setPadding(u.m(72),u.m(4),u.m(72),u.m(48));
        LinearLayout head=u.row();
        head.addView(Studio.headline(u,"Scenic rides",46),Ui.weight(1));
        head.addView(Studio.action(u,"YouTube link",()->linkSheet(a,u,id->cb.pick(video(id,"")))));
        head.addView(Studio.action(u,"1× at "+base(prefs,rider)+" rpm",cb::base));
        page.addView(head);
        page.addView(u.space(26));
        page.addView(destinations(u,cat->select(u,cat,cb::pick)),new LinearLayout.LayoutParams(-1,u.m(296)));
        Memory m=Memory.load(prefs,rider);
        if(m!=null){
            page.addView(u.space(28));
            page.addView(u.listRow(m.label(),m.resumeAt()>0?Ui.clock((long)(m.resumeAt()*1000)):null,
                    u.glyph(R.drawable.ic_play,TEXT,30),()->cb.pick(new Intent().putExtra("continue",true))));
        }
        return page;
    }

    /** The rider's 1× cadence: − / + in 5 rpm steps, and "Match my pedaling" (the last 20 s of steady pedaling). Saved at once. */
    static View baseControls(Activity a,Ui u,SharedPreferences prefs,String rider,java.util.function.IntSupplier suggestion,Runnable changed){
        LinearLayout box=u.column();fillBase(a,u,box,prefs,rider,suggestion,changed);return box;
    }
    private static void fillBase(Activity a,Ui u,LinearLayout box,SharedPreferences prefs,String rider,java.util.function.IntSupplier suggestion,Runnable changed){
        box.removeAllViews();int b=base(prefs,rider);
        Runnable redo=()->{fillBase(a,u,box,prefs,rider,suggestion,changed);if(changed!=null)changed.run();};
        LinearLayout r=u.row();
        View minus=u.iconButton(R.drawable.ic_remove,"Lower 1× cadence",52,OUTLINE,TEXT,()->{setBase(prefs,rider,ScenicRules.stepBase(b,-1));redo.run();});
        View plus=u.iconButton(R.drawable.ic_add,"Raise 1× cadence",52,OUTLINE,TEXT,()->{setBase(prefs,rider,ScenicRules.stepBase(b,1));redo.run();});
        TextView value=u.number(b+"",N_STAT);value.setGravity(Gravity.CENTER);value.setContentDescription("1× cadence "+b+" rpm");
        r.addView(minus);r.addView(value,new LinearLayout.LayoutParams(u.m(140),-2));r.addView(plus);r.addView(u.space(20));r.addView(u.text("rpm plays at 1×",sp(22),TERTIARY,REGULAR));
        box.addView(r);box.addView(u.space(16));
        box.addView(u.caption(String.format(Locale.US,"0.5× at %d rpm · 1× at %d · 1.5× at %d · 2× at %d",ScenicRules.cadenceFor(.5,b),b,ScenicRules.cadenceFor(1.5,b),ScenicRules.cadenceFor(2,b))));
        box.addView(u.space(20));
        if(suggestion==null)return;
        int s=suggestion.getAsInt();
        TextView match=u.button(s>0?"Match my pedaling: "+s+" rpm":"Match my pedaling",R.drawable.ic_cadence,Style.SECONDARY,()->{int now=suggestion==null?-1:suggestion.getAsInt();if(now>0){setBase(prefs,rider,now);redo.run();}});
        match.setContentDescription("Match my pedaling");Ui.enable(match,s>0);box.addView(match,Ui.wrap());
        if(s<=0){box.addView(u.space(10));box.addView(u.caption("Pedal at your normal pace for 10 seconds and this uses your average."));}
        box.setTag(s);
    }
    /** Refreshes "Match my pedaling" as readings come in (only when its suggestion changed). */
    static void refreshBase(Activity a,Ui u,View controls,SharedPreferences prefs,String rider,java.util.function.IntSupplier suggestion,Runnable changed){
        if(!(controls instanceof LinearLayout))return;int s=suggestion.getAsInt();
        if(!Integer.valueOf(s).equals(controls.getTag()))fillBase(a,u,(LinearLayout)controls,prefs,rider,suggestion,changed);
    }
}
