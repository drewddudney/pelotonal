package app.homegym;

import android.view.View;
import android.widget.FrameLayout;
import android.widget.TextView;

import java.text.SimpleDateFormat;
import java.util.Calendar;
import java.util.List;
import java.util.Locale;

import static app.homegym.GymScreen.place;
import static app.homegym.LiftSummary.number;
import static app.homegym.Look.*;

/** Home's score strip and lifting chart. The expanded view shares the same date range and data. */
final class LiftingProgress extends FrameLayout {
    static final int GRAY=0xffacafb8;
    private static final int SOFT=0xffd0d1d6,POSITIVE=0xffbdec6b;
    private final MainActivity a;
    private final DashboardStats stats;
    private final Calendar today;
    private final FrameLayout compact;
    private boolean monthly;

    LiftingProgress(MainActivity a,DashboardStats stats,Calendar today) {
        super(a);
        this.a=a;
        this.stats=stats;
        this.today=today;
        line(this,48,0,984);
        line(this,48,290,984);
        FrameLayout score=box(this,48,0,280,286,0,0);
        Household.Member who=a.household() && !a.guestHere()?a.primary:null;
        score(score,who);
        if(who!=null)Strength.ask(a,who,false,()->{if(isAttachedToWindow())score(score,who);});
        words(this,"Week streak",340,36,278,58,32,medium(a),GRAY);
        TextView n=words(this,number(stats.streak),338,96,200,96,70,heavy(a),LABEL);
        if(stats.streak>0) {
            place(this,new HomeArt(a,HomeArt.Kind.STREAK),354+wide(n),122,44,50);
            long start=stats.monday-7L*(stats.streak-1);
            if(!stats.sessions.keySet().isEmpty()) {
                boolean thisWeek=false;
                for(long d:stats.sessions.keySet())if(d>=stats.monday && d<=stats.today){thisWeek=true;break;}
                if(!thisWeek)start-=7;
            }
            words(this,"Since "+date(start,"MMM d"),340,198,288,52,30,medium(a),GRAY);
        }
        Look.tap(a,place(this,new View(a),326,24,286,240),"Week streak, "+stats.streak+" • Open history",25,a::history);
        volume(box(this,634,0,398,286,0,0),false);
        compact=box(this,0,290,1080,430,0,0);
        chart(compact,false);
    }

    private void score(FrameLayout p,Household.Member who) {
        p.removeAllViews();
        words(p,"Strength score",0,36,280,58,32,medium(a),GRAY);
        Strength s=who==null?null:Strength.known(who.uid);
        boolean has=s!=null && s.now!=null;
        String value=has?number(s.now.score[0]):"—";
        fit(words(p,value,0,96,264,96,70,heavy(a),LABEL),264,70,.73f);
        if(who==null)return;
        int delta=has?s.change(0,30):0;
        String note;
        if(s==null)note=Strength.silent(who.uid)?"Offline":"Loading…";
        else if(!has)note="No score yet";
        else if(delta!=0)note=(delta>0?"↗ ":"↘ ")+number(Math.abs(delta))+" in 30 days";
        else note=s.now.estimated?"Estimated":"Recorded";
        fit(words(p,note,0,198,268,52,30,medium(a),delta>0?POSITIVE:GRAY),268,30,.78f);
        Look.tap(a,p,"Strength Score "+value+" • Open",25,a::strength);
    }

    private void volume(FrameLayout p,boolean week) {
        p.removeAllViews();
        words(p,"Volume",20,36,350,58,32,medium(a),GRAY);
        String amount=number(week?stats.weeks[25]:stats.total);
        amount(p,amount,18,98,380,66,34);
        Look.tap(a,place(p,new View(a),0,24,398,156),amount+" lb • Open history",25,a::history);
        toggle(a,p,0,188,398,80,"Total","This week",week,value->volume(p,value));
    }

