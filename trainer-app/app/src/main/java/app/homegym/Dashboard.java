package app.homegym;

import android.app.DatePickerDialog;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.drawable.RippleDrawable;
import android.text.TextPaint;
import android.text.TextUtils;
import android.view.MotionEvent;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;
import java.text.NumberFormat;
import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.Locale;

import app.homegym.Model.Plan;
import app.homegym.Model.Record;

import static app.homegym.GymScreen.place;
import static app.homegym.Look.*;

/** Home: the week, the workout of the chosen day, and below it what all the lifting came to. */
final class Dashboard extends FrameLayout {
    private static final int WEEK=216,HERO=412,PICTURE=604,EXTRA=1940;
    private final java.util.List<Integer> saved=new java.util.ArrayList<>();
    private boolean second,swipeWorkout;
    private int savedIndex;
    private final TextPaint text = new TextPaint(Paint.ANTI_ALIAS_FLAG);
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final MainActivity a;
    private final int accent,onAccent;
    private final Calendar today = Calendar.getInstance();
    private final DashboardStats stats;
    private final int peak;
    private final NumberFormat numbers = NumberFormat.getInstance(Locale.US);
    private final ScrollView scroll;
    private final FrameLayout content,days,hero,friends,board;
    private final java.util.Map<Integer,JSONArray> schedule=new java.util.HashMap<>();
    private final java.util.Map<String,Integer> byId=new java.util.HashMap<>();
    private int dayOffset, firstOffset = -2, daily = -1, alternate = -1;
    private final boolean household;
    private float downX, downY;
    private boolean swipeDate;

    // Prefer the higher-contrast text colour for any profile accent.
    private static int contrast(int color) {
        double luminance=.2126*linear(color>>16)+.7152*linear(color>>8)+.0722*linear(color);
        return luminance>.179?GROUND:LABEL;
    }
    private static double linear(int channel) {
        double s=(channel&255)/255d;
        return s<=.04045?s/12.92:Math.pow((s+.055)/1.055,2.4);
    }

    static View create(MainActivity a) { return new Dashboard(a); }
    boolean currentDay() { return stats.today==DashboardStats.day(Calendar.getInstance()); }

    private Dashboard(MainActivity activity) {
        super(activity);
        a = activity;
        accent = a.accent();
        onAccent=contrast(accent);
        household = a.household();
        stats = new DashboardStats(a.previous, a.names[0], today, household ? a.dashboard : null,
                household && a.primary.hasLocalResults(), household ? a.primary.lifted() : java.util.Collections.<JSONObject>emptyList());
        int best=0;
        for(int i=1;i<stats.weeks.length;i++)if(stats.weeks[i]>stats.weeks[best])best=i;
        peak=best;
        if(household) {
            JSONObject calendar=a.dashboard.optJSONObject("homeCalendar");
            if(calendar!=null) {
                SimpleDateFormat iso=new SimpleDateFormat("yyyy-MM-dd",Locale.US);
                iso.setLenient(false);
                iso.setTimeZone(java.util.TimeZone.getTimeZone("UTC"));
                java.util.Iterator<String> it=calendar.keys();
                while(it.hasNext()) {
                    String key=it.next();
                    JSONArray cards=calendar.optJSONArray(key);
                    if(cards!=null) schedule.put((int)(DashboardStats.day(iso,key)-stats.today),cards);
                }
            }
            for (int i=0;i<a.PLANS.length;i++)byId.put(a.PLANS[i].id,i);
        }
        for(int i=0;i<a.PLANS.length;i++)if(a.bookmarked(i) && a.PLANS[i].moves.length>0)saved.add(i);
        selectCards();
        setBackgroundColor(GROUND);

        scroll=place(this,new ScrollView(a),0,0,1080,1920);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOverScrollMode(OVER_SCROLL_NEVER);
        content=new FrameLayout(a);
        scroll.addView(content,new ScrollView.LayoutParams(1080,LayoutParams.WRAP_CONTENT));
        head();
        days=place(content,new FrameLayout(a),0,WEEK,1080,164);
        hero=place(content,new FrameLayout(a),0,HERO,1080,PICTURE);
        place(content,new LiftingProgress(a,stats,today),0,HERO+PICTURE,1080,720);
        friends=place(content,new FrameLayout(a),0,EXTRA,1080,0);
        board=place(content,new FrameLayout(a),0,EXTRA,1080,LayoutParams.WRAP_CONTENT);
        board();
        box(this,0,0,1080,34,GROUND,0);                    // nothing runs through the clock
        fade(this,34,46,true,GROUND);
        fade(this,1760,160,false,GROUND);
        if(household && !a.guestHere()) {
            friends(FriendsDesk.known(a.primary.uid));
            if(FriendsPage.HERE)FriendsDesk.glance(a.primary,(now,why)->{if(isAttachedToWindow() && now!=null && !now.text.equals(told)){friends(now);refresh();}});
            gym=WeekDesk.known(a.primary.uid);
            look();
        }
        refresh();
    }
    private GymWeek gym;                                   // this person on all machines, null = not known: then Home shows the lifts alone
    /** Asks for the week again if the last answer is a few minutes old. */
    void look() {
        if(!household || a.guestHere())return;
        WeekDesk.glance(a.primary,now->{
            if(!isAttachedToWindow() || gym!=null && gym.text.equals(now.text))return;
            gym=now;
            if(noSelection())refresh();else week();
        });
    }
    private int social;                                    // how much room it takes, 0 = this person does not use Friends
    private String told="";                                // what the row of friends was made from
    private void friends(Friends now) {
        told=now==null?"":now.text;
        friends.removeAllViews();
        social=FriendsPage.card(a,friends,now);
        friends.getLayoutParams().height=social;
    }

