package app.homegym;

import android.annotation.SuppressLint;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONException;
import org.json.JSONObject;

import java.util.List;

import static app.homegym.GymScreen.place;

/** Friends in other homes: what they did, a cheer for it, and their workouts to try. Off until the person in front turns it on. */
@SuppressLint("ViewConstructor")
final class FriendsPage extends FrameLayout {
    static final boolean HERE=false;                       // taken out for now, like in the server (gym/friends.py)
    private enum Part {FEED,ADD,SETTINGS}
    private static final int TOP=176,ROW=96,FACE=72,TEXT=136,SOON_MS=2000,LATER_MS=15000,STEP=15;
    private static final String PUBLIC="What you share is public: anybody on the internet can see it, under your nickname. It says what you did, how long it took, the total and your new bests. The name of your profile, your heart rate and your weights stay here. The public servers that pass it on see the internet address of your home, as every website does.";
    private final MainActivity a;
    private final Household.Member who;
    private final int accent;
    private final Runnable again=this::look;
    private Part part=Part.FEED;
    private ScrollView scroll;
    private FrameLayout body;
    private Friends now;
    private String why="",drawn="",nickname="",theirs="";
    private boolean workouts,rides,busy,first=true;        // workouts, rides: chosen before it is turned on
    private int shown=STEP,question;

    static void open(MainActivity a) {
        if(!HERE || !a.household() || a.primary==null || a.guestHere())return;
        FriendsPage page=new FriendsPage(a);
        a.reset(page::back);
        place(a.stage,page,0,0,1080,1920);
        a.clock();
    }
    private FriendsPage(MainActivity a) {
        super(a);
        this.a=a;who=a.primary;accent=a.accent();
        now=FriendsDesk.known(who.uid);
        setBackgroundColor(Look.GROUND);
        render();
    }
    private void back(){if(part==Part.FEED)a.home();else go(Part.FEED);}
    private void go(Part next){part=next;drawn="";render();}

    // ---------------------------------------------------------------- the home server

    @Override protected void onAttachedToWindow(){super.onAttachedToWindow();look();}
    @Override protected void onDetachedFromWindow(){question++;removeCallbacks(again);super.onDetachedFromWindow();}
    private void look() {
        int mine=++question;
        FriendsDesk.look(who,(found,no)->{if(mine==question)show(found,no);});
    }
    private void show(Friends found,String no) {
        now=found;why=no;
        busy=false;
        removeCallbacks(again);
        if(getWindowVisibility()==VISIBLE)postDelayed(again,found!=null && found.checking && no.isEmpty()?SOON_MS:LATER_MS);
        if(first && found!=null && found.unseen>0)FriendsDesk.seen(who);
        first&=found==null;
        render();
    }
    /** The screen went to sleep on this page: no questions until somebody looks again. */
    @Override protected void onWindowVisibilityChanged(int visibility) {
        super.onWindowVisibilityChanged(visibility);
        removeCallbacks(again);
        if(visibility==VISIBLE && isAttachedToWindow() && !busy)look();
    }
    /** One wish at a time. then: only when it worked. */
    private void want(FriendsDesk.Want want,String refused,Runnable then) {
        if(busy)return;
        busy=true;
        int mine=++question;
        FriendsDesk.ask(who,want,refused,(found,no)->{
            if(mine!=question)return;
            boolean well=no.isEmpty();
            show(found,no.equals(refused)?"":no);
            if(!well)a.ask("Nothing was changed",no,new String[0],i->{});
            else if(then!=null)then.run();
        });
    }

    // ---------------------------------------------------------------- the page

