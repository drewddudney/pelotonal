package app.homegym.bike;

import android.graphics.drawable.GradientDrawable;
import android.media.MediaDrm;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import java.util.UUID;
import static app.homegym.bike.Ui.*;

/** Four service launchers and the scenic gallery. Playback rules live one tap away. */
final class WatchScreen {
    private WatchScreen(){}
    static final int[] RPM={0,50,60,70,80,90}, WATTS={0,50,100,150,200}, DELAY={0,3,5,10};
    private static final UUID WIDEVINE=UUID.fromString("edef8ba9-79d6-4ace-a3c8-27dcd51d21ed");

    static View build(MainActivity a){
        Ui u=a.u;
        LinearLayout page=u.column();
        page.setPadding(a.padL(),u.m(24),a.padR(),u.m(42));
        LinearLayout header=u.row();
        header.addView(Studio.headline(u,"Streaming",47),Ui.weight(1));
        header.addView(Studio.action(u,"Open link",()->linkSheet(a)));
        header.addView(Studio.action(u,"YouTube mini player",()->a.openBox("youtube")));
        header.addView(Studio.action(u,"Accounts",()->accounts(a)));
        header.addView(Studio.gap(u,18));
        TextView options=u.button(pauseLabel(a),R.drawable.ic_pause,Style.SECONDARY,()->minimum(a));
        options.setTextSize(sp(22));
        header.addView(options);
        page.addView(header);
        page.addView(u.space(20));
        LinearLayout services=u.row();
        for(WatchActivity.Service service:WatchActivity.SERVICES){
            if(services.getChildCount()>0)services.addView(u.rule(),new LinearLayout.LayoutParams(1,u.m(96)));
            services.addView(service(a,service),new LinearLayout.LayoutParams(0,-1,1));
        }
        page.addView(services,new LinearLayout.LayoutParams(-1,0,.72f));
        page.addView(u.space(24));
        page.addView(ScenicScreen.watchSection(a),new LinearLayout.LayoutParams(-1,0,1.26f));
        u.enter(services,30);
        return page;
    }