    private void head() {
        words(content,formatted(today,"EEEE, MMMM d"),48,62,738,48,30,semi(a),LiftingProgress.GRAY);
        words(content,"Today",44,100,750,98,76,heavy(a),LABEL);
        View all=place(content,new View(a),0,54,800,148);
        a.tap(all,"Show today",this::scrollToToday);
        all.setForeground(null);
        Look.round(a,content,Mark.CALENDAR,822,78,96,"Calendar",this::calendarPicker);
        a.face(content,a.names[0],936,78,96);
        Look.tap(a,place(content,new View(a),936,78,96,96),a.names[0]+" • Change profile",48,a::profile);
    }

    private JSONArray tiles(int offset) {
        return schedule.get(offset);
    }

    private JSONObject tile(int index) {
        JSONArray cards=tiles(dayOffset);
        if(cards!=null)for(int i=0;i<cards.length();i++) {
            JSONObject card=cards.optJSONObject(i);
            if(card!=null && a.PLANS[index].id.equals(card.opt("id")))return card;
        }
        return null;
    }

    private boolean isProgram(int index) {
        return index>=0 && index<a.PLANS.length &&
                (household ? "program".equals(a.PLANS[index].kind) : index==1);
    }

    private void selectCards() {
        second=false;
        if (a.PLANS.length==0) return;
        if (!household) {
            daily = a.planIndex == 1 ? 0 : a.planIndex;
            alternate = a.PLANS.length>1 ? 1 : -1;
            return;
        }
        daily=alternate=-1;
        if(dayOffset==0) for (int i=0;i<a.PLANS.length;i++) {
            if ("daily".equals(a.PLANS[i].kind)) {daily=i;break;}
        }
        JSONArray cards=tiles(dayOffset);
        if(cards!=null)for(int i=0;i<cards.length();i++) {
            JSONObject card=cards.optJSONObject(i);
            Integer index=card==null?null:byId.get(card.optString("id"));
            if(index==null || index==daily)continue;
            if(daily<0)daily=index;
            else {alternate=index; break;}
        }
        if(!a.dashboard.has("homeCalendar") && dayOffset==0) {
            for (int i=0;i<a.PLANS.length;i++) if(isProgram(i)) {
                if(daily<0)daily=i;
                else alternate=i;
                break;
            }
        }
        second=alternate>=0 && alternate==a.planIndex;
    }

    private boolean noSelection() {
        return daily<0 || dayOffset<0;
    }

    private String cardTitle(int index) {
        if ("daily".equals(a.PLANS[index].kind))return a.PLANS[index].name;
        JSONObject card=tile(index);
        String title=card==null?"":card.optString("title");
        return title.isEmpty()?a.PLANS[index].name:title;
    }
    private String program(int index) {
        JSONObject card=isProgram(index)?tile(index):null;
        return card==null?"":card.optString("program");
    }

    private String duration(int index) {
        if (household && a.PLANS[index].durationSeconds<=0) return "";
        return a.minutes(index)+" min";
    }