    private void render() {
        String key=part+why+(now==null?"":now.text)+nickname+theirs+workouts+rides+shown+System.currentTimeMillis()/300000;
        if(key.equals(drawn))return;                       // or a finger would lose the button under it
        int at=scroll==null || drawn.isEmpty()?0:scroll.getScrollY();
        drawn=key;
        removeAllViews();
        scroll=place(this,new ScrollView(a),0,TOP,1080,1920-TOP);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOverScrollMode(OVER_SCROLL_NEVER);
        body=new FrameLayout(a);
        scroll.addView(body,new ScrollView.LayoutParams(1080,LayoutParams.WRAP_CONTENT));
        boolean on=now!=null && now.on;
        int y;
        if(now==null)y=waiting();
        else if(!on)y=begin();
        else y=part==Part.ADD?add():part==Part.SETTINGS?settings():feed();
        Look.space(body,y,110);
        Look.fade(this,1800,120,false,Look.GROUND);
        Rows.head(a,this,!on || part==Part.FEED?"Friends":part==Part.ADD?"Add a Friend":"Sharing",part==Part.FEED?"Back":"Back to Friends",on && part==Part.FEED?880:1040,this::back);
        if(on && part==Part.FEED) {
            Look.round(a,this,Look.Mark.ADD,896,74,64,"Add a friend",()->go(Part.ADD));
            Look.round(a,this,Look.Mark.MORE,976,74,64,"What you share",()->go(Part.SETTINGS));
        }
        if(at>0){ScrollView here=scroll;here.post(()->here.scrollTo(0,at));}
    }
    private int waiting() {
        TextView t=Look.lines(body,why.isEmpty()?"Loading…":why,140,560,800,3,27,Look.medium(a),Look.SECOND);
        t.setGravity(Gravity.CENTER_HORIZONTAL);
        if(!why.isEmpty())Look.button(a,body,"Try Again",390,700,300,80,Look.FILL,()->{why="";render();look();});
        return 800;
    }
    /** Not turned on: what it is, and what would be shared. */
    private int begin() {
        int[] c=ProfileCreator.COLORS;
        int[] inks={c[1]==accent?c[2]:c[1],accent,c[4]==accent?c[3]:c[4]};
        for(int i:new int[]{0,2,1}) {                      // the one in the middle in front
            int size=i==1?150:120,x=540+(i-1)*112-size/2;
            FrameLayout face=Look.box(body,x,60+(150-size)/2,size,size,Look.GROUND,size/2);
            FrameLayout in=Look.box(face,6,6,size-12,size-12,inks[i],size/2-6);
            place(in,new Look.Art(a,Look.Mark.PERSON,GymScreen.ink(inks[i]),i==1?2.2f:1.7f),0,0,size-12,size-12);
        }
        Look.middle(body,"Lift with friends",Look.SIDE,250,Look.WIDE,64,48,Look.heavy(a),Look.LABEL);
        TextView t=Look.lines(body,"See what your friends in other homes lift and ride, cheer them on, and try their workouts. It works with Pelotonal and with Swonal.",120,326,840,4,26,Look.regular(a),Look.SECOND);
        t.setGravity(Gravity.CENTER_HORIZONTAL);
        int y=326+Look.tall(t)+48;
        String name=nickname.isEmpty()?now.nickname:nickname;
        FrameLayout g=Rows.group(body,y,ROW*(now.canRide?3:2));
        Rows.row(a,g,0,ROW,Rows.INSET,"Your nickname",name.isEmpty()?"Choose one":name,"Your nickname",()->nickname(name,s->{nickname=s;render();}));
        Rows.toggle(a,g,1,ROW,"Share my workouts",workouts,accent,()->{workouts=!workouts;render();});
        if(now.canRide)Rows.toggle(a,g,2,ROW,"Share my rides",rides,accent,()->{rides=!rides;render();});
        y=Rows.foot(a,body,PUBLIC+" Without sharing you can still follow others.",y+ROW*(now.canRide?3:2)+18,8)+48;
        if(!why.isEmpty())y=note(why,y,Look.WARN);
        Look.button(a,body,"Turn On",340,y,400,88,accent,()->{
            if(name.isEmpty())nickname(name,s->{nickname=s;on(s);});else on(name);
        });
        y+=88+40;
        if(now.leftovers) {
            y=note("Some of what you shared before is still out there.",y,Look.SECOND);
            Look.button(a,body,"Take It All Back",340,y,400,76,Look.FILL,this::takeAllBack);
            y+=76+40;
        }
        return y;
    }
    private void on(String name) {
        want(p->p.friendsSettings(new JSONObject().put("on",true).put("nickname",name).put("workouts",workouts).put("rides",rides && now.canRide)),"This nickname does not work. Choose another one.",
                ()->{if(now.friends.isEmpty())go(Part.ADD);});
    }
    private void nickname(String was,CustomName.Done done){CustomName.show(a,"Your Nickname","What friends call you",32,true,was,done);}
    private int note(String s,int y,int ink) {
        TextView t=Look.lines(body,s,Look.SIDE,y,Look.WIDE,3,24,Look.medium(a),ink);
        t.setGravity(Gravity.CENTER_HORIZONTAL);
        return y+Look.tall(t)+24;
    }