    private void amount(FrameLayout p,String value,int x,int y,int width,int size,int unit) {
        int available=width-unit-12;
        TextView n=fit(words(p,value,x,y,available,size+26,size,heavy(a),LABEL),available,size,.56f);
        words(p,"lb",x+wide(n)+10,y+size/7,unit+4,size+26,unit,semi(a),GRAY);
    }

    interface Choice {void choose(boolean second);}
    static void toggle(MainActivity a,FrameLayout p,int x,int y,int w,int h,String one,String two,boolean second,Choice choice) {
        FrameLayout track=box(p,x,y,w,h,0xff1d1d21,h/2);
        int half=(w-16)/2,px=h>=100?36:h>=88?32:30;
        for(int i=0;i<2;i++) {
            boolean right=i==1,selected=second==right;
            String label=right?two:one;
            TextView item=fit(middle(track,label,8+i*half,8,half,h-16,px,semi(a),selected?LABEL:GRAY),half-22,px,.72f);
            item.setSelected(selected);
            if(selected)item.setBackground(shape(0xff404046,h/2-8));
            Look.tap(a,item,label,h/2-8,()->{if(!selected)choice.choose(right);});
        }
    }

    private String date(long day,String format) {
        Calendar when=(Calendar)today.clone();
        when.add(Calendar.DAY_OF_MONTH,(int)(day-stats.today));
        return new SimpleDateFormat(format,Locale.US).format(when.getTime());
    }

    private void expand() {
        a.reset(a::home);
        FrameLayout page=box(a.stage,0,0,1080,1920,GROUND,0);
        chart(page,true);
        a.clock();
    }

    private void chart(FrameLayout p,boolean expanded) {
        p.removeAllViews();
        int count=monthly?30:7,active=0;
        long start=stats.today-count+1,sum=0,peak=0;
        long[] values=new long[count];
        for(int i=0;i<count;i++) {
            Long value=stats.daily.get(start+i);
            if(value==null || value<=0)continue;
            values[i]=value;
            active++;sum+=value;peak=Math.max(peak,value);
        }
        if(expanded) {
            place(p,new Art(a,Mark.BACK,a.accent(),1.6f),34,76,56,100);
            words(p,"Today",100,76,210,100,38,semi(a),a.accent());
            Look.tap(a,place(p,new View(a),22,64,250,122),"Back to Today",44,a::home);
            middle(p,"Lifting progress",290,76,500,100,42,semi(a),LABEL);
            line(p,48,200,984);
            words(p,date(start,"MMM d")+" – "+date(stats.today,"MMM d"),48,244,550,92,38,semi(a),SOFT);
            words(p,"Weight lifted",48,388,600,64,38,medium(a),GRAY);
            amount(p,number(sum),42,452,662,104,54);
            Look.right(p,active+(active==1?" lifting day":" lifting days"),708,490,324,76,32,medium(a),GRAY);
            line(p,48,1114,984);
            words(p,"Best lifts",48,1158,466,92,56,heavy(a),LABEL);
            Look.right(p,"Gain over prior best",520,1168,512,80,32,medium(a),GRAY);
        } else {
            TextView t=words(p,"Lifting progress",48,22,494,104,46,heavy(a),LABEL);
            place(p,new Art(a,Mark.NEXT,GRAY,1.35f),50+wide(t),22,54,104);
            words(p,"Weight lifted",48,138,446,60,32,semi(a),SOFT);
            fit(words(p,number(sum)+" lb",46,189,450,76,56,heavy(a),LABEL),450,56,.72f);
            box(p,534,160,1,234,LINE,0);
            words(p,"Best lifts",572,138,238,60,32,semi(a),SOFT);
            Look.right(p,"vs. prior best",810,138,222,60,26,medium(a),GRAY);
        }
        toggle(a,p,602,expanded?246:30,430,88,"7 days","30 days",monthly,value->{monthly=value;chart(p,expanded);});
        bars(p,expanded,values,peak,start);
        gains(p,expanded);
        if(!expanded) {
            Look.tap(a,place(p,new View(a),30,8,530,124),"Lifting progress",40,this::expand);
            Look.tap(a,place(p,new View(a),30,132,1020,286),"Open lifting progress • "+number(sum)+" lb in "+count+" days",32,this::expand);
        }
    }