    private String sizes(Plan plan) {
        if(plan.moves.length==0)return "";
        java.util.HashSet<String> unique=new java.util.HashSet<>();
        for(Model.Move m:plan.moves)unique.add(m.movementId.isEmpty()?m.name:m.movementId);
        return unique.size()+(unique.size()==1?" move · ":" moves · ")+plan.sets()+(plan.sets()==1?" set":" sets");
    }
    private boolean done(int index) {
        Record last=stats.sessions.get(stats.today+dayOffset);
        return last!=null && (household?!last.plan.id.isEmpty() && last.plan.id.equals(a.PLANS[index].id)
                :last.plan.name.equals(a.PLANS[index].name));
    }

    // A swipe over the days or the workout goes to the day before or after.
    @Override public boolean onInterceptTouchEvent(MotionEvent event) {
        if (event.getActionMasked()==MotionEvent.ACTION_DOWN) {
            downX=event.getX();
            downY=event.getY();
            float y=downY+scroll.getScrollY();
            swipeDate=y>=WEEK && y<HERO+PICTURE;
            swipeWorkout=y>=HERO && (dayOffset==0 && daily<0 && saved.size()>1 || !noSelection() && alternate>=0);
        } else if (swipeDate && event.getActionMasked()==MotionEvent.ACTION_MOVE) {
            float dx=Math.abs(event.getX()-downX);
            if (dx>40 && dx>2*Math.abs(event.getY()-downY)) return true;
        }
        return false;
    }

    @Override public boolean onTouchEvent(MotionEvent event) {
        if (!swipeDate) return super.onTouchEvent(event);
        if (event.getActionMasked()==MotionEvent.ACTION_UP) {
            float dx=event.getX()-downX;
            if(Math.abs(dx)>115) {
                if(!swipeWorkout)selectDay(dayOffset+(dx<0?1:-1));
                else if(daily<0)chooseSaved(savedIndex+(dx<0?1:-1));
                else chooseWorkout(dx<0);
            }
        }
        return true;
    }

    private void scrollToToday() {
        firstOffset = -2;
        selectDay(0);
        scroll.smoothScrollTo(0,0);
    }

    private Calendar date(int offset) {
        Calendar d = (Calendar)today.clone();
        d.add(Calendar.DAY_OF_MONTH,offset);
        return d;
    }

    private static String formatted(Calendar d, String pattern) {
        return new SimpleDateFormat(pattern,Locale.US).format(d.getTime());
    }

    private void calendarPicker() {
        Calendar selected = date(dayOffset);
        new DatePickerDialog(a, (picker,year,month,day) -> {
            selected.set(year,month,day);
            selectDay((int)(DashboardStats.day(selected) - stats.today));
        }, selected.get(Calendar.YEAR),selected.get(Calendar.MONTH),selected.get(Calendar.DAY_OF_MONTH)).show();
    }

    private void selectDay(int offset) {
        dayOffset = offset;
        if (offset < firstOffset || offset >= firstOffset+7) firstOffset = offset - 2;
        // A local preview rotation. Only a saved workout marks a day in the past.
        if (!household && offset >= 0 && a.PLANS.length>2) {
            daily = offset == 0 ? 0 : 2 + (offset-1) % (a.PLANS.length - 2);
        }
        if(household)selectCards();
        second=false;
        refresh();
    }

    private void refresh() {
        week();
        hero.removeAllViews();
        if(dayOffset==0 && daily<0)openDay();
        else if(noSelection())empty();
        else workout();
        ((LayoutParams)board.getLayoutParams()).topMargin=EXTRA+social;
        content.requestLayout();
    }

    /** Seven days. A dot in the colour of the person: lifted. An open ring beside it: ridden, on the bike. A grey dot is planned. */
    private void week() {
        days.removeAllViews();
        for(int i=0;i<7;i++) {
            int offset=firstOffset+i;
            Calendar day=date(offset);
            boolean now=offset==0,on=offset==dayOffset;
            int w=144;
            FrameLayout cell=box(days,36+i*w,0,w,164,0,0);
            middle(cell,formatted(day,"EEE"),0,2,w,44,28,on?semi(a):medium(a),on?LABEL:LiftingProgress.GRAY);
            TextView n=middle(cell,Integer.toString(day.get(Calendar.DAY_OF_MONTH)),34,48,76,76,36,on||now?heavy(a):medium(a),
                    on?now?onAccent:GROUND:now?accent:LABEL);
            if(on)n.setBackground(shape(now?accent:LABEL,38));
            JSONArray planned=tiles(offset);
            long date=stats.today+offset;
            boolean lifted=stats.sessions.containsKey(date),rode=gym!=null && gym.ring(date),more=gym!=null && gym.dot(date);
            boolean dot=lifted || offset>=0 && (!household || planned!=null && planned.length()>0
                    || now && byId.size()>0 && "daily".equals(a.PLANS[0].kind));
            int x=w/2+5-(dot?10:0)-(rode?10:0)-(more?10:0);
            if(dot){box(cell,x,139,10,10,lifted?accent:0xff686970,5);x+=20;}
            if(rode){ring(cell,x,139,10,3);x+=20;}
            if(more)box(cell,x,139,10,10,accent,5);
            Look.tap(a,cell,formatted(day,"EEEE, MMMM d"),30,()->selectDay(offset));
        }
    }