    // ---------------------------------------------------------------- what they did

    private int feed() {
        int y=faces();
        String trouble=why.isEmpty()?now.problem:why;
        if(!trouble.isEmpty())y=note(trouble,y,Look.WARN);
        if(now.empty()) {
            boolean alone=now.friends.isEmpty();
            Look.middle(body,alone?"Nobody here yet":"Nothing yet",60,y+220,960,64,44,Look.heavy(a),Look.LABEL);
            TextView t=Look.lines(body,alone?"Add a friend, and what they lift and ride shows up here.":"What your friends share shows up here.",140,y+296,800,3,26,Look.medium(a),Look.SECOND);
            t.setGravity(Gravity.CENTER_HORIZONTAL);
            if(alone)Look.button(a,body,"Add a Friend",340,y+390,400,80,accent,()->go(Part.ADD));
            return y+480;
        }
        long time=System.currentTimeMillis();
        List<Friends.Post> all=now.posts;
        for(int i=0;i<Math.min(all.size(),shown);i++)y=post(all.get(i),y,time);
        if(all.size()>shown){Look.button(a,body,"Show Older",390,y+36,300,76,Look.FILL,()->{shown+=STEP;render();});y+=112;}
        return y;
    }
    /** Everybody in a row to swipe: a tap leads to the own code or to what can be done with a friend. */
    private int faces() {
        HorizontalScrollView row=place(body,new HorizontalScrollView(a),0,8,1080,150);
        row.setOverScrollMode(View.OVER_SCROLL_NEVER);
        row.setHorizontalScrollBarEnabled(false);
        FrameLayout in=new FrameLayout(a);
        int x=Look.SIDE-14;
        a.face(face(in,x,"You","Your friend code",()->go(Part.ADD)),who.name,16,10,88);
        for(Friends.Person f:now.friends)disc(face(in,x+=128,f.name,f.name,()->friend(f)),f.name,color(f.name),16,10,88);
        int whole=Math.max(1080,x+128+26);
        in.setMinimumWidth(whole);
        row.addView(in,new HorizontalScrollView.LayoutParams(whole,150));
        return 170;
    }
    /** The place of a face with its name below. */
    private FrameLayout face(FrameLayout p,int x,String label,String say,Runnable go) {
        FrameLayout cell=Look.box(p,x,0,120,150,0,0);
        Look.middle(cell,label,2,106,116,32,20,Look.medium(a),Look.SECOND);
        Look.tap(a,cell,say,28,go);
        return cell;
    }
    /** A friend from another home: only the nickname is known, even if somebody here is called the same. */
    private static void disc(FrameLayout p,String name,int color,int x,int y,int size) {
        Portrait.place(p,"",PeopleList.initials(name),color,x,y,size);
    }
    /** One of each before any comes again, and none has the colour of the person in front. */
    private static int color(MainActivity a,Friends f,String name) {
        int[] all=ProfileCreator.COLORS;
        int at=0,own=-1;
        for(int i=0;i<all.length;i++)if((all[i]&0xffffff)==(a.accent()&0xffffff))own=i;
        while(at<f.friends.size() && !f.friends.get(at).name.equals(name))at++;
        int left=own<0?all.length:all.length-1,k=(at+4)%left;      // the first ones are far apart
        return all[own>=0 && k>=own?k+1:k];
    }
    private int color(String name){return color(a,now,name);}
    private void friend(Friends.Person f) {
        String last=f.at==0?"Nothing shared yet.":"Last shared "+Friends.ago(f.at,System.currentTimeMillis())+".";
        a.ask(f.name,last+"\nTheir code ends in "+f.end()+".",new String[]{"Remove from Friends"},i->want(p->p.unfollow(f.code),"",null));
    }

