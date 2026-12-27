package app.homegym.bike;

import android.graphics.drawable.GradientDrawable;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.style.AbsoluteSizeSpan;
import android.text.style.ForegroundColorSpan;
import android.text.style.TypefaceSpan;
import android.view.*;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/** Rankings of the riders, the monthly prize when the home server sets one, and how points are scored. */
final class BoardScreen {
    private BoardScreen(){}

    static String score(Leaderboard.Metric metric,Leaderboard.Entry e){
        if(e.rideCount==0)return "—";
        if(metric==Leaderboard.Metric.POINTS)return e.points>0?ZoneScore.text(e.points)+" pts":"—";
        if(metric==Leaderboard.Metric.DISTANCE)return e.distanceMeters>0?Ui.miles(e.distanceMeters)+" mi":"—";
        if(metric==Leaderboard.Metric.TIME)return Ui.clock(e.durationMs);
        if(metric==Leaderboard.Metric.WORK)return e.workJoules>0?Ui.kj(e.workJoules):"—";
        return Long.toString(e.rideCount);
    }
    /** "Alex 120 pts + 10 bonus  ·  Sam 98.5 pts". */
    static String monthLine(Prize.Month m, java.util.function.Function<String,String> name){
        StringBuilder b=new StringBuilder();
        for(String rider:m.points.keySet()){
            b.append(b.length()>0?"  ·  ":"").append(name.apply(rider)).append(" ").append(ZoneScore.text(m.points(rider))).append(" pts");
            if(m.bonus(rider)>0)b.append(" + ").append(ZoneScore.text(m.bonus(rider))).append(" bonus");
        }
        return b.toString();
    }
    static View build(MainActivity a){
        Ui u=a.u;
        long now=System.currentTimeMillis();
        boolean month=a.boardPeriod==Leaderboard.Period.MONTH;
        List<Leaderboard.Ride> rides=a.house.scores();
        List<Leaderboard.Entry> entries=Leaderboard.calculate(rides,Household.boardFor(a.rider),a.boardMetric,a.boardPeriod,now,
                ChallengeCenter.monthBonus(a,now));
        LinearLayout page=u.column();
        LinearLayout controls=u.row();
        controls.setPadding(a.padL(),u.m(18),a.padR(),u.m(14));
        controls.addView(u.segmented(new String[]{Ui.date(now,"MMMM yyyy"),"All time"},month?0:1,i->{
            a.boardPeriod=i==0?Leaderboard.Period.MONTH:Leaderboard.Period.ALL;
            a.show(MainActivity.Screen.BOARD);
        }));
        controls.addView(u.fill());
        Leaderboard.Metric[] metrics=Leaderboard.Metric.values();
        controls.addView(u.segmented(new String[]{"Zone points","Distance","Ride time","Work","Rides"},
                Arrays.asList(metrics).indexOf(a.boardMetric),i->{
            a.boardMetric=metrics[i];
            a.show(MainActivity.Screen.BOARD);
        }));
        page.addView(controls);
        // Up to four riders side by side; more go to further pages.
        LinearLayout field=u.row();
        field.setGravity(Gravity.CENTER);
        LinearLayout footer=u.row();
        footer.setPadding(a.padL(),u.m(8),a.padR(),u.m(18));
        if(a.house.prizeOn(a.rider,now)){
            TextView prize=Studio.action(u,Ui.money(a.house.monthlyDollars())+" monthly prize",()->prizes(a,rides,now));
            prize.setTextColor(GOLD);
            footer.addView(prize);
        }
        if(entries.size()>4){
            TextView range=u.text("",T_BODY,TEXT,SEMIBOLD);
            class Pager {
                final int pages=(entries.size()+3)/4;
                int pageIndex;
                final View prev=Studio.arrow(u,true,"Previous riders",()->render(pageIndex-1));
                final View next=Studio.arrow(u,false,"Next riders",()->render(pageIndex+1));

                void render(int index){
                    if(index<0 || index>=pages)return;
                    pageIndex=index;
                    int first=(entries.size()*index+pages-1)/pages;
                    int end=(entries.size()*(index+1)+pages-1)/pages;
                    compare(a,field,entries.subList(first,end),rides,now);
                    range.setText((first+1)+"–"+end+" of "+entries.size());
                    Ui.enable(prev,index>0);Ui.enable(next,index+1<pages);
                }
            }
            Pager pager=new Pager();
            footer.addView(pager.prev);footer.addView(range);footer.addView(pager.next);
            pager.render(0);
        }else compare(a,field,entries,rides,now);
        ScrollView scroll=new ScrollView(a);
        scroll.setFillViewport(true);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
        scroll.addView(field,new FrameLayout.LayoutParams(-1,-2));
        page.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        String hint="";
        if(!a.house.historyReadable())hint="Couldn’t read saved rides.";
        else if(entries.isEmpty() || a.boardMetric.score(entries.get(0))==0){
            boolean any=entries.stream().anyMatch(e->e.rideCount>0);
            hint=!any?(month?"No rides this month":"No saved rides"):
                    a.boardMetric==Leaderboard.Metric.POINTS?"Zone points need a heart rate and the rider’s max heart rate.":"No bike readings recorded.";
        }
        TextView note=Studio.lines(u,hint,21,TERTIARY,REGULAR,2,17);
        note.setGravity(Gravity.CENTER);
        footer.addView(note,Ui.weight(1));
        String unset=a.boardMetric==Leaderboard.Metric.POINTS?withoutMax(a,entries):null;
        if(unset!=null)footer.addView(Studio.action(u,"Set "+riderName(unset)+"’s max heart rate",
                ()->HeartSheet.max(a,u,a.house,unset,()->a.show(MainActivity.Screen.BOARD))));
        footer.addView(Studio.action(u,"Personal bests",()->{
            Ui.Sheet sheet=u.sheet("Personal bests",null);
            sheet.body.addView(u.space(28));
            sheet.body.addView(bests(a,rides,now));
            sheet.action("Done",Style.PRIMARY,null,true).show(880);
        }));
        footer.addView(Studio.action(u,"Scoring",()->scoring(a)));
        page.addView(footer);
        return page;
    }
    /** Who can't earn zone points yet: the current rider first, then the others on the board. */
    private static String withoutMax(MainActivity a,List<Leaderboard.Entry> entries){
        if(a.house.zoneMaxHeart(a.rider)==0)return a.rider;
        for(Leaderboard.Entry e:entries)if(a.house.zoneMaxHeart(e.rider)==0)return e.rider;
        return null;
    }