    private FrameLayout ring(FrameLayout p,int x,int y,int size,int line) {
        FrameLayout v=box(p,x,y,size,size,0,0);
        android.graphics.drawable.GradientDrawable g=shape(0,size/2);
        g.setStroke(line,accent);
        v.setBackground(g);
        return v;
    }

    private void chooseWorkout(boolean other) {
        if(second==other)return;
        second=other;
        a.selectPlan(second?alternate:daily);
        refresh();
    }

    private String workoutLabel(int index) {
        if(isProgram(index))return program(index).isEmpty()?"Program":program(index);
        return "daily".equals(a.PLANS[index].kind) || !household?"Daily Lift":"Scheduled workout";
    }

    private void workout() {
        int index=second?alternate:daily;
        if(alternate>=0) {
            LiftingProgress.toggle(a,hero,48,0,984,102,workoutLabel(daily),workoutLabel(alternate),second,this::chooseWorkout);
        } else {
            fit(words(hero,workoutLabel(index),48,0,984,102,46,heavy(a),LABEL),984,46,.7f);
        }
        preview(index,false);
    }

    private void chooseSaved(int n) {
        savedIndex=(n+saved.size())%saved.size();
        refresh();
    }

    private void openDay() {
        if(saved.isEmpty()) {
            place(hero,new HomeArt(a,HomeArt.Kind.KIT),488,2,592,380);
            words(hero,"No lift scheduled",48,60,450,52,34,semi(a),LiftingProgress.GRAY);
            words(hero,"Choose a",44,138,452,104,86,heavy(a),LABEL);
            words(hero,"workout",44,226,452,104,86,heavy(a),LABEL);
            TextView browse=middle(hero,"Browse workouts",48,394,984,122,40,heavy(a),onAccent);
            browse.setBackground(shape(accent,61));
            Look.tap(a,browse,"Browse workouts",61,a::choosePlan);
            return;
        }
        words(hero,"Saved workouts",48,0,648,102,46,heavy(a),LABEL);
        Look.right(hero,"Browse all",702,0,284,102,34,semi(a),accent);
        place(hero,new Art(a,Mark.NEXT,accent,1.3f),994,0,48,102);
        Look.tap(a,place(hero,new View(a),770,0,272,102),"Browse all",44,a::choosePlan);
        preview(saved.get(savedIndex),true);
        if(saved.size()<2)return;
        int count=Math.min(saved.size(),7),first=Math.min(Math.max(0,savedIndex-3),saved.size()-count);
        for(int j=0;j<count;j++) {
            int index=first+j,x=748+30*j-(count-1)*15;
            box(hero,x-7,545,14,14,index==savedIndex?LABEL:THUMB,7);
            Look.tap(a,place(hero,new View(a),x-15,510,30,84),"Show "+a.PLANS[saved.get(index)].name,15,()->chooseSaved(index));
        }
    }

