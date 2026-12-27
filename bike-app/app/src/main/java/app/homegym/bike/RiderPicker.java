package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;
import java.util.List;
import static app.homegym.bike.Ui.*;

/** Shared by Home, Scenic rides and Watch mode. Always return the stable key, never the label. */
final class RiderPicker {
    interface Chosen {void rider(String id);}

    private final Activity activity;
    private final Ui u;
    private final Chosen chosen;
    private final Household house;
    private final FrameLayout overlay;
    private final LinearLayout page;
    private final ScrollView scroll;
    private boolean editing;

    static FrameLayout show(Activity a,Ui u,FrameLayout parent,Chosen chosen){
        return new RiderPicker(a,u,parent,chosen).overlay;
    }

    private RiderPicker(Activity a,Ui u,FrameLayout parent,Chosen chosen) {
        this.activity=a;
        this.u=u;
        this.chosen=chosen;
        house=new Household(a.getSharedPreferences("household",Context.MODE_PRIVATE));
        overlay=new FrameLayout(a);
        overlay.setBackgroundColor(BG);
        overlay.setClickable(true);
        u.shellLayer(overlay);
        java.util.HashMap<View,Integer> beneath=new java.util.HashMap<>();
        overlay.setTag(beneath);
        for(int i=0;i<parent.getChildCount();i++){
            View v=parent.getChildAt(i);
            beneath.put(v,v.getImportantForAccessibility());
            v.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        }
        overlay.addView(Studio.picture(u,new Scenery("mountains")),new FrameLayout.LayoutParams(-1,-1));
        Studio.shade(overlay,GradientDrawable.Orientation.TOP_BOTTOM,0xae090b0f,0xb8090b0f,0xfa090b0f);
        scroll=new ScrollView(a);
        scroll.setFillViewport(true);
        page=u.column();
        page.setGravity(Gravity.CENTER);
        page.setPadding(0,u.m(60),0,u.m(60));
        scroll.addView(page,new FrameLayout.LayoutParams(-1,-2));
        overlay.addView(scroll,new FrameLayout.LayoutParams(-1,-1));
        parent.addView(overlay,new FrameLayout.LayoutParams(-1,-1));
        GymSync sync = GymSync.get(activity);
        Runnable redraw = this::render;
        sync.listen(redraw);
        overlay.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            @Override public void onViewAttachedToWindow(View view) {}
            @Override public void onViewDetachedFromWindow(View view) { sync.stopListening(redraw); }
        });
        sync.request();
        render();
        if(Ui.motion()){overlay.setAlpha(0f);overlay.animate().alpha(1f).setDuration(220).start();}
    }

    private void render() {
        page.removeAllViews();
        RiderProfiles profiles=Household.profiles();
        boolean empty=profiles.all.isEmpty();
        if(empty){
            page.addView(u.glyph(R.drawable.ic_logo,TEXT,60));
            page.addView(u.space(24));
        }
        TextView title=Studio.headline(u,editing?"Edit profiles":empty?"Create your first profile":"Who’s riding?",62);
        title.setAccessibilityHeading(true);
        page.addView(title,Ui.wrap());
        page.addView(u.space(empty?36:56));
        List<String> ids=editing?new java.util.ArrayList<>(profiles.all.keySet()):profiles.active;
        int width=activity.getResources().getDisplayMetrics().widthPixels-u.m(96);
        int columns=Math.max(1,Math.min(4,width/u.m(320)));
        int rows=(ids.size()+columns-1)/columns;
        int cellWidth=Math.min(width/columns,u.m(400));
        for(int i=0,remaining=rows;remaining>0;remaining--){
            // Spread the last few riders across the rows instead of leaving one on their own.
            int count=(ids.size()-i+remaining-1)/remaining;
            LinearLayout row=u.row();
            row.setGravity(Gravity.TOP);
            for(int j=i;j<i+count;j++){
                String id=ids.get(j);
                RiderProfiles.Profile profile=profiles.all.get(id);
                LinearLayout cell=u.column();
                cell.setPadding(u.m(16),u.m(20),u.m(16),u.m(24));
                cell.setGravity(Gravity.CENTER_HORIZONTAL);
                cell.addView(u.avatar(id,ids.size()>4?88:124));
                cell.addView(u.space(24));
                TextView name=u.text(profile.name,sp(34),TEXT,SEMIBOLD);
                name.setGravity(Gravity.CENTER);
                name.setMaxLines(2);
                name.setEllipsize(android.text.TextUtils.TruncateAt.END);
                cell.addView(name,new LinearLayout.LayoutParams(-1,-2));
                if(editing){
                    cell.addView(u.space(10));
                    cell.addView(u.caption(profile.hidden?"Hidden":profile.gymKey!=null?"Home server":"On this bike"),Ui.wrap());
                }
                cell.setContentDescription((editing?"Edit ":"Ride as ")+profile.name+(profile.hidden?", hidden":""));
                u.tappable(cell,22,()->{
                    if(editing && profile.gymKey!=null)new GymPairing(activity,u).show();
                    else if(editing)edit(profile);
                    else pick(id);
                });
                row.addView(cell,new LinearLayout.LayoutParams(cellWidth,-2));
            }
            page.addView(row,Ui.wrap());
            i+=count;
        }
        if(!empty)page.addView(u.space(52));
        LinearLayout actions=u.row();
        if(!editing)actions.addView(u.button("Add profile",R.drawable.ic_add,empty?Style.PRIMARY:Style.SECONDARY,()->edit(null)));
        if(!empty){
            if(!editing)actions.addView(u.space(20));
            actions.addView(u.button(editing?"Done":"Edit profiles",0,editing?Style.PRIMARY:Style.GHOST,()->{
                editing=!editing;
                render();
            }));
        }
        page.addView(actions,Ui.wrap());
        page.addView(u.space(18));
        GymSync gym=GymSync.get(activity);
        TextView server=u.quietLink("",()->new GymPairing(activity,u).show());
        server.setPadding(u.m(12),u.m(10),u.m(12),u.m(10));
        page.addView(server,Ui.wrap());
        Runnable status=new Runnable(){public void run(){
            String words=gym.paired()?"Home server · "+gym.status():"Connect a home server";
            if(!words.contentEquals(server.getText())){server.setText(words);server.setContentDescription(words);}
            if(server.isAttachedToWindow())server.postDelayed(this,1000);
        }};
        status.run();server.post(status); // posted: runs once the page is on screen, then every second while it is
        scroll.scrollTo(0,0);
    }

    private void pick(String id) {
        if(!overlay.isEnabled() || !Household.riders().contains(id))return;
        overlay.setEnabled(false);
        chosen.rider(id);
        close(overlay);
    }

    private void edit(RiderProfiles.Profile profile) {
        boolean adding=profile==null;
        RiderProfiles profiles=Household.profiles();
        String id=adding?RiderProfiles.newId():profile.id;
        Ui.Sheet sheet=u.sheet(adding?"Add profile":"Edit profile","Rides and settings stay on this bike.");
        EditText name=u.input("Name");
        name.setContentDescription("Profile name");
        name.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_CAP_WORDS |
                android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        name.setSingleLine(true);
        name.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
        if(!adding){name.setText(profile.name);name.setSelection(name.length());}
        sheet.body.addView(u.space(24));
        sheet.body.addView(name);
        sheet.body.addView(u.space(20));
        int[] color={adding?profiles.all.size()%RiderProfiles.COLOR_COUNT:profile.color};
        String[] colors={"Blue","Orange","Teal","Violet","Rose","Olive"};
        LinearLayout swatches=u.row();
        Runnable repaint=()->{
            for(int i=0;i<swatches.getChildCount();i++){
                FrameLayout option=(FrameLayout)swatches.getChildAt(i);
                option.setSelected(i==color[0]);
                option.getChildAt(1).setVisibility(i==color[0]?View.VISIBLE:View.INVISIBLE);
            }
        };
        for(int i=0;i<colors.length;i++){
            final int index=i;
            FrameLayout option=new FrameLayout(activity);
            option.setContentDescription(colors[i]);
            option.addView(u.dot(RIDER_COLORS[i],32),new FrameLayout.LayoutParams(u.m(48),u.m(48),Gravity.CENTER));
            option.addView(u.glyph(R.drawable.ic_check,BG,28),new FrameLayout.LayoutParams(u.m(28),u.m(28),Gravity.CENTER));
            u.tappable(option,40,()->{color[0]=index;repaint.run();});
            swatches.addView(option,new LinearLayout.LayoutParams(u.m(82),u.m(78)));
        }
        repaint.run();
        sheet.body.addView(swatches,Ui.wrap());
        int[] slot={adding?RiderProfiles.NO_SLOT:profile.slot};
        if(profiles.gym.isEmpty() && (profiles.slotAvailable(0,id) || profiles.slotAvailable(1,id))){
            LinearLayout slots=u.row();
            slots.addView(u.text("Watch link",T_SUBHEAD,TEXT,MEDIUM),Ui.weight(1));
            for(int i=-1;i<=1;i++){
                if(i>=0 && !profiles.slotAvailable(i,id))continue;
                final int choice=i;
                slots.addView(u.space(28));
                TextView button=u.chip(i<0?"Off":"Watch "+(i+1),slot[0]==i,()->{
                    slot[0]=choice;
                    for(int n=0;n<slots.getChildCount();n++){
                        View v=slots.getChildAt(n);
                        if(v.getTag() instanceof Integer)u.selectChip((TextView)v, v.getTag().equals(choice));
                    }
                });
                button.setTag(i);
                slots.addView(button);
            }
            sheet.body.addView(u.space(16));
            sheet.body.addView(slots);
            sheet.body.addView(u.caption("The number this rider’s watch app uses for them. Leave it off without one."));
        }
        if(!adding && !id.equals(Household.current(house.prefs))){
            sheet.leading(profile.hidden?"Restore":"Hide",Style.GHOST,()->{
                if(!id.equals(Household.current(house.prefs)) && house.saveProfiles(Household.profiles().with(
                        new RiderProfiles.Profile(id,profile.name,profile.color,profile.slot,!profile.hidden))))render();
                else Toast.makeText(activity,"Couldn’t change this profile",Toast.LENGTH_SHORT).show();
            });
        }
        Runnable save=()->{
            try{
                RiderProfiles.Profile changed=new RiderProfiles.Profile(id,name.getText().toString(),color[0],slot[0],!adding && profile.hidden);
                if(!house.saveProfiles(Household.profiles().with(changed))){
                    name.setError("Couldn’t save this profile");
                    return;
                }
                if(!adding && profile.slot!=changed.slot){
                    house.setWatchMaxHeart(id,0);
                    RideService ride=RideService.running;
                    if(ride!=null && id.equals(ride.rider))ride.chooseRider(id);
                }
                sheet.close(()->{if(adding)pick(id);else render();});
            }catch(IllegalArgumentException error){
                name.setError(error.getMessage());
                name.requestFocus();
            }
        };
        name.setOnEditorActionListener((v,action,event)->{
            if(action!=android.view.inputmethod.EditorInfo.IME_ACTION_DONE)return false;
            save.run();
            return true;
        });
        sheet.action("Cancel",Style.GHOST,null,true).action(adding?"Create profile":"Save",Style.PRIMARY,save,false).show(560);
    }

    /** Fades the picker away and gives the screen beneath back to accessibility. */
    static void close(FrameLayout overlay){
        if(overlay==null)return;ViewGroup parent=(ViewGroup)overlay.getParent();if(parent==null)return;
        if(overlay.getTag() instanceof java.util.Map){for(java.util.Map.Entry<?,?> e:((java.util.Map<?,?>)overlay.getTag()).entrySet())((View)e.getKey()).setImportantForAccessibility((Integer)e.getValue());overlay.setTag(null);}
        overlay.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        if(!Ui.motion()){parent.removeView(overlay);return;}
        overlay.animate().alpha(0f).setDuration(200).withEndAction(()->parent.removeView(overlay)).start();
    }

    /** The same handoff is available in every player and the ride menu. */
    static void switchRider(Activity a,Ui u,RideService ride,Runnable done,SheetShown shown){
        List<String> riders=Household.riders();
        if(riders.size()<2)return;
        if(riders.size()==2){
            String to=riders.get(0).equals(ride.rider)?riders.get(1):riders.get(0);
            Ui.Sheet confirm=switchTo(a,u,ride,to,done);
            if(confirm!=null && shown!=null)shown.shown(confirm);
            return;
        }
        Ui.Sheet sheet=u.sheet("Switch rider",null);
        sheet.body.addView(u.space(20));
        for(String id:riders){
            if(id.equals(ride.rider))continue;
            LinearLayout row=u.row();
            row.setMinimumHeight(u.m(100));
            row.addView(u.avatar(id,36));
            row.addView(u.space(20));
            row.addView(u.riderLabel(id,T_SUBHEAD),Ui.weight(1));
            row.addView(u.glyph(R.drawable.ic_chevron,TERTIARY,20));
            row.setContentDescription("Switch to "+riderName(id));
            u.tappable(row,12,()->sheet.close(()->{
                Ui.Sheet confirm=switchTo(a,u,ride,id,done);
                if(confirm!=null && shown!=null)shown.shown(confirm);
            }));
            sheet.body.addView(row);
            sheet.body.addView(u.divider());
        }
        sheet.action("Cancel",Style.GHOST,null,true).show(500);
        if(shown!=null)shown.shown(sheet);
    }

    static View banner(Activity a,Ui u,FrameLayout parent,int topDp,RideService ride,long ms,SheetShown shown){
        View old=parent.findViewWithTag("rider-banner");if(old!=null)parent.removeView(old);
        if(ms<=0 || ride==null)return null;
        String name=ride.rider;
        LinearLayout card=u.row();card.setTag("rider-banner");card.setClickable(true);
        GradientDrawable bg=new GradientDrawable();bg.setColor(SURFACE);bg.setStroke(1,RULE);float r=u.m(28);bg.setCornerRadii(new float[]{0,0,0,0,r,r,r,r});
        card.setBackground(new android.graphics.drawable.InsetDrawable(bg,0,-2,0,0));card.setElevation(u.dp(10));
        card.setPadding(u.m(32),u.m(16),u.m(12),u.m(16)); // after the background, which would otherwise replace the padding with its insets
        TextView av=u.avatar(name,Math.round(u.m(44)/u.context.getResources().getDisplayMetrics().density));av.setTextSize(sp(20));card.addView(av);card.addView(u.space(18));
        TextView identity=u.riderLabel(name,sp(22));
        identity.setText((ride.autoResumed?"Resumed · ":"Riding as ")+riderName(name));
        card.addView(identity,Ui.weight(1));
        card.addView(u.space(16));
        Runnable hide=()->{if(card.getParent()==null)return;if(!Ui.motion()){parent.removeView(card);return;}card.animate().alpha(0f).translationY(-u.dp(16)).setDuration(220).withEndAction(()->parent.removeView(card)).start();};
        if(Household.riders().size()>1)card.addView(u.link("Switch rider",()->
            switchRider(a,u,ride,()->banner(a,u,parent,topDp,ride,4000,shown),shown)));
        card.addView(u.space(8));
        card.addView(u.iconButton(R.drawable.ic_close,"Dismiss",44,0,TERTIARY,hide));
        int width=Math.min(u.m(720),parent.getWidth()>0?parent.getWidth()-u.dp(32):u.m(720));
        FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(width,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);lp.topMargin=u.dp(Math.max(0,topDp-14));parent.addView(card,lp);
        if(Ui.motion()){card.setAlpha(0f);card.setTranslationY(-u.dp(40));card.animate().alpha(1f).translationY(0).setInterpolator(Ui.EASE).setDuration(260).start();}
        card.postDelayed(hide,ms);
        return card;
    }
    interface SheetShown {void shown(Ui.Sheet s);}

    /**
     * Gives the unfinished ride to {@code to}, asking first once it has been going a minute; with no ride, just changes rider.
     * Returns the confirmation sheet while one is showing, else null. {@code done} runs after the change.
     */
    static Ui.Sheet switchTo(Activity a,Ui u,RideService ride,String to,Runnable done){
        if(ride==null || to.equals(ride.rider))return null;
        if(!(ride.engine.active || ride.engine.durationMs>0)){if(ride.chooseRider(to) && done!=null)done.run();return null;}
        if(!RiderRules.confirmSwitch(ride.engine.durationMs)){if(ride.switchRiderOfRide(to) && done!=null)done.run();return null;}
        String from=ride.rider;
        String session=ride.sessionId;
        Ui.Sheet s=u.sheet("Switch to "+riderName(to)+"?",
                "The ride moves from "+riderName(from)+" to "+riderName(to)+". Heart rate starts over.");
        // The ride that moves, and who it moves to.
        LinearLayout row=u.row();row.setPadding(0,u.m(28),0,u.m(4));
        TextView clock=u.number(Ui.clock(ride.engine.durationMs),N_STAT);row.addView(clock,Ui.tight(clock,.08f,Ui.wrap()));row.addView(u.space(28));
        row.addView(u.glyph(R.drawable.ic_forward,TERTIARY,24));row.addView(u.space(28));
        TextView av=u.avatar(to,Math.round(u.m(48)/u.context.getResources().getDisplayMetrics().density));av.setTextSize(sp(22));row.addView(av);row.addView(u.space(14));
        row.addView(u.riderLabel(to,T_SUBHEAD),Ui.weight(1));
        s.body.addView(row);
        return s.action("Cancel",Style.SECONDARY,null,true)
            .action("Switch rider",Style.PRIMARY,()->{if(from.equals(ride.rider) && session.equals(ride.sessionId) && ride.switchRiderOfRide(to) && done!=null)done.run();},true).show(640);
    }
}