    /** One post, open on the page with a line above it. Returns where it ends. */
    private int post(Friends.Post s,int y,long time) {
        Look.line(body,Look.SIDE,y,Look.WIDE);
        y+=30;
        if(s.mine)a.face(body,who.name,Look.SIDE,y,FACE);else disc(body,s.name,color(s.name),Look.SIDE,y,FACE);
        TextView name=Look.words(body,s.mine?"You":s.name,TEXT,y-4,420,38,27,Look.semi(a),Look.LABEL);
        int w=Math.min(420,Look.wide(name)+2);
        name.getLayoutParams().width=w;
        Look.words(body,s.when(time),TEXT+w+14,y-3,1040-TEXT-w-14-(s.mine?70:0),38,23,Look.medium(a),Look.SECOND);
        if(s.mine) {
            FrameLayout more=place(body,new FrameLayout(a),976,y-16,64,64);
            place(more,new Look.Art(a,Look.Mark.MORE,Look.SECOND),0,0,64,64);
            Look.tap(a,more,"Take back "+s.title,32,()->a.ask(s.title,"It goes away from the pages of your friends."+(s.kind==Friends.Kind.PLAN?" The workout itself stays yours.":" Your own history keeps it."),
                    new String[]{"Take It Back"},i->want(p->p.takeBack(s.id),"This post is gone already.",null)));
        }
        TextView title=Look.lines(body,s.title,TEXT,y+38,1040-TEXT,2,36,Look.title(a),Look.LABEL);
        y+=38+Look.tall(title)+8;
        String facts=s.facts(),best=s.best();
        if(!facts.isEmpty())y+=Look.tall(Look.lines(body,facts,TEXT,y,1040-TEXT,2,24,Look.medium(a),Look.SECOND))+6;
        if(!best.isEmpty())y+=Look.tall(Look.lines(body,best,TEXT,y,1040-TEXT,2,24,Look.semi(a),accent))+6;
        y+=14;
        int x=TEXT;
        for(Friends.Sign sign:s.signs)if(!s.mine || sign.count>0)x+=sign(s,sign,x,y)+12;
        if(s.kind==Friends.Kind.PLAN && !s.mine)Look.button(a,body,"Save Workout",800,y,240,60,accent,()->save(s));
        else if(!s.cheers().isEmpty())Look.words(body,s.cheers(),x+8,y,1040-x-8,60,21,Look.medium(a),Look.SECOND);
        boolean below=x>TEXT || s.kind==Friends.Kind.PLAN && !s.mine;
        return y+(below?60+30:16);
    }
    private int sign(Friends.Post s,Friends.Sign sign,int x,int y) {
        FrameLayout pill=Look.box(body,x,y,100,60,sign.mine?0x40000000|accent&0xffffff:Look.FILL,30);
        TextView t=Look.words(pill,mark(sign.emoji),22,0,200,60,28,Look.semi(a),Look.LABEL);
        int w=22+Look.wide(t);
        if(sign.count>0){Look.words(pill,Integer.toString(sign.count),w+8,0,80,60,24,Look.semi(a),sign.mine?accent:Look.LABEL);w+=8+14*Integer.toString(sign.count).length();}
        w+=22;
        pill.getLayoutParams().width=w;
        if(s.mine)return w;
        pill.setSelected(sign.mine);
        Look.tap(a,pill,(sign.mine?"Take back ":"Send ")+word(sign.emoji)+" to "+s.name,30,()->want(p->p.react(s.id,sign.emoji,!sign.mine),"This post is gone.",null));
        return w;
    }
    private static final Paint LETTERS=new Paint();
    /** A trainer without pictures for them gets a word. */
    private static String mark(String emoji){return LETTERS.hasGlyph(emoji)?emoji:word(emoji);}
    private static String word(String emoji){return emoji.equals("💪")?"Strong":emoji.equals("🔥")?"Fire":emoji.equals("🏆")?"Champion":"Cheer";}