    private void preview(int index,boolean bookmark) {
        Plan plan=a.PLANS[index];
        JSONObject card=tile(index);
        String area=Library.focusName(a.area(index));
        if("Upper".equals(area) || "Lower".equals(area) || "Full".equals(area))area+=" body";
        String chip=card==null?"":card.optString("chip");
        String level=card==null?"":Library.focusName(card.optString("level"));
        boolean enrolled=isProgram(index) && !bookmark && household;
        boolean completed=done(index);
        String category=enrolled && !chip.isEmpty()?chip:area;
        if(completed)category=dots("Done today",category);
        String facts=dots(duration(index),enrolled && !level.isEmpty()?level:sizes(plan));
        String name=bookmark?plan.name:cardTitle(index);
        final String shortName=enrolled?Programs.title(name):name;
        place(hero,new HomeArt(a,index),442,140,636,440);
        fit(words(hero,category,48,166,430,60,34,semi(a),accent),430,34,.72f);
        if(enrolled)Look.tap(a,place(hero,new View(a),38,152,440,88),workoutLabel(index)+", your program",30,()->ProgramPage.open(a,"",0,a::home));
        int size=enrolled?74:84;
        TextView title=fit(words(hero,shortName,44,232,438,112,size,heavy(a),LABEL),428,size,.56f);
        if(wide(title)>438) {
            hero.removeView(title);
            lines(hero,shortName,44,232,438,2,42,heavy(a),LABEL);
        }
        fit(words(hero,facts,48,346,428,52,33,medium(a),0xffd0d1d6),420,33,.72f);
        Runnable details=()->{a.selectPlan(index);a.details();};
        Look.tap(a,place(hero,new View(a),38,240,440,164),name+" details",30,details);
        Look.tap(a,place(hero,new View(a),490,128,568,380),"Preview "+name,30,details);
        if(plan.moves.length>0) {
            int fill=completed?RAISED:accent,ink=completed?LABEL:onAccent;
            FrameLayout go=box(hero,48,430,292,120,fill,60);
            place(go,new Art(a,Mark.PLAY,ink,1.55f),50,0,70,120);
            middle(go,completed?"Again":"Start",106,0,132,120,42,heavy(a),ink);
            Look.tap(a,go,"Play "+name,60,()->{a.selectPlan(index);a.start();});
        }
        View list=place(hero,new HomeArt(a,HomeArt.Kind.LIST),364,436,108,108);
        list.setBackground(shape(FILL,54));
        Look.tap(a,list,"Exercise list for "+name,54,details);
    }

    /** A day without a plan: what was lifted or done on another machine, or that there was nothing. */
    private void empty() {
        Record logged=stats.sessions.get(stats.today+dayOffset);
        long date=stats.today+dayOffset;
        String title,note,go,say,did=logged!=null || dayOffset>=0 || gym==null?"":gym.did(date);
        Runnable act;
        if(logged!=null) {
            title=logged.plan.name;
            note=dots(logged.finishedMs>logged.startedMs && logged.startedMs>0?Math.max(1,Math.round((logged.finishedMs-logged.startedMs)/60000f))+" min":"",
                    logged.totalVolume>0?numbers.format(logged.totalVolume)+" lb":"");
            go="Your Activity";say="Open workout history";act=a::history;
        } else if(dayOffset>0) {
            title="Nothing planned yet";note="Planned workouts show up here.";go="Back to Today";say="Return to today";act=this::scrollToToday;
        } else {
            title=did.isEmpty()?"No workout":did;note=did.isEmpty()?"Nothing was lifted on this day.":gym.about(date);go="Back to Today";say="Return to today";act=this::scrollToToday;
        }
        FrameLayout panel=box(hero,SIDE,0,WIDE,PICTURE,FILL,36);
        boolean trained=logged!=null || !did.isEmpty();
        int top=trained?150:130;
        if(trained) {
            boolean open=logged==null && gym.ring(date) && !gym.dot(date);      // the mark of the day, large
            FrameLayout tick=open?ring(panel,WIDE/2-32,70,64,5):box(panel,WIDE/2-32,70,64,64,accent,32);
            place(tick,new Art(a,Mark.TICK,open?accent:onAccent,1.3f),0,0,64,64);
        }
        fit(middle(panel,title,60,top,880,64,44,heavy(a),LABEL),880,44,.7f);
        if(!note.isEmpty())middle(panel,note,60,top+70,880,38,26,medium(a),SECOND);
        TextView b=button(a,panel,go,340,top+150,320,80,RAISED,act);
        b.setContentDescription(say);

    }

    // ---------------------------------------------------------------- what it came to

    private static final int WEIGHT=0,POWER=WEIGHT+500,LIFTS=POWER+520,STEADY=LIFTS+520;