    /** Round up in powers of ten with half-steps so labels and bars share one scale. */
    private static long step(long peak) {
        long magnitude=1;
        while(magnitude*40<peak)magnitude*=10;
        for(int n:new int[]{1,2,3,4,5,6,8,10})if(4*n*magnitude>=peak)return n*magnitude;
        return magnitude*10;
    }

    private void bars(FrameLayout p,boolean large,long[] values,long peak,long start) {
        int base=large?980:366,height=large?344:98,width=large?888:448;
        long tick=step(peak);
        if(large && peak>0)for(int i=0;i<=4;i++){
            int y=base-i*height/4;
            line(p,48,y,width);
            long amount=i*tick;
            String label=amount>=1000 && amount%1000==0?number(amount/1000)+"K":number(amount);
            Look.right(p,label,938,y-23,94,46,28,medium(a),GRAY);
        }
        float pitch=(float)width/values.length;
        int w=Math.round(pitch*(large?.70f:.76f));
        for(int i=0;i<values.length;i++) {
            int x=48+Math.round((i+.5f)*pitch);
            int h=Math.max(4,Math.round((float)values[i]*height/(large?4*tick:Math.max(1,peak))));
            View bar=box(p,x-w/2,base-h,w,h,values[i]>0?a.accent():0xff393b40,Math.min(h/2,large?8:6));
            bar.setContentDescription(date(start+i,"MMM d")+", "+number(values[i])+" lb");
            if(!monthly) {
                String day=date(start+i,"EEE");
                middle(p,large?day:day.substring(0,1),x-60,base+(large?20:6),120,large?52:44,large?28:24,medium(a),GRAY);
                if(large && values[i]>0)fit(middle(p,number(values[i]),x-62,base-h-54,124,46,26,semi(a),LABEL),122,26,.68f);
            } else if(large && i%7==0) {
                middle(p,date(start+i,"MMM d"),Math.max(x-80,22),base+20,160,52,26,medium(a),GRAY);
            }
        }
        if(!large && monthly) {
            words(p,date(start,"MMM d"),48,372,200,44,24,medium(a),GRAY);
            Look.right(p,date(stats.today,"MMM d"),296,372,200,44,24,medium(a),GRAY);
        }
    }

    private void gains(FrameLayout p,boolean large) {
        List<LiftGains.Gain> best=stats.gains.best(monthly);
        int x=large?48:572,width=large?984:460;
        if(best.isEmpty()) {
            lines(p,"Beat a previous best to see your gains here.",x,large?1290:210,width,3,large?36:30,medium(a),GRAY);
            return;
        }
        double scale=Math.max(25,best.get(0).percent());
        for(int i=0;i<best.size();i++) {
            LiftGains.Gain gain=best.get(i);
            int y=large?1326+i*192:230+i*68;
            TextView pct=Look.right(p,gain.label(),large?714:770,y-29,large?318:262,58,large?44:31,large?heavy(a):semi(a),POSITIVE);
            int available=width-wide(pct)-18;
            fit(words(p,gain.name,x,y-29,available,58,large?42:31,large?semi(a):medium(a),LABEL),available,large?42:31,.73f);
            if(large) {
                words(p,date(gain.date,"MMM d"),x,y+28,352,52,30,medium(a),GRAY);
                Look.right(p,gain.comparison(),418,y+28,614,52,32,medium(a),SOFT);
            }
            int top=y+(large?102:28),height=large?14:6;
            box(p,x,top,width,height,0xff25262b,height/2);
            box(p,x,top,Math.max(height,(int)Math.round(width*gain.percent()/scale)),height,a.accent(),height/2);
        }
    }
}