    private static void compare(MainActivity a,LinearLayout field,List<Leaderboard.Entry> group,List<Leaderboard.Ride> rides,long now){
        Ui u=a.u;
        field.removeAllViews();
        for(int i=0;i<group.size();i++){
            if(i>0 && group.size()==2){
                TextView vs=u.text("vs",sp(40),IDLE,SEMIBOLD);
                vs.setGravity(Gravity.CENTER);
                field.addView(vs,new LinearLayout.LayoutParams(u.m(96),-2));
            }
            Leaderboard.Entry entry=group.get(i);
            int color=riderColor(entry.rider);
            LinearLayout column=u.column();
            column.setGravity(Gravity.CENTER);
            column.setPadding(u.m(40),u.m(22),u.m(40),u.m(22));
            GradientDrawable glow=new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                    new int[]{alpha(color,.16f),alpha(color,0)});
            glow.setGradientType(GradientDrawable.RADIAL_GRADIENT);
            glow.setGradientRadius(u.m(group.size()==4?210:a.boardPeriod==Leaderboard.Period.MONTH?242:214));
            glow.setGradientCenter(.5f,.5f);
            column.setBackground(glow);
            column.addView(u.avatar(entry.rider,100));
            column.addView(u.space(22));
            String rank=entry.rank==0?"":"#"+entry.rank+"   ";
            TextView name=Studio.lines(u,rank+riderName(entry.rider),38,TEXT,SEMIBOLD,1,22);
            name.setGravity(Gravity.CENTER);
            name.setContentDescription(rank+riderName(entry.rider));
            column.addView(name,new LinearLayout.LayoutParams(-1,u.m(50)));
            String value=score(a.boardMetric,entry);
            TextView score=Studio.lines(u,figure(value,sp(34)),104,"—".equals(value)?IDLE:TEXT,CONDENSED,1,44);
            score.setGravity(Gravity.CENTER);
            column.addView(score,new LinearLayout.LayoutParams(-1,u.m(128)));
            column.addView(u.space(24));
            String count=entry.rideCount+(entry.rideCount==1?" ride":" rides");
            if(a.boardPeriod==Leaderboard.Period.MONTH){
                boolean[] days=Leaderboard.monthRideDays(rides,entry.rider,now);
                int today=HomeTime.day(now).getDayOfMonth(),total=0;
                LinearLayout marks=u.row();
                for(int day=1;day<=days.length;day++){
                    boolean active=days[day-1];
                    if(active)total++;
                    View mark=new View(a);
                    mark.setBackground(u.shape(active?color:day>today?LINE:DARK_EDGE,3));
                    LinearLayout.LayoutParams lp=new LinearLayout.LayoutParams(0,u.m(day==today?24:12),1);
                    int gap=u.m(group.size()>3?2:3);
                    lp.setMargins(gap,0,gap,0);
                    marks.addView(mark,lp);
                }
                int width=a.getResources().getDisplayMetrics().widthPixels/group.size()-u.m(142);
                column.addView(marks,new LinearLayout.LayoutParams(Math.max(0,Math.min(u.m(564),width)),u.m(28)));
                column.addView(u.space(14));
                count+="  ·  "+total+(total==1?" active day":" active days");
            }else count+="  ·  "+Ui.clock(entry.durationMs);
            column.addView(u.text(count,sp(23),SECONDARY,MEDIUM),Ui.wrap());
            field.addView(column,new LinearLayout.LayoutParams(0,-2,1));
        }
        u.enter(field,15);
    }

    private static void scoring(MainActivity a){
        Ui u=a.u;
        Ui.Sheet sheet=u.sheet("Scoring","Saved rides · "+HomeTime.zone().getId());
        sheet.body.addView(u.space(24));
        sheet.body.addView(u.sectionHead("Heart zone",u.eyebrow("Points per minute")));
        for(int zone=1;zone<=5;zone++){
            LinearLayout row=u.row();
            row.setMinimumHeight(u.m(62));
            row.addView(u.dot(HeartSheet.zoneColor(zone),8));row.addView(u.space(16));
            row.addView(u.text(zone+" · "+Effort.ZONE_NAMES[zone-1],T_BODY,TEXT,MEDIUM),Ui.weight(1));
            row.addView(u.rowValue(HeartSheet.pointsPerMinute(zone)));
            sheet.body.addView(row);
        }
        sheet.body.addView(u.divider());
        sheet.body.addView(u.space(24));
        sheet.body.addView(u.caption("Every second in a zone counts. The zones follow each rider’s max heart rate, set in the heart rate sheet."));
        if(a.house.prizeOn(a.rider,System.currentTimeMillis())){
            sheet.body.addView(u.space(12));
            sheet.body.addView(u.caption("The monthly prize includes challenge bonuses. Tied leaders split the prize."));
        }
        int undated=a.house.undatedCount();
        if(undated>0)sheet.body.addView(u.caption(undated+" undated "+(undated==1?"ride":"rides")+" in All time only."));
        sheet.action("Done",Style.PRIMARY,null,true).show(520);
    }

    private static View bests(MainActivity a,List<Leaderboard.Ride> rides,long now){
        Ui u=a.u;
        LinearLayout col=u.column(),header=u.row();
        header.addView(u.eyebrow("Rider"),Ui.weight(1.3f));
        for(String title:new String[]{"Distance","Time","Work","Avg power"}){
            TextView label=u.eyebrow(title);
            label.setGravity(Gravity.END);
            header.addView(label,Ui.weight(1));
        }
        col.addView(header);
        col.addView(u.space(12));
        for(String id:Household.boardFor(a.rider)){
            PersonalStats stats=PersonalStats.calculate(rides,id,now);
            LinearLayout row=u.row();
            row.setMinimumHeight(u.m(80));
            row.addView(u.riderLabel(id,T_BODY),Ui.weight(1.3f));
            String[] values={stats.longestMeters>0?Ui.miles(stats.longestMeters)+" mi":"—",
                    stats.longestMs>0?Ui.clock(stats.longestMs):"—",
                    stats.mostWorkJ>0?Ui.kj(stats.mostWorkJ):"—",
                    stats.bestAverageWatts>0?Math.round(stats.bestAverageWatts)+" W":"—"};
            for(String value:values){
                TextView t=u.text(value,T_SUBHEAD,"—".equals(value)?IDLE:TEXT,MEDIUM);
                t.setGravity(Gravity.END);
                row.addView(t,Ui.weight(1));
            }
            col.addView(row);
        }
        return col;
    }

    private static void prizes(MainActivity a,List<Leaderboard.Ride> rides,long now){
        Ui u=a.u;
        Prize.Bonus bonus=ChallengeCenter.bonus(a);
        Prize.Month current=Prize.current(rides,Household.competitors(),now,bonus);
        List<Prize.Month> months=Prize.completed(rides,Household.competitors(),a.house.prizeStart(),now,bonus,a.house.monthlyDollars());
        Ui.Sheet sheet=u.sheet(Ui.money(a.house.monthlyDollars())+" monthly prize",RaceMath.daysLeftText(now));
        sheet.body.addView(u.space(24));
        for(String id:Household.competitors()){
            String detail=current.bonus(id)>0?ZoneScore.text(current.points(id))+" + "+ZoneScore.text(current.bonus(id))+" bonus":null;
            sheet.body.addView(u.listRow(riderName(id),detail,u.number(figure(ZoneScore.text(current.total(id))+" pts",sp(22)),N_MEDIUM),null));
        }
        sheet.body.addView(u.space(24));
        sheet.body.addView(funds(a,months,sheet));
        if(!months.isEmpty()){
            sheet.body.addView(u.space(32));
            sheet.body.addView(u.sectionHead("Past months",null));
            for(Prize.Month m:months){
                String outcome=m.winners.isEmpty()?"No winner":m.winners.size()>1?"Tie · "+Ui.money(m.dollars.get(m.winners.get(0)))+" each":
                        riderName(m.winners.get(0))+" · "+Ui.money(a.house.monthlyDollars());
                sheet.body.addView(u.listRow(Ui.date(m.startMs,"MMMM yyyy"),monthLine(m,Ui::riderName),u.rowValue(outcome),null));
            }
        }
        sheet.action("Done",Style.PRIMARY,null,true).show(700);
    }

    /** Each rider's fund: what it's for, what it has won, its target. Tap one to edit it. */
    private static View funds(MainActivity a,List<Prize.Month> months,Ui.Sheet sheet){
        Ui u=a.u;Map<String,Integer> totals=Prize.totals(months,Household.competitors());
        LinearLayout c=u.column();
        c.addView(u.sectionHead("Funds",null));
        View[] items=new View[Household.competitors().size()];
        for(int i=0;i<items.length;i++){
            String name=Household.competitors().get(i);int won=Prize.monthsWon(months,name);long target=a.house.fundTarget(name);int total=totals.get(name);
            LinearLayout row=u.column();row.setPadding(0,u.m(20),0,u.m(20));
            LinearLayout top=u.row();
            LinearLayout words=u.column();
            words.addView(u.text(riderName(name)+" · "+a.house.fundName(name),T_SUBHEAD,TEXT,MEDIUM));words.addView(u.space(6));
            String progress=won+(won==1?" win":" wins")+(target>0?"  ·  "+Ui.money(target)+" goal":"");
            words.addView(u.caption(progress));
            top.addView(words,Ui.weight(1));top.addView(u.space(24));
            TextView amount=u.number(Ui.money(total),N_MEDIUM);amount.setTextColor(total>0?GOLD:TERTIARY);top.addView(amount);
            top.addView(u.space(20));top.addView(u.glyph(R.drawable.ic_chevron,IDLE,20));
            row.addView(top);
            if(target>0 && total>0){row.addView(u.space(16));row.addView(u.meter().set(Math.min(1f,total/(float)target),GOLD));}
            row.setContentDescription(riderName(name)+"’s "+a.house.fundName(name)+" fund");
            u.tappable(row,8,()->sheet.close(()->a.editFund(name)));
            items[i]=row;
        }
        u.rows(c,items);
        return c;
    }

    // ---- Shared by the stats screens (History, the ride's charts, the race panel) ----
    /** A figure with its letters as quieter, smaller units: "40.27 mi", "2h 5m", "1236 kJ" (unit size in sp). */
    static CharSequence figure(String s,float unitSp){
        SpannableStringBuilder b=new SpannableStringBuilder(s);
        for(int i=0;i<s.length();){
            if(!Character.isLetter(s.charAt(i))){i++;continue;}
            int j=i;while(j<s.length() && Character.isLetter(s.charAt(j)))j++;
            int from=i>0 && s.charAt(i-1)==' '?i-1:i;
            b.setSpan(new AbsoluteSizeSpan(Math.round(unitSp),true),from,j,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            b.setSpan(new ForegroundColorSpan(TERTIARY),from,j,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            b.setSpan(new TypefaceSpan(Ui.face(REGULAR)),from,j,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            i=j;
        }
        return b;
    }
}