    private void board() {
        place(board,new View(a) {
            @Override protected void onDraw(Canvas c) {
                c.translate(0,WEIGHT);weekly(c);
                c.translate(0,POWER-WEIGHT);power(c);
                figure(c,numbers.format(stats.workouts),stats.workouts==1?"workout":"workouts",560,122,480);
                c.translate(0,LIFTS-POWER);topLifts(c);
                c.translate(0,STEADY-LIFTS);consistency(c);
            }
        },0,0,1080,STEADY+400);
        section("Weight Lifted",SIDE,WEIGHT,WIDE,420,"Weight lifted over 26 weeks • Open history");
        section("Power",SIDE,POWER,480,440,"Power • Open history");
        section("Activity",560,POWER,480,440,"Open history");
        section("Your Lifts",SIDE,LIFTS,WIDE,440,"Your lifts • Open history");
        section("Consistency",SIDE,STEADY,WIDE,330,"Consistency • Open history");
        space(board,STEADY+400,170);
    }
    private void section(String name,int x,int y,int w,int h,String say) {
        TextView t=words(board,name,x,y,w,52,36,title(a),LABEL);
        place(board,new Art(a,Mark.NEXT,SECOND),x+wide(t)+4,y+4,40,48);
        View v=place(board,new View(a),x-20,y-10,w+40,h);
        a.tap(v,say,a::history);
        v.setForeground(new RippleDrawable(ColorStateList.valueOf(0x1cffffff),null,shape(0xffffffff,28)));
    }

    private float label(Canvas c,String s,float x,float baseline,float size,int color,Typeface face,Paint.Align align,float max) {
        text.setColor(color);
        text.setTextSize(size);
        text.setTypeface(face);
        text.setLetterSpacing(size>=30?0:-.011f);             // big ones are numbers: their commas need the room
        text.setTextAlign(align);
        if(max>0 && text.measureText(s)>max)s=TextUtils.ellipsize(s,text,max,TextUtils.TruncateAt.END).toString();
        c.drawText(s,x,baseline,text);
        return text.measureText(s);
    }
    private float left(Canvas c,String s,float x,float y,float size,int color,Typeface face){return label(c,s,x,y,size,color,face,Paint.Align.LEFT,0);}
    private float centre(Canvas c,String s,float x,float y,float size,int color,Typeface face){return label(c,s,x,y,size,color,face,Paint.Align.CENTER,0);}
    private float right(Canvas c,String s,float x,float y,float size,int color,Typeface face){return label(c,s,x,y,size,color,face,Paint.Align.RIGHT,0);}
    /** A big number and in small letters what it counts. */
    private void figure(Canvas c,String n,String of,float x,float y,float max) {
        float w=left(c,n,x,y,60,LABEL,heavy(a));
        label(c,of,x+w+10,y,24,SECOND,medium(a),Paint.Align.LEFT,max-w-10);
    }
    private void bar(Canvas c,float x,float y,float w,float h,float r,int color) {
        paint.setColor(color);
        c.drawRoundRect(x,y,x+w,y+h,r,r,paint);
    }
    private void dot(Canvas c,float x,float y,float r,int color){paint.setColor(color);c.drawCircle(x,y,r,paint);}
    private void rule(Canvas c,float x,float y,float w){paint.setColor(LINE);c.drawRect(x,y,x+w,y+1,paint);}

    private String compact(long n) {
        return n<10000 ? numbers.format(n) : numbers.format(Math.round(n/1000d))+"K";
    }
    /** How tall the bar of a week is. A week with anything in it can be seen. */
    static float reach(long week,long most,float whole) {
        return week<=0 || most<=0?0:Math.max(12,whole*week/most);
    }

    private void weekly(Canvas c) {
        figure(c,compact(stats.average)+" lb","a week, last 12 weeks",SIDE,122,WIDE);
        right(c,"26 weeks",1040,122,22,SECOND,medium(a));
        long most=stats.weeks[peak];
        int month=-1;
        float base=376,step=WIDE/26f;
        for(int i=0;i<26;i++) {
            Calendar start=date((int)(stats.monday-stats.today)+(i-25)*7);
            float x=SIDE+step*i,h=reach(stats.weeks[i],most,176);
            if(h==0)bar(c,x+5,base-6,step-10,6,3,RAISED);
            else bar(c,x+5,base-h,step-10,h,8,i==peak?accent:blend(GROUND,accent,.55f));
            if(start.get(Calendar.MONTH)!=month) {
                month=start.get(Calendar.MONTH);
                boolean room=i==0?start.get(Calendar.DAY_OF_MONTH)<15:x<1000;      // two names side by side cannot be read
                if(room)left(c,formatted(start,"MMM"),x+5,base+30,18,THIRD,medium(a));
            }
        }
        if(most==0)left(c,"Your first workout starts this chart.",SIDE,250,24,SECOND,medium(a));
        else centre(c,compact(most),Math.max(80,Math.min(SIDE+step*(peak+.5f),1000)),base-176-14,20,LABEL,semi(a));
    }