    private static View service(MainActivity a,WatchActivity.Service service){
        Ui u=a.u;
        FrameLayout cell=new FrameLayout(a);
        TextView name=Ui.fit(u.text(service.name,sp(44),TEXT,BOLD),20);
        name.setGravity(Gravity.CENTER);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,-2,Gravity.CENTER);
        p.leftMargin=p.rightMargin=u.m(24);p.bottomMargin=u.m(12);cell.addView(name,p);
        WatchMemory memory=WatchMemory.load(a.house.prefs,a.rider,service);
        if(memory!=null){
            LinearLayout resume=u.column();
            resume.setPadding(u.m(32),0,u.m(32),u.m(8));
            TextView label=u.text(memory.label(),sp(19),SECONDARY,MEDIUM);
            label.setSingleLine(true);
            label.setGravity(Gravity.CENTER);
            label.setEllipsize(android.text.TextUtils.TruncateAt.END);
            resume.addView(label);
            if(memory.hasPosition()){
                resume.addView(u.space(10));
                resume.addView(u.meter().set((float)(memory.position/memory.length),riderColor(a.rider)));
            }
            cell.addView(resume,new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM));
        }
        cell.setContentDescription(service.name+(memory==null?"":", "+memory.label()));
        return u.tappable(cell,12,()->a.openWatch(service.id));
    }

    private static String pauseLabel(MainActivity a){
        int rpm=a.house.watchMinRpm(a.rider),watts=a.house.watchMinWatts(a.rider);
        String value=rpm>0?rpm+" rpm":"";
        if(watts>0)value+=(rpm>0?" + ":"")+watts+" W";
        return "Auto-pause  ·  "+(value.isEmpty()?"Off":value);
    }

    private static void linkSheet(MainActivity a){
        Ui u=a.u;
        Ui.Sheet s=u.sheet("Open link","Paste a YouTube or video URL.");
        EditText url=u.input("https://…");url.setInputType(android.text.InputType.TYPE_CLASS_TEXT|android.text.InputType.TYPE_TEXT_VARIATION_URI);
        s.body.addView(u.space(28));s.body.addView(url,new LinearLayout.LayoutParams(-1,-2));
        s.action("Cancel",Style.SECONDARY,null,true);
        s.action("Open",Style.PRIMARY,()->{
            String typed=url.getText().toString().trim();
            String clean=WatchActivity.cleanLink(typed);
            if(clean==null){url.setError("Enter a web address, such as youtube.com/watch?v=…");return;}
            s.dialog.dismiss();a.openLink(clean);
        },false);
        s.show(620);
    }
    private static void accounts(MainActivity a){
        Ui u=a.u;
        Ui.Sheet accounts=u.sheet("Streaming accounts","All riders share these sign-ins. Each profile keeps its own place.");
        accounts.body.addView(u.space(20));
        accounts.body.addView(u.caption(drm()));
        accounts.leading("Sign out of all services",Style.DANGER,()->
            u.sheet("Sign out of all services?","This signs everyone out, including YouTube Music, and clears saved playback positions.")
             .action("Cancel",Style.SECONDARY,null,true)
             .action("Sign out",Style.DANGER,()->{
                 java.util.LinkedHashSet<String> domains=new java.util.LinkedHashSet<>(java.util.Arrays.asList("google.com","accounts.google.com"));
                 for(WatchActivity.Service sv:WatchActivity.SERVICES)domains.addAll(java.util.Arrays.asList(sv.hosts));
                 // The sign-ins live in the app's own browser engine (GeckoHost), one site at a time.
                 java.util.LinkedHashSet<String> sites=new java.util.LinkedHashSet<>();
                 for(String d:domains)sites.add(WatchActivity.baseDomain(d));
                 for(String site:sites)GeckoHost.forget(a,site);
                 WatchMemory.forgetAll(a.house.prefs);a.show(MainActivity.Screen.WATCH);
                 a.notice("Signed out of all services");
             },true).show());
        accounts.action("Done",Style.PRIMARY,null,true).show(520);
    }
    private static String drm(){
        boolean widevine;try{widevine=MediaDrm.isCryptoSchemeSupported(WIDEVINE);}catch(RuntimeException e){widevine=false;}
        return widevine?"Protected video supported":"Protected video unavailable on this device.";
    }
    static void minimum(MainActivity a){
        Ui u=a.u;
        String rider=a.rider;
        Ui.Sheet sheet=u.sheet("Auto-pause","Playback pauses when you fall below a minimum.");
        LinearLayout body=sheet.body;
        body.addView(u.space(24));
        LinearLayout mini=u.column();
        TextView preview=u.text("",sp(22),SECONDARY,MEDIUM);
        preview.setPadding(0,u.m(22),0,u.m(20));
        a.watchPreview=preview;
        Runnable changed=new Runnable(){
            public void run(){
                boolean on=a.house.boxGate(rider);
                mini.removeAllViews();
                LinearLayout gate=u.listRow("Apply to mini player",null,u.toggle(on),()->{
                    a.house.setBoxGate(rider,!on);
                    run();
                });
                gate.setContentDescription("Apply to mini player, "+(on?"on":"off"));
                mini.addView(gate);
                a.refreshShell();
            }
        };
        body.addView(minimumControls(u,a.house,rider,changed));
        body.addView(u.divider());
        body.addView(mini);
        body.addView(preview);
        changed.run();
        sheet.dialog.setOnDismissListener(dialog->{
            if(a.watchPreview==preview)a.watchPreview=null;
            if(!a.isDestroyed() && !a.isFinishing() && a.screen==MainActivity.Screen.WATCH)a.show(a.screen);
        });
        sheet.action("Done",Style.PRIMARY,null,true).show(620);
    }
    /**
     * The rider's minimum as three rows, each its label and its choices as underlined words, hairlines between. Each change saves
     * at once, redraws, then calls {@code changed}. The Control Center's and Watch mode's minimum sheets use these same rows.
     */
    static LinearLayout minimumControls(Ui u,Household h,String who,Runnable changed){LinearLayout box=u.column();fill(u,box,h,who,changed);return box;}
    private static void fill(Ui u,LinearLayout box,Household h,String who,Runnable changed){
        box.removeAllViews();
        int rpm=h.watchMinRpm(who),watts=h.watchMinWatts(who),delay=h.watchDelay(who);
        Runnable redo=()->{fill(u,box,h,who,changed);if(changed!=null)changed.run();};
        u.rows(box,
            choiceRow(u,"Cadence (rpm)",u.segmented(labels(RPM,""),index(RPM,rpm),i->{h.setWatch(who,RPM[i],watts,delay);redo.run();})),
            choiceRow(u,"Power (W)",u.segmented(labels(WATTS,""),index(WATTS,watts),i->{h.setWatch(who,rpm,WATTS[i],delay);redo.run();})),
            choiceRow(u,"Pause delay",u.segmented(labels(DELAY," s"),index(DELAY,delay),i->{h.setWatch(who,rpm,watts,DELAY[i]);redo.run();})));
    }
    /** A row: its label on the left, the choices at its end. */
    private static View choiceRow(Ui u,String label,View choices){
        LinearLayout r=u.row();r.setPadding(0,u.m(14),0,u.m(14));r.setMinimumHeight(u.m(92));
        TextView l=u.text(label,sp(24),TEXT,MEDIUM);l.setSingleLine(true);r.addView(l,new LinearLayout.LayoutParams(0,-2,1));r.addView(u.space(24));
        r.addView(choices,Ui.wrap());return r;
    }
    /** Live "would play / would pause" line, refreshed with each bike reading: an 8 px dot in its state's colour and the words. */
    static void preview(MainActivity a,TextView view,boolean fresh){
        WatchGate rule=a.watchRule(a.rider);BikeTelemetry.Sample s=a.latest;
        boolean ok=rule.meets(fresh,fresh?s.cadence:0,fresh?s.watts:0);
        String status=rule.off()?"Auto-pause off":!fresh?"Waiting for bike readings":
                String.format(Locale.US,"%d rpm · %.0f W · %s",s.cadence,s.watts,ok?"Playing":"Below minimum");
        MainActivity.setText(view,status);
        int color=ok?GREEN:fresh?GOLD:IDLE;
        if(!Integer.valueOf(color).equals(view.getTag())){
            view.setTag(color);view.setTextColor(ok || fresh?TEXT:SECONDARY);
            GradientDrawable d=new GradientDrawable();d.setShape(GradientDrawable.OVAL);d.setColor(color);d.setSize(a.u.m(8),a.u.m(8));
            view.setCompoundDrawablesRelativeWithIntrinsicBounds(d,null,null,null);view.setCompoundDrawablePadding(a.u.m(12));
        }
    }
    private static String[] labels(int[] values,String unit){String[] l=new String[values.length];for(int i=0;i<values.length;i++)l[i]=values[i]==0&&unit.isEmpty()?"Off":values[i]+unit;return l;}
    private static int index(int[] values,int value){for(int i=0;i<values.length;i++)if(values[i]==value)return i;return -1;}
}