    private void save(Friends.Post s) {
        if(busy)return;
        busy=true;
        android.widget.Toast.makeText(a,"Saving “"+s.title+"”…",android.widget.Toast.LENGTH_SHORT).show();
        int mine=++question;
        FriendsDesk.save(who,s.id,(workout,no)->{
            if(mine!=question)return;
            if(!no.isEmpty()){busy=false;look();a.ask("Not saved",no,new String[0],i->{});return;}
            a.reread(()->{
                if(mine!=question)return;
                busy=false;look();
                a.ask("Saved","“"+s.title+"” is one of your own workouts now. You find it under Custom.",new String[]{"Open It"},i->CustomPage.look(a,workout));
            });
        });
    }

    // ---------------------------------------------------------------- a new friend

    private int add() {
        int y=8;
        Look.heading(a,body,"Their code",y,null);
        y+=68;
        FrameLayout g=Rows.group(body,y,ROW);
        Rows.row(a,g,0,ROW,Rows.INSET,"Type a friend code","","Type a friend code",()->CustomName.show(a,"Friend Code","npub1…",Friends.CODE,false,theirs,s->{
            theirs=s;
            if(Friends.looksLikeCode(s))want(p->p.follow(s.trim(),""),"This code does not work. Compare it with your friend’s screen, and make sure it is not your own.",()->{theirs="";go(Part.FEED);});
            else a.ask("Not a friend code","It begins with npub1 and has "+Friends.CODE+" letters and numbers. You typed "+s.trim().length()+".",new String[0],i->{});
        }));
        y=Rows.foot(a,body,"It is long. In the phone app you can paste it, or scan it from your friend’s screen.",y+ROW+14,2)+44;
        if(!now.nearby.isEmpty()) {
            Look.heading(a,body,"In this home",y,null);
            y+=68;
            g=Rows.group(body,y,ROW*now.nearby.size());
            for(int i=0;i<now.nearby.size();i++) {
                Friends.Person p=now.nearby.get(i);
                FrameLayout row=Rows.row(a,g,i,ROW,120,p.name,"Add","Add "+p.name,()->want(c->c.follow(p.code,""),"This did not work.",()->go(Part.FEED)));
                disc(row,p.name,color(p.name),Rows.INSET,16,64);
            }
            y+=ROW*now.nearby.size()+48;
        }
        Look.heading(a,body,"Your code",y,null);
        y+=72;
        FrameLayout card=Look.box(body,Look.SIDE,y,Look.WIDE,860,Look.FILL,44);
        if(!now.qr.isEmpty())place(card,new Code(a,now.qr),220,48,560,560);
        Look.fit(Look.middle(card,now.nickname,40,634,920,50,34,Look.title(a),Look.LABEL),920,34,.7f);
        TextView code=Look.lines(card,Friends.spaced(now.code),110,700,780,3,27,Typeface.MONOSPACE,Look.SECOND);
        code.setGravity(Gravity.CENTER_HORIZONTAL);
        y+=860;
        return Rows.foot(a,body,"Your friend scans this with the phone app, or types it. Then your friend sees what you share.",y+16,3)+20;
    }
    /** The square to scan, black on white with the margin it needs. */
    private static final class Code extends View {
        private final List<String> rows;
        private final Paint ink=new Paint();
        Code(MainActivity a,List<String> rows) {
            super(a);
            this.rows=rows;
            setBackground(Look.shape(0xffffffff,28));
            setContentDescription("Your friend code to scan");
            ink.setColor(0xff000000);
        }
        @Override protected void onDraw(Canvas c) {
            int n=rows.size(),each=getWidth()/(n+8),left=(getWidth()-each*n)/2;
            for(int y=0;y<n;y++)for(int x=0;x<n;x++)if(rows.get(y).charAt(x)=='1')c.drawRect(left+x*each,left+y*each,left+(x+1)*each,left+(y+1)*each,ink);
        }
    }

    // ---------------------------------------------------------------- what goes out

