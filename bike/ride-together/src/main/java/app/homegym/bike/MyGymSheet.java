package app.homegym.bike;

import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * "My Gym", from the Control Center: the machines of this home as they stand on the gym's own page, or the address and the code that
 * connect this bike to them. One panel of one size, so that it stands still when the code turns into the machines.
 */
final class MyGymSheet {
    private static final int WIDE=ScenicScreen.BESIDE, HIGH=800, SIDE=60, IN=WIDE-2*SIDE, LINK=84, FOOT=30;
    private static final String BIKE=HomeClient.KIND;
    private enum Page {CODE, CERTIFICATE, MACHINES}

    private final MainActivity a;private final Ui u;private final HomeServer server;private final Ui.Sheet s;
    private final FrameLayout page;private Page shown;
    // The code page's
    private Digits digits;private TextView told;private View keys;private String code="",trouble="",number="";private boolean sending;
    // The machines'
    private FrameLayout state;private String seen="";

    static void show(MainActivity a){
        HomeServer server=HomeServer.get(a);
        if(!server.connected() && a.riding()){a.notice("Finish the ride to connect My Gym");return;}
        if(server.connected() || !server.address().isEmpty())new MyGymSheet(a,server);
        else ask(a.u,server,"Connect My Gym","Type the address that My Gym shows beside the code.","Continue",()->new MyGymSheet(a,server));
    }
    private MyGymSheet(MainActivity a,HomeServer server){
        this.a=a;this.server=server;u=a.u;s=u.panel(Gravity.CENTER,.94f).wide(WIDE);
        page=new FrameLayout(a);s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        Runnable changed=this::refresh;server.listen(changed);s.dialog.setOnDismissListener(d->server.stopListening(changed));
        refresh();s.show();
        if(server.connected())server.request();else server.knock();
    }
    private void refresh(){
        Page now=server.connected()?Page.MACHINES:Page.CODE;
        if(server.state()==HomeLink.State.UNTRUSTED && (now==Page.CODE || !server.check().isEmpty()))now=Page.CERTIFICATE;
        if(now!=shown || now==Page.CERTIFICATE && !server.check().equals(number)){
            boolean moved=shown!=null;shown=now;page.removeAllViews();page.setMinimumHeight(u.m(HIGH));seen="";
            if(now==Page.MACHINES)machines(moved);else if(now==Page.CODE)code();else certificate(number=server.check());
        }
        if(now==Page.MACHINES)stand(false);else if(now==Page.CODE)say();
    }
    /** The title, a line under it that may change, and the way out. */
    private void head(String title){
        TextView t=u.title(title);t.setTextSize(sp(44));u.at(page,t,SIDE,50,-2,-2);
        u.end(page,u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->s.close(null)),SIDE,40,84,84);
    }
    /** A quiet link at the foot, as tall as every target during a ride: a connected bike opens this panel then too. */
    private TextView foot(String label,Runnable action){
        TextView link=u.quietLink(label,action);link.setMinHeight(u.m(LINK));link.setGravity(Gravity.CENTER_VERTICAL);
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.START);at.leftMargin=u.m(SIDE)-link.getPaddingLeft();at.bottomMargin=u.m(FOOT);
        page.addView(link,at);return link;
    }
    private TextView words(CharSequence words,float px,int color,String face,float x,float y,float w){
        TextView t=u.text(words,sp(px),color,face);t.setLineSpacing(u.m(px*.2f),1f);return u.at(page,t,x,y,w,-2);
    }

    // ---------------------------------------------------------------- The code
    private void code(){
        boolean again=server.state()==HomeLink.State.ENDED;code="";sending=false;
        head(again?"Connect Again":"My Gym");
        words(server.ask(),26,SECONDARY,REGULAR,SIDE,128,600);
        u.at(page,new Stand(u,drawing(BIKE),light(BIKE),.8f,!again),SIDE,236,622,228);
        digits=u.at(page,new Digits(u),SIDE-2,492,640,112);
        told=words("",26,WARN,MEDIUM,SIDE,624,680);addressLink();
        keys=u.at(page,pad(),WIDE-SIDE-KEYS,160,KEYS,-2);
    }
    /** Where the bike looks for My Gym; a tap changes it. */
    private void addressLink(){
        String at=server.address().replace("https://","");foot("Address · "+at,this::address).setContentDescription("Address of My Gym, "+at);
    }
    private static final int KEY=128, KEYS=3*KEY+2*28;
    /** The digits as a phone has them: large round keys that a hand finds without looking twice. */
    private View pad(){
        LinearLayout all=u.column();
        for(int line=0;line<4;line++){
            LinearLayout r=u.row();
            for(int i=0;i<3;i++){
                if(i>0)r.addView(u.space(28));
                int n=line*3+i+1;View key;
                if(n==10)key=new View(a);
                else if(n==12){
                    ImageView back=new ImageView(a);back.setImageDrawable(u.icon(R.drawable.ic_backspace,TEXT));back.setScaleType(ImageView.ScaleType.FIT_CENTER);int p=u.m(44);back.setPadding(p,p,p,p);
                    back.setContentDescription("Delete a digit");key=u.tappable(back,200,()->type(""));
                }else{
                    String digit=n==11?"0":Integer.toString(n);
                    TextView t=u.number(digit,sp(46));t.setGravity(Gravity.CENTER);t.setBackground(u.oval(RAISED));key=u.tappable(t,200,()->type(digit));
                }
                r.addView(key,Ui.lp(u.m(KEY),u.m(KEY)));
            }
            all.addView(r,Ui.wrap());if(line<3)all.addView(u.space(20));
        }
        return all;
    }
    /** One more digit, or one less for "". The eighth sends the code. */
    private void type(String digit){
        if(sending)return;
        trouble="";
        if(digit.isEmpty())code=code.isEmpty()?"":code.substring(0,code.length()-1);
        else if(code.length()<8)code+=digit;
        digits.set(code);
        if(code.length()==8){
            sending=true;
            server.pair(code,this::answered,home->{if(s.dialog.isShowing())riders(home,new LinkedHashMap<>());});
        }
        say();
    }
    /** {@code said}: why the code didn't connect this bike, or null. */
    private void answered(String said){
        if(!s.dialog.isShowing() || shown!=Page.CODE)return;
        sending=false;trouble=said==null?"":said;
        if(said!=null){code="";digits.wrong();}
        say();
    }
    /** What happens with the code, or that nobody is there to take it. */
    private void say(){
        boolean away=!sending && trouble.isEmpty() && server.away();
        MainActivity.setText(told,sending?"Connecting…":away?"My Gym doesn’t answer at this address":trouble);
        told.setTextColor(sending?TERTIARY:WARN);Ui.enable(keys,!sending);
    }
    private void address(){
        if(!sending)ask(u,server,"Address","Where My Gym answers on this Wi-Fi","Save",()->{shown=null;trouble="";refresh();});
    }
    private static void ask(Ui u,HomeServer server,String title,String why,String go,Runnable done){
        Ui.Sheet ask=u.sheet(title,why);
        EditText at=u.input("gym.example.org");at.setText(server.address().replace("https://",""));at.setSelection(at.length());at.setContentDescription("Address of My Gym");
        at.setInputType(InputType.TYPE_CLASS_TEXT|InputType.TYPE_TEXT_VARIATION_URI|InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);at.setImeOptions(EditorInfo.IME_ACTION_DONE);
        ask.body.addView(u.space(28));ask.body.addView(at);java.util.function.Consumer<String> wrong=u.wrong(ask.body,at);
        Runnable save=()->{
            try{server.address(at.getText().toString());ask.close(done);}
            catch(IllegalArgumentException odd){wrong.accept("Enter an address like gym.example.org or 10.0.0.20:8443");}
        };
        at.setOnEditorActionListener((v,action,e)->{if(action!=EditorInfo.IME_ACTION_DONE)return false;save.run();return true;});
        ask.action("Cancel",Style.SECONDARY,null,true).action(go,Style.PRIMARY,save,false).show();
    }
    /** Eight places for the code, in two groups of four as the phone shows it. */
    private static final class Digits extends View {
        private static final int BOX=66, HIGH=108, GAP=10, GROUP=34;
        private final Ui u;private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private String code="";
        Digits(Ui u){super(u.context);this.u=u;paint.setTypeface(face(NUMBER));paint.setFontFeatureSettings("tnum");paint.setTextAlign(Paint.Align.CENTER);paint.setTextSize(u.m(66));set("");}
        void set(String now){code=now;setContentDescription("Code, "+now.length()+" of 8 digits");invalidate();}
        void wrong(){
            set("");if(!Ui.motion())return;
            android.animation.ObjectAnimator shake=android.animation.ObjectAnimator.ofFloat(this,TRANSLATION_X,0,u.m(22),-u.m(18),u.m(12),-u.m(6),0);shake.setDuration(380);shake.start();
        }
        @Override protected void onDraw(Canvas c){
            float edge=u.m(2),round=u.m(18);
            for(int i=0;i<8;i++){
                float x=edge+u.m(i*(BOX+GAP)+(i>3?GROUP-GAP:0)),w=u.m(BOX),h=u.m(HIGH);
                paint.setStyle(Paint.Style.FILL);paint.setColor(RAISED);c.drawRoundRect(x,edge,x+w,edge+h,round,round,paint);
                if(i==code.length()){paint.setStyle(Paint.Style.STROKE);paint.setStrokeWidth(u.m(3));paint.setColor(TERTIARY);c.drawRoundRect(x,edge,x+w,edge+h,round,round,paint);paint.setStyle(Paint.Style.FILL);}
                if(i<code.length()){paint.setColor(TEXT);c.drawText(code,i,i+1,x+w/2,edge+h/2+u.m(24),paint);}
            }
        }
    }

    // ---------------------------------------------------------------- A certificate nobody has accepted yet
    private void certificate(String check){
        if(check.isEmpty()){
            head("My Gym");
            words("This bike doesn’t trust My Gym’s certificate.",38,TEXT,TITLE,SIDE,190,600);
            words("Something answers at this address, but the bike can’t tell if it’s My Gym. Nothing was sent.",26,SECONDARY,REGULAR,SIDE,314,640);
            u.at(page,u.button("Try Again",0,Style.SECONDARY,server::knock),SIDE,466,240,76);addressLink();
            Stand lock=new Stand(u,R.drawable.ic_lock,GOLD,.42f,true);u.at(page,lock,WIDE-SIDE-480,170,480,HIGH-170-SIDE);return;
        }
        boolean again=server.swapped();
        head(again?"Is This Still My Gym?":"Is This My Gym?");
        words(again?"It shows another certificate than the one you accepted. Compare its number with the one beside the code in My Gym.":
            "Compare this number with the one beside the code in My Gym.",28,SECONDARY,REGULAR,SIDE,132,again?1000:900);
        TextView number=u.number(check,sp(132));number.setLetterSpacing(-.02f);number.setContentDescription("Check number "+check);
        number.setGravity(Gravity.CENTER);u.at(page,number,SIDE,276,IN,180);
        LinearLayout answers=u.row();answers.setGravity(Gravity.CENTER);
        answers.addView(u.button("Not the Same",0,Style.SECONDARY,()->{if(server.connected())s.close(null);else address();}),Ui.lp(u.m(300),u.m(84)));answers.addView(u.space(20));
        answers.addView(u.button("It’s the Same",0,Style.PRIMARY,server::accept),Ui.lp(u.m(300),u.m(84)));
        u.at(page,answers,SIDE,528,IN,84);
        if(!server.connected())addressLink();
        TextView quiet=words("Until then the bike sends nothing.",23,TERTIARY,REGULAR,0,0,-2);
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-2,u.m(LINK),Gravity.BOTTOM|Gravity.END);at.rightMargin=u.m(SIDE);at.bottomMargin=u.m(FOOT);quiet.setGravity(Gravity.CENTER_VERTICAL);quiet.setLayoutParams(at);
    }

    // ---------------------------------------------------------------- Who is who
    /** This bike already has riders, and the home has people it doesn't know. {@code chosen}: a person's key and the rider they are here. */
    private void riders(HomeServer.Welcome home,Map<String,String> chosen){
        Ui.Sheet ask=u.sheet("Connect Riders","Is one of them on this bike already? Then their rides go to My Gym.");
        ask.body.addView(u.space(24));List<View> rows=new ArrayList<>();
        for(HomeAnswer.Person person:home.newcomers){
            String mine=chosen.get(person.key);LinearLayout end=u.row();
            end.addView(u.rowValue(mine==null?"New on this bike":riderName(mine)));end.addView(u.space(14));end.addView(u.glyph(R.drawable.ic_chevron,FAINT,28));
            rows.add(u.listRow(person.name,null,end,()->ask.close(()->who(home,person,chosen))));
        }
        u.rows(ask.body,rows.toArray(new View[0]));
        ask.action("Cancel",Style.SECONDARY,()->answered("Not connected. Get a new code in My Gym."),true)
            .action("Connect",Style.PRIMARY,()->{server.enter(home,chosen);answered(null);},true).show(820);
        ask.dialog.setCancelable(false);
    }
    private void who(HomeServer.Welcome home,HomeAnswer.Person person,Map<String,String> chosen){
        Ui.Sheet ask=u.sheet("Who Is "+person.name+"?",null);ask.body.addView(u.space(24));
        String now=chosen.get(person.key);List<View> rows=new ArrayList<>();
        rows.add(u.listRow("New on This Bike",null,u.chosen(now==null),()->{chosen.remove(person.key);ask.close(()->riders(home,chosen));}));
        for(RiderProfiles.Profile rider:home.strangers){
            if(chosen.containsValue(rider.id) && !rider.id.equals(now))continue;
            rows.add(u.listRow(rider.name,null,u.chosen(rider.id.equals(now)),()->{chosen.put(person.key,rider.id);ask.close(()->riders(home,chosen));}));
        }
        u.rows(ask.body,rows.toArray(new View[0]));
        ask.action("Back",Style.SECONDARY,()->riders(home,chosen),true).show(740);ask.dialog.setCancelable(false);
    }

    // ---------------------------------------------------------------- The machines
    private void machines(boolean moved){
        head("My Gym");state=u.at(page,new FrameLayout(a),SIDE,112,IN,40);foot("Disconnect This Bike",this::disconnect).setTextColor(DANGER);stand(moved);
    }
    /** How the connection stands, and each machine with its light. Only what changed is built again. */
    private void stand(boolean moved){
        String more=server.more();List<HomeAnswer.Machine> all=server.machines();boolean current=server.current();
        StringBuilder key=new StringBuilder(server.words()).append(more).append(current);for(HomeAnswer.Machine m:all)key.append('\n').append(m.kind).append(m.name).append(m.line);
        if(key.toString().equals(seen))return;seen=key.toString();
        state.removeAllViews();
        state.addView(u.status(more.isEmpty()?GOOD:WARN,server.words()+(more.isEmpty()?"":" · "+more)));
        View old=page.findViewWithTag("machines");if(old!=null)page.removeView(old);
        LinearLayout tiles=u.column();tiles.setTag("machines");tiles.setClipChildren(false);page.setClipChildren(false); // while they rise into their place
        // Two rows of three still stand in the panel without scrolling; of a third one, enough shows to look for it.
        int n=all.size(),across=n<3?Math.max(1,n):3,gap=24,wide=(IN-gap*(across-1))/across,high=n<3?396:n==3?372:214;LinearLayout line=null;
        for(int i=0;i<n;i++){
            if(i%across==0){line=u.row();line.setGravity(Gravity.TOP);if(i>0)tiles.addView(u.space(gap));tiles.addView(line,Ui.wrap());}else line.addView(u.space(gap));
            line.addView(tile(all.get(i),wide,high,current),Ui.lp(u.m(wide),-2));
        }
        FrameLayout.LayoutParams at=new FrameLayout.LayoutParams(-1,-2);at.leftMargin=u.m(SIDE);at.topMargin=u.m(184);at.bottomMargin=u.m(FOOT+LINK+8);page.addView(tiles,at);
        if(moved && n>0)u.stagger((ViewGroup)tiles.getChildAt(0),80,70);
    }
    private View tile(HomeAnswer.Machine m,int wide,int high,boolean current){
        LinearLayout t=u.column();t.addView(new Stand(u,drawing(m.kind),light(m.kind),.74f,current && !m.gone()),Ui.lp(u.m(wide),u.m(high)));t.addView(u.space(20));
        TextView name=u.text(m.name,sp(30),TEXT,TITLE);name.setSingleLine(true);name.setEllipsize(android.text.TextUtils.TruncateAt.END);t.addView(name);
        if(current && !m.line.isEmpty()){
            TextView line=u.text(m.line,sp(23),TERTIARY,MEDIUM);line.setSingleLine(true);line.setEllipsize(android.text.TextUtils.TruncateAt.END);if(m.ready())u.dotted(line,GOOD);
            t.addView(u.space(8));t.addView(line);
        }
        return t;
    }
    private void disconnect(){
        u.sheet("Disconnect This Bike?","Your rides, names, colors and pictures stay on this bike. New rides wait here until you connect it again.")
            .action("Cancel",Style.SECONDARY,null,true).action("Disconnect",Style.DANGER,()->s.close(server::disconnect),true).show();
    }
    private static int drawing(String kind){
        switch(kind){
            case "tonal":return R.drawable.gym_tonal;case BIKE:return R.drawable.gym_peloton_bike;case "walking-pad":return R.drawable.gym_walking_pad;
            case "treadmill":return R.drawable.gym_treadmill;case "rower":return R.drawable.gym_rower;case "mirror":return R.drawable.gym_mirror;
            case "elliptical":return R.drawable.gym_elliptical;default:return R.drawable.gym_other;
        }
    }
    /** The light behind each kind, the same on every device. */
    private static int light(String kind){
        switch(kind){
            case "tonal":return GOLD;case BIKE:return BLUE;case "walking-pad":case "treadmill":return 0xff38ef97;
            case "rower":return 0xfffe8498;case "mirror":return 0xff9878ff;case "elliptical":return ORANGE;default:return 0xff8e8e96;
        }
    }

    /** A machine on the floor before its light, which goes out while nobody knows how it stands. */
    private static final class Stand extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG|Paint.DITHER_FLAG);private final Drawable drawing;private final int color;private final float share,radius,glow;
        private Shader light,floor;
        /** {@code share}: how much of the height the drawing takes. */
        Stand(Ui u,int drawing,int color,float share,boolean lit){
            super(u.context);this.drawing=u.context.getDrawable(drawing).mutate();this.color=color;this.share=share;radius=u.m(R_TILE);glow=lit?1:.3f;
            if(!lit)this.drawing.setAlpha(130);setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }
        @Override protected void onSizeChanged(int w,int h,int ow,int oh){
            Matrix place=new Matrix();place.setScale(w*.62f,h*.62f);place.postTranslate(w*.5f,h*.56f);
            light=new RadialGradient(0,0,1,new int[]{alpha(color,.42f*glow),alpha(color,.17f*glow),alpha(color,0)},new float[]{0,.48f,1},Shader.TileMode.CLAMP);light.setLocalMatrix(place);
            floor=new LinearGradient(0,0,w,0,new int[]{0x006b7080,0xff6b7080,0xff6b7080,0x006b7080},new float[]{0,.3f,.7f,1},Shader.TileMode.CLAMP);
            int high=Math.round(h*share),wide=Math.round(high*(float)drawing.getIntrinsicWidth()/drawing.getIntrinsicHeight());
            drawing.setBounds((w-wide)/2,(h-high)/2,(w+wide)/2,(h+high)/2);
        }
        @Override protected void onDraw(Canvas c){
            float w=getWidth(),h=getHeight();
            paint.setShader(null);paint.setColor(0xff121216);c.drawRoundRect(0,0,w,h,radius,radius,paint);
            paint.setShader(light);c.drawRoundRect(0,0,w,h,radius,radius,paint);
            float y=Math.round(h/2+.42f*share*h);paint.setShader(floor);if(share>.5f)c.drawRect(0,y,w,y+1,paint);
            drawing.draw(c);
        }
    }
}
