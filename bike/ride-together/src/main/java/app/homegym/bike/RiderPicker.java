package app.homegym.bike;

import android.app.Activity;
import android.content.Context;
import android.graphics.drawable.GradientDrawable;
import android.view.*;
import android.widget.*;
import java.util.List;
import static app.homegym.bike.Ui.*;

/**
 * "Who's riding?": the time, and the people as large pictures, each in the light of their own colour. Shared by Home, the players
 * and Watch mode. It always returns the stable key, never the label.
 */
final class RiderPicker {
    interface Chosen {void rider(String id);}
    /** The eight colours in the order every screen of the gym shows them (Lime, Mint, Blue, Violet, Pink, Orange, Red, Gold). */
    private static final int[] SHOWN={5,2,0,3,4,1,6,7};

    private final Activity activity;
    private final Ui u;
    private final Chosen chosen;
    private final Household house;
    private final FrameLayout overlay,page;
    private final Studio.Glow glow;
    private boolean editing;
    /** The people as they stand on the page, and how it stands with a gym that this bike only knows by its address. */
    private String shown="";private TextView gymLink;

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
        glow=new Studio.Glow(u);overlay.addView(glow,new FrameLayout.LayoutParams(-1,-1));
        page=new FrameLayout(a);overlay.addView(page,new FrameLayout.LayoutParams(-1,-1));
        parent.addView(overlay,new FrameLayout.LayoutParams(-1,-1));
        HomeServer server=HomeServer.get(activity);
        Runnable redraw = this::refresh;
        server.listen(redraw);
        overlay.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener() {
            @Override public void onViewAttachedToWindow(View view) {}
            @Override public void onViewDetachedFromWindow(View view) { server.stopListening(redraw); }
        });
        server.request();
        render();
        if(Ui.motion()){overlay.setAlpha(0f);overlay.animate().alpha(1f).setDuration(220).start();}
    }

    /** After a visit to the gym. The page is only built again for another name, color, picture or list: a finger on a face would lose its tap. */
    private void refresh(){
        if(!people().equals(shown))render();
        else if(gymLink!=null){String now=gymWords();MainActivity.setText(gymLink,now);gymLink.setContentDescription(now);}
    }
    private static String people(){return RiderPhotos.version()+Household.profiles().encode();}
    private String gymWords(){HomeServer gym=HomeServer.get(activity);return gym.connected()?"My Gym · "+gym.words():"Connect My Gym";}
    private TextView gym(){return gymLink=u.quietLink(gymWords(),()->MyGymSheet.show((MainActivity)activity));}
    /** In the shell only: a game or a video has other things to do. A home of its own finds it in the Control Center. */
    private boolean offersGym(){return activity instanceof MainActivity && Household.own().isEmpty();}
    /** Whose Watch the bike listens to: the places are 0 and 1, people count from 1. */
    private static String watch(int slot){return "Apple Watch "+(slot+1);}

    private void render() {
        page.removeAllViews();shown=people();gymLink=null;
        RiderProfiles profiles=Household.profiles();
        if(profiles.all.isEmpty()){welcome();return;}
        clock("EEEE, MMMM d","EEEE, MMMM d",36,SEMIBOLD,0xffd1d1d6,0,92);
        clock("h:mm","H:mm",200,NUMBER,TEXT,-.045f,126);
        TextView title=centred(editing?"Edit Profiles":"Who’s riding?",46,TITLE,TEXT,424);title.setAccessibilityHeading(true);
        List<String> ids=editing?new java.util.ArrayList<>(profiles.all.keySet()):profiles.active;
        people(profiles,ids);

        LinearLayout actions=u.row();actions.setGravity(Gravity.TOP);
        actions.addView(action(R.drawable.rt_ic_add,"Add Profile",()->edit(null)));
        actions.addView(action(editing?R.drawable.ic_check:R.drawable.rt_ic_more,editing?"Done":"Edit",()->{editing=!editing;render();}));
        FrameLayout.LayoutParams ap=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);ap.topMargin=u.m(872);page.addView(actions,ap);

        LinearLayout foot=u.column();
        if(offersGym()){
            TextView gym=gym();LinearLayout.LayoutParams gp=Ui.wrap();gp.leftMargin=-gym.getPaddingLeft();foot.addView(gym,gp);
        }
        LinearLayout name=u.row();name.addView(u.glyph(R.drawable.ic_logo,TEXT,36));name.addView(u.space(12));name.addView(u.text("Pelotonal",sp(24),TEXT,SEMIBOLD));foot.addView(name,Ui.wrap());
        FrameLayout.LayoutParams fp=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.START);fp.leftMargin=u.m(Studio.EDGE);fp.bottomMargin=u.m(50);page.addView(foot,fp);
        ImageView moon=u.round(R.drawable.ic_moon,"Turn the screen off",96,ScreenSleep::now);
        FrameLayout.LayoutParams mp=new FrameLayout.LayoutParams(u.m(96),u.m(96),Gravity.BOTTOM|Gravity.END);mp.rightMargin=u.m(Studio.EDGE);mp.bottomMargin=u.m(44);page.addView(moon,mp);
    }
    /** The time or the date, which keep themselves right while the picker waits. */
    private void clock(String twelve,String full,float size,String weight,int color,float spacing,float top){
        TextClock c=new TextClock(activity);c.setFormat12Hour(twelve);c.setFormat24Hour(full);
        c.setTextSize(sp(size));c.setTextColor(color);c.setTypeface(face(weight));c.setLetterSpacing(spacing);c.setFontFeatureSettings("tnum");c.setIncludeFontPadding(false);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);p.topMargin=u.m(top);page.addView(c,p);
    }
    private TextView centred(String words,float size,String weight,int color,float top){
        TextView t=u.text(words,sp(size),color,weight);FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);p.topMargin=u.m(top);page.addView(t,p);return t;
    }
    /** A round button with its name under it. */
    private View action(int icon,String name,Runnable run){
        LinearLayout c=u.column();c.setGravity(Gravity.CENTER_HORIZONTAL);
        FrameLayout circle=new FrameLayout(activity);circle.setBackground(u.oval(0xff2c2c2e));circle.addView(u.glyph(icon,TEXT,38),new FrameLayout.LayoutParams(u.m(38),u.m(38),Gravity.CENTER));
        c.addView(circle,Ui.lp(u.m(88),u.m(88)));c.addView(u.space(12));c.addView(u.text(name,sp(22),0xffd1d1d6,MEDIUM),Ui.wrap());
        c.setContentDescription(name.equals("Edit")?"Edit profiles":name);u.tappable(c,24,run);c.setLayoutParams(Ui.lp(u.m(200),-2));return c;
    }
    /** The people: four large pictures on one line, six smaller ones, and further lines to scroll to beyond that. */
    private void people(RiderProfiles profiles,List<String> ids){
        int n=ids.size(),across=n<=4?n:Math.min(n,6),size=n<=4?220:168,cell=n<=4?340:280;
        LinearLayout lines=u.column();lines.setGravity(Gravity.CENTER_HORIZONTAL);LinearLayout line=null;
        for(int i=0;i<n;i++){
            if(i%across==0){line=u.row();line.setGravity(Gravity.TOP);LinearLayout.LayoutParams lp=Ui.wrap();if(i>0)lp.topMargin=u.m(24);lines.addView(line,lp);}
            line.addView(person(profiles.all.get(ids.get(i)),size,cell),Ui.lp(u.m(cell),-2));
        }
        if(n<=across){FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);p.topMargin=u.m(520);page.addView(lines,p);}
        else{
            ScrollView scroll=new ScrollView(activity);scroll.setVerticalScrollBarEnabled(false);scroll.addView(lines,new FrameLayout.LayoutParams(-1,-2));
            FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,u.m(330));p.topMargin=u.m(520);page.addView(scroll,p);
        }
        int lit=Math.min(n,across);int[] colors=new int[lit];float[] x=new float[lit];
        for(int i=0;i<lit;i++){colors[i]=riderColor(ids.get(i));x[i]=960+(i-(lit-1)/2f)*cell;}
        glow.set(colors,x,640,Math.max(300,620-60*(lit-1)),520);
    }
    private View person(RiderProfiles.Profile profile,int size,int wide){
        LinearLayout cell=u.column();cell.setPadding(0,u.m(10),0,u.m(14));cell.setGravity(Gravity.CENTER_HORIZONTAL);
        TextView face=u.avatar(profile.id,Math.round(size/1.5f));cell.addView(face);cell.addView(u.space(20));
        TextView name=u.text(profile.name,sp(30),TEXT,SEMIBOLD);name.setGravity(Gravity.CENTER);name.setPadding(u.m(8),0,u.m(8),0);
        // A long name gets smaller, down to 80 percent, and then has a second line. It's never cut off.
        float room=u.m(wide-16)/name.getPaint().measureText(profile.name);if(room<1)name.setTextSize(sp(30*Math.max(.8f,room*.99f)));
        cell.addView(name,new LinearLayout.LayoutParams(-1,-2));
        if(editing){
            cell.addView(u.space(6));cell.addView(u.caption(profile.hidden?"Hidden":Household.syncs(profile.id)?"Household":HomeServer.holds(profile.id)?"My Gym":"On this bike"),Ui.wrap());
            if(profile.hidden){face.setAlpha(.4f);name.setAlpha(.6f);}
        }
        cell.setContentDescription((editing?"Edit ":"Ride as ")+profile.name+(profile.hidden?", hidden":""));
        u.tappable(cell,24,()->{
            if(editing)edit(profile);
            else pick(profile.id);
        });
        return cell;
    }
    /** Nobody yet: the first start of a new gym. */
    private void welcome(){
        glow.set(new int[]{RiderProfiles.COLORS[3],RiderProfiles.COLORS[0]},new float[]{790,1130},640,620,520);
        ImageView mark=u.glyph(R.drawable.ic_logo,TEXT,120);FrameLayout.LayoutParams mp=new FrameLayout.LayoutParams(u.m(120),u.m(120),Gravity.TOP|Gravity.CENTER_HORIZONTAL);mp.topMargin=u.m(270);page.addView(mark,mp);
        TextView title=centred("Create Your First Profile",62,TITLE,TEXT,430);title.setAccessibilityHeading(true);
        LinearLayout answers=u.column();answers.setGravity(Gravity.CENTER_HORIZONTAL);
        answers.addView(u.button("Add Profile",R.drawable.rt_ic_add,Style.LIGHT,()->edit(null)),Ui.lp(u.m(420),u.m(92)));
        if(CloudSync.get(activity).canRestore()){
            answers.addView(u.space(20));
            answers.addView(u.button("Restore from iCloud",0,Style.SECONDARY,()->{Household.restoreOriginal(activity);CloudSync.get(activity).requestSync();render();}),Ui.lp(u.m(420),u.m(84)));
        }
        if(offersGym()){answers.addView(u.space(20));answers.addView(gym(),Ui.wrap());}
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);p.topMargin=u.m(580);page.addView(answers,p);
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
        boolean linked=Household.syncs(id);
        if(!adding && HomeServer.holds(id)){
            Ui.Sheet told=u.sheet(profile.name,"Change the name, color and picture on My Gym’s page or on "+profile.name+"’s iPhone. Every machine follows.");
            LinearLayout.LayoutParams at=Ui.lp(u.m(132),u.m(132));at.gravity=Gravity.CENTER_HORIZONTAL;at.bottomMargin=u.m(26);((LinearLayout)told.body.getParent()).addView(u.avatar(id,88),0,at);
            hiding(told,profile);told.action("OK",Style.PRIMARY,null,true).show();return;
        }
        Ui.Sheet sheet=u.sheet(adding?"Add Profile":"Edit Profile",
                linked?"Name and color changes apply on this bike.":"Rides and settings stay on this bike.");
        // The colour as it is: one of the eight, or (from the server) one of its own, which none of the swatches is.
        int[] color={adding?profiles.all.size()%RiderProfiles.COLOR_COUNT:profile.exact==0 || RiderProfiles.close(profile.tint(),RiderProfiles.COLORS[profile.color])?profile.color:-1};
        final int before=color[0];
        FrameLayout face=new FrameLayout(activity);LinearLayout.LayoutParams fp=Ui.lp(u.m(132),u.m(132));fp.gravity=Gravity.CENTER_HORIZONTAL;fp.topMargin=u.m(30);sheet.body.addView(face,fp);
        TextView letter=u.text("",sp(132*.42f),TEXT,TITLE);letter.setGravity(Gravity.CENTER);face.addView(letter,new FrameLayout.LayoutParams(-1,-1));
        EditText name=u.input("Name");
        name.setContentDescription("Profile name");
        name.setInputType(android.text.InputType.TYPE_CLASS_TEXT | android.text.InputType.TYPE_TEXT_FLAG_CAP_WORDS |
                android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        name.setSingleLine(true);
        name.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_DONE);
        if(!adding){name.setText(profile.name);name.setSelection(name.length());}
        sheet.body.addView(u.space(28));
        sheet.body.addView(name);java.util.function.Consumer<String> wrong=u.wrong(sheet.body,name);
        sheet.body.addView(u.space(22));
        LinearLayout swatches=u.row();swatches.setGravity(Gravity.CENTER);
        Runnable repaint=()->{
            for(int i=0;i<swatches.getChildCount();i++){
                FrameLayout option=(FrameLayout)swatches.getChildAt(i);boolean on=SHOWN[i]==color[0];
                option.setSelected(on);option.getChildAt(0).setVisibility(on?View.VISIBLE:View.INVISIBLE);
            }
            android.graphics.drawable.Drawable photo=adding?null:RiderPhotos.circle(activity,id,u.m(132));int tint=color[0]<0?profile.tint():RiderProfiles.COLORS[color[0]];
            Ui.initials(letter,photo!=null?"":name.getText().toString(),u.m(132));
            letter.setTextColor(ink(tint));letter.setBackground(photo!=null?photo:u.oval(tint));
        };
        for(int index:SHOWN){
            FrameLayout option=new FrameLayout(activity);
            option.setContentDescription(RiderProfiles.COLOR_NAMES[index]);
            View ring=new View(activity);GradientDrawable line=u.oval(0);line.setStroke(u.m(4),TEXT);ring.setBackground(line);option.addView(ring,new FrameLayout.LayoutParams(u.m(68),u.m(68),Gravity.CENTER));
            View dot=new View(activity);dot.setBackground(u.oval(RiderProfiles.COLORS[index]));option.addView(dot,new FrameLayout.LayoutParams(u.m(50),u.m(50),Gravity.CENTER));
            u.tappable(option,28,()->{color[0]=index;repaint.run();});
            swatches.addView(option,new LinearLayout.LayoutParams(0,u.m(84),1));
        }
        name.addTextChangedListener(new android.text.TextWatcher(){
            public void beforeTextChanged(CharSequence s,int a,int b,int c){}
            public void onTextChanged(CharSequence s,int a,int b,int c){}
            public void afterTextChanged(android.text.Editable e){repaint.run();}
        });
        repaint.run();
        sheet.body.addView(swatches,Ui.lp(-1,-2));
        int[] slot={adding?RiderProfiles.NO_SLOT:profile.slot};
        if(!linked && (profiles.slotAvailable(0,id) || profiles.slotAvailable(1,id))){
            LinearLayout slots=u.row();
            slots.addView(u.text("Apple Watch",T_SUBHEAD,TEXT,MEDIUM),Ui.weight(1));
            for(int i=-1;i<=1;i++){
                if(i>=0 && !profiles.slotAvailable(i,id))continue;
                final int choice=i;
                slots.addView(u.space(28));
                TextView button=u.chip(i<0?"Off":Integer.toString(i+1),slot[0]==i,()->{
                    slot[0]=choice;
                    for(int n=0;n<slots.getChildCount();n++){
                        View v=slots.getChildAt(n);
                        if(v.getTag() instanceof Integer)u.selectChip((TextView)v, v.getTag().equals(choice));
                    }
                });
                button.setTag(i);button.setContentDescription(i<0?"No Apple Watch":watch(i));
                slots.addView(button);
            }
            sheet.body.addView(u.space(16));
            sheet.body.addView(slots);
            sheet.body.addView(u.caption("The number this rider’s Watch has in My Gym."));
        }
        if(!adding)hiding(sheet,profile);
        Runnable save=()->{
            try{
                // An untouched colour stays exactly what it was, also when it isn't one of the eight.
                boolean same=!adding && color[0]==before;
                RiderProfiles.Profile changed=new RiderProfiles.Profile(id,name.getText().toString(),same?profile.color:color[0],slot[0],!adding && profile.hidden,adding?null:profile.gymKey,same?profile.exact:0);
                if(!house.saveProfiles(Household.profiles().with(changed))){
                    wrong.accept("Couldn’t save this profile");
                    return;
                }
                if(!adding && profile.slot!=changed.slot){
                    house.setHealthMaxHeart(id,0);
                    RideService ride=RideService.running;
                    if(ride!=null && id.equals(ride.rider))ride.chooseRider(id);
                }
                sheet.close(()->{if(adding)pick(id);else render();});
            }catch(IllegalArgumentException error){
                wrong.accept(error.getMessage());
                name.requestFocus();
            }
        };
        name.setOnEditorActionListener((v,action,event)->{
            if(action!=android.view.inputmethod.EditorInfo.IME_ACTION_DONE)return false;
            save.run();
            return true;
        });
        sheet.action("Cancel",Style.GHOST,null,true).action(adding?"Create Profile":"Save",Style.PRIMARY,save,false).show(560);
    }

    /** Who stands under "Who's riding?" is this bike's own choice, also for people whose name comes from My Gym. Whoever rides now stays. */
    private void hiding(Ui.Sheet sheet,RiderProfiles.Profile profile){
        if(profile.id.equals(Household.current(house.prefs)))return;
        sheet.leading(profile.hidden?"Show on This Bike":"Hide on This Bike",Style.SECONDARY,()->{
            RiderProfiles.Profile now=Household.profiles().all.get(profile.id); // My Gym may have sent a new name since
            if(now!=null && !now.id.equals(Household.current(house.prefs)) && house.saveProfiles(Household.profiles().with(now.with(now.slot,!profile.hidden,now.gymKey))))render();
            else u.note(activity,"Couldn’t change this profile");
        });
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
        Ui.Sheet sheet=u.sheet("Switch Rider",null);
        sheet.body.addView(u.space(20));
        List<View> rows=new java.util.ArrayList<>();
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
            rows.add(row);
        }
        u.rows(sheet.body,rows.toArray(new View[0]));
        sheet.action("Cancel",Style.GHOST,null,true).show(500);
        if(shown!=null)shown.shown(sheet);
    }

    static View banner(Activity a,Ui u,FrameLayout parent,int topDp,RideService ride,long ms,SheetShown shown){
        View old=parent.findViewWithTag("rider-banner");if(old!=null)parent.removeView(old);
        if(ms<=0 || ride==null)return null;
        String name=ride.rider;
        LinearLayout card=Ui.raised(u.row());card.setTag("rider-banner");card.setClickable(true);card.setBackground(u.note(200));
        card.setPadding(u.m(16),u.m(2),u.m(2),u.m(2));card.addView(u.avatar(name,40));card.addView(u.space(18));
        TextView identity=u.riderLabel(name,sp(25));identity.setMaxWidth(u.m(560));
        identity.setText((ride.autoResumed?"Resumed · ":"Riding as ")+riderName(name));card.addView(identity);card.addView(u.space(28));
        Runnable hide=()->{
            if(card.getParent()==null)return;if(!Ui.motion()){parent.removeView(card);return;}
            boolean low=(((FrameLayout.LayoutParams)card.getLayoutParams()).gravity&Gravity.VERTICAL_GRAVITY_MASK)==Gravity.BOTTOM;
            card.animate().alpha(0f).translationY(u.dp(low?16:-16)).setDuration(220).withEndAction(()->parent.removeView(card)).start();
        };
        if(Household.riders().size()>1){
            Runnable change=()->switchRider(a,u,ride,()->banner(a,u,parent,topDp,ride,4000,shown),shown);
            TextView other=u.button("Switch Rider",0,Style.SECONDARY,change);other.setMinHeight(u.m(64));other.setMinimumHeight(u.m(64));
            other.setClickable(false);other.setFocusable(false);other.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            FrameLayout reach=new FrameLayout(a);reach.setContentDescription("Switch Rider");reach.addView(other,new FrameLayout.LayoutParams(-2,u.m(64),Gravity.CENTER)); // 84 px for the finger of somebody who rides
            card.addView(u.tappable(reach,200,change),Ui.lp(-2,u.m(84)));
        }
        ImageView close=u.iconButton(R.drawable.ic_close,"Dismiss",56,0,SECONDARY,hide);int in=u.m(27);close.setPadding(in,in,in,in);card.addView(close);
        FrameLayout.LayoutParams lp=new FrameLayout.LayoutParams(-2,-2,Gravity.TOP|Gravity.CENTER_HORIZONTAL);lp.topMargin=u.dp(topDp)+u.m(4);parent.addView(card,lp);
        boolean top=!(a instanceof MainActivity) || ((MainActivity)a).placeNote(card); // a page of the shell has its own buttons up there
        if(Ui.motion()){card.setAlpha(0f);card.setTranslationY(u.dp(top?-40:40));card.animate().alpha(1f).translationY(0).setInterpolator(Ui.EASE).setDuration(260).start();}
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
                "The ride moves from "+riderName(from)+" to "+riderName(to)+".\nHeart rate starts over.");
        return s.action("Cancel",Style.SECONDARY,null,true)
            .action("Switch Rider",Style.PRIMARY,()->{if(from.equals(ride.rider) && session.equals(ride.sessionId) && ride.switchRiderOfRide(to) && done!=null)done.run();},true).show();
    }
}