    private void power(Canvas c) {
        int first=-1,last=-1,max=0;
        for (int i=0;i<stats.watts.length;i++) {
            int w=stats.watts[i];
            if (w>0) {
                if (first<0) first=i;
                last=i;
                max=Math.max(max,w);
            }
        }
        if (last<0) {
            left(c,"—",SIDE,122,60,LABEL,heavy(a));
            left(c,"No power readings yet",SIDE,166,22,SECOND,medium(a));
            return;
        }
        int current=stats.watts[last],base=stats.watts[first];
        figure(c,current+" W","average",SIDE,122,480);
        String then=formatted(date((int)(stats.monday-stats.today)+(first-25)*7),"MMM");
        String change=current>base?"Up from ":current<base?"Down from ":"The same as ";
        left(c,first==last?"Latest measured week":change+base+" W in "+then,SIDE,166,22,SECOND,medium(a));
        float[] line=new float[2*(last+1)];
        float x=0,y=0;
        for (int i=0;i<=last;i++) {
            line[2*i]=x=SIDE+4+430f*i/(stats.watts.length-1);
            line[2*i+1]=y=392-180f*stats.watts[i]/max;
        }
        paint.setColor(accent);
        paint.setStrokeWidth(4);
        Shapes.line(c,paint,line,line.length);
        dot(c,x,y,8,accent);
        rule(c,SIDE,398,440);
        left(c,formatted(date(-175),"MMM"),SIDE,428,18,THIRD,medium(a));
        right(c,"Now",480,428,18,THIRD,medium(a));
    }

    private void topLifts(Canvas c) {
        if (stats.recent.isEmpty()) left(c,"Your saved sets show up here.",SIDE,104,24,SECOND,medium(a));
        for (int i=0; i<Math.min(stats.recent.size(),4);i++) {
            DashboardStats.Lift lift=stats.recent.get(i);
            float top=72+i*92;
            if(i>0)rule(c,SIDE,top,WIDE);
            int n=lift.samples.size();
            label(c,lift.name,SIDE,top+42,26,LABEL,semi(a),Paint.Align.LEFT,500);
            left(c,"Best "+lift.best+" lb",SIDE,top+72,21,SECOND,medium(a));
            right(c,lift.samples.get(n-1)+" lb",1040,top+58,34,LABEL,heavy(a));
            int count=Math.min(n,20);
            int min=lift.best;
            for (int j=n-count;j<n;j++) min=Math.min(min,lift.samples.get(j));
            float[] line=new float[2*count];
            float y=0;
            for (int j=0;j<count;j++) {
                line[2*j]=580+(count==1 ? 260 : j*260f/(count-1));
                line[2*j+1]=y=top+24+44f*(lift.best-lift.samples.get(n-count+j))/Math.max(1,lift.best-min);
            }
            paint.setStrokeWidth(4);
            paint.setColor(accent);
            Shapes.line(c,paint,line,line.length);
            dot(c,840,y,7,accent);
        }
    }

    private void consistency(Canvas c) {
        right(c,stats.activeDays+(stats.activeDays==1?" day":" days")+" of the last 30",1040,38,22,SECOND,medium(a));
        long max=1;
        for (long amount : stats.daily.values()) max=Math.max(max,amount);
        float step=(WIDE-40)/26f;
        for (int day=0;day<7;day++) {
            float y=76+step*day;
            if ((day&1)==0) left(c,"MTWTFSS".substring(day,day+1),SIDE,y+23,18,THIRD,medium(a));
            for (int week=0;week<26;week++) {
                long key=stats.monday+(week-25)*7+day;
                if (key>stats.today) break;
                Long load=stats.daily.get(key);
                bar(c,SIDE+40+week*step,y,step-6,step-6,9,load==null ? FILL : blend(FILL,accent,.5f+.5f*load/max));
            }
        }
    }

    static int blend(int a, int b, float fraction) {
        float f=1-fraction;
        return android.graphics.Color.rgb((int)(((a>>16)&255)*f+((b>>16)&255)*fraction),
                (int)(((a>>8)&255)*f+((b>>8)&255)*fraction), (int)((a&255)*f+(b&255)*fraction));
    }

}