    private int settings() {
        int y=8,rows=now.canRide?3:2;
        FrameLayout g=Rows.group(body,y,ROW*rows);
        Rows.row(a,g,0,ROW,Rows.INSET,"Your nickname",now.nickname,"Your nickname",()->nickname(now.nickname,s->change("nickname",s)));
        Rows.toggle(a,g,1,ROW,"Share my workouts",now.workouts,accent,()->change("workouts",!now.workouts));
        if(now.canRide)Rows.toggle(a,g,2,ROW,"Share my rides",now.rides,accent,()->change("rides",!now.rides));
        y=Rows.foot(a,body,PUBLIC+" Only what you finish from now on is shared.",y+ROW*rows+18,8)+48;
        if(!why.isEmpty())y=note(why,y,Look.WARN);
        g=Rows.group(body,y,ROW*2);
        Rows.row(a,g,0,ROW,Rows.INSET,"Take back everything I shared","","Take back everything I shared",this::takeAllBack);
        Rows.row(a,g,1,ROW,Rows.INSET,"Turn Friends off","","Turn Friends off",()->a.ask("Turn Friends off","Nothing more is shared or looked for. Your friends stay on the list for when you turn it on again.",new String[]{"Turn It Off"},
                i->want(p->p.friendsSettings(new JSONObject().put("on",false)),"This did not work.",()->go(Part.FEED))));
        return Rows.foot(a,body,"Taking something back asks everybody who has a copy to delete it. A copy that somebody kept stays theirs.",y+ROW*2+18,3)+20;
    }
    private void change(String key,Object value) {
        want(p->p.friendsSettings(new JSONObject().put(key,value)),"This did not work. Try another nickname.",null);
    }
    private void takeAllBack() {
        a.ask("Take everything back","Everything you shared goes away from the pages of your friends. Your own history keeps it.",new String[]{"Take It All Back"},
                i->want(p->p.takeBack(""),"There is nothing to take back.",null));
    }

    // ---------------------------------------------------------------- on other pages

    /** The newest from friends, for Home. Returns how much room it takes, 0 = this person does not use it. */
    static int card(MainActivity a,FrameLayout p,Friends f) {
        if(f==null || !f.on)return 0;
        Look.heading(a,p,"Friends",0,()->open(a));
        if(f.unseen>0) {
            TextView n=Look.middle(p,f.unseen+" new",0,6,100,40,20,Look.semi(a),GymScreen.ink(a.accent()));
            int w=Look.wide(n)+32;
            n.getLayoutParams().width=w;
            ((LayoutParams)n.getLayoutParams()).leftMargin=1040-w;
            n.setBackground(Look.shape(a.accent(),20));
        }
        Friends.Post s=f.latest();
        if(s==null)Look.words(p,f.friends.isEmpty()?"Add a friend to see their workouts here.":"What your friends share shows up here.",Look.SIDE,72,Look.WIDE,60,24,Look.medium(a),Look.SECOND);
        else {
            disc(p,s.name,color(a,f,s.name),Look.SIDE,72,FACE);
            Look.words(p,s.name+" · "+s.title,TEXT,70,1040-TEXT,40,28,Look.semi(a),Look.LABEL);
            Look.words(p,Look.dots(s.when(System.currentTimeMillis()),s.kind==Friends.Kind.PLAN?"":s.facts()),TEXT,110,1040-TEXT,34,22,Look.medium(a),Look.SECOND);
        }
        Look.tap(a,place(p,new View(a),Look.SIDE-14,60,Look.WIDE+28,96),"Friends",28,()->open(a));
        return s==null?132+56:156+56;
    }
    /** From the page of an own workout. */
    static void share(MainActivity a,Model.Plan plan) {
        Household.Member who=a.primary;
        a.ask("Share with friends","“"+plan.name+"” goes to everybody who follows you, without your weights. It is public, like everything you share.",new String[]{"Share It"},
                i->FriendsDesk.ask(who,p->p.shareWorkout(plan.id),"Your home server does not have this workout yet, or it is empty.",(found,no)->{
                    if(a.primary==who && !a.isFinishing())android.widget.Toast.makeText(a,no.isEmpty()?"Shared. Your friends see it the next time they look.":no,android.widget.Toast.LENGTH_LONG).show();
                }));
    }
    static boolean uses(MainActivity a) {
        Friends f=a.household() && a.primary!=null && !a.guestHere()?FriendsDesk.known(a.primary.uid):null;
        return f!=null && f.on;
    }
}
