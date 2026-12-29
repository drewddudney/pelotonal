package app.homegym.bike;

import android.view.*;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/** What the Board opens: what the month pays with everybody's fund and the months before (or, without a prize, those months alone), personal bests, and how the race is scored. The challenges' sheets have the same frame. */
final class BoardSheets {
    private BoardSheets(){}

    /** A wide sheet in the middle of the screen with its head; {@code into} gets the padded column. */
    static LinearLayout page(Ui u,Ui.Sheet s,int wide){
        s.wide(wide);LinearLayout page=u.column();page.setPadding(u.m(64),u.m(48),u.m(64),u.m(60));s.body.addView(page,Ui.lp(-1,-2));return page;
    }
    static View close(Ui u,Ui.Sheet s){return u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->s.close(null));}
    private static LinearLayout.LayoutParams under(Ui u,float px){LinearLayout.LayoutParams p=Ui.lp(-1,-2);p.topMargin=u.m(px);return p;}
    /** Equal columns with a gap between them, at most {@code each} in a row. */
    private static void grid(Ui u,LinearLayout into,List<View> parts,int each,float gap,float between){
        LinearLayout row=null;
        for(int i=0;i<parts.size();i++){
            if(i%each==0){row=u.row();row.setGravity(Gravity.TOP);into.addView(row,under(u,i==0?0:between));}
            LinearLayout.LayoutParams p=Ui.weight(1);if(i%each>0)p.leftMargin=u.m(gap);row.addView(parts.get(i),p);
        }
        for(int i=parts.size();i%each!=0;i++){LinearLayout.LayoutParams p=Ui.weight(1);p.leftMargin=u.m(gap);row.addView(new View(u.context),p);}
    }

    // ---------------------------------------------------------------- The prize
    static void prize(MainActivity a){
        // This month as the Board has it, with the ride that is going on. The months before are saved ones either way.
        Ui u=a.u;long now=System.currentTimeMillis();List<Leaderboard.Ride> rides=RaceNow.with(a.house.scores(),RaceNow.ride(a.rideService,now));List<String> racers=Household.racers();
        Race rules=Household.race();Prize.Bonus bonus=ChallengeCenter.bonus(a);CalorieRace race=a.house.calorieRace();
        Prize.Month current=Prize.current(rides,racers,now,rules,bonus,race);int dollars=current.rule.dollars;
        List<Prize.Month> months=Prize.completed(rides,racers,now,rules,bonus,race);Map<String,Integer> won=Prize.totals(months,racers);
        Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=page(u,s,racers.size()>2?1720:1560);

        LinearLayout head=u.row();TextView amount=u.number(Ui.money(dollars),sp(112));amount.setTextColor(GOLD);amount.setLetterSpacing(-.03f);
        head.setBaselineAligned(false);head.addView(amount,Ui.tight(amount,.06f,Ui.wrap()));head.addView(u.space(32));
        LinearLayout words=u.column();TextView name=u.title(Ui.date(now,"MMMM")+" Prize");name.setTextSize(sp(44));words.addView(name);words.addView(u.space(6));
        words.addView(u.text(RaceMath.daysLeftText(now),sp(24),TERTIARY,MEDIUM));head.addView(words,Ui.weight(1));head.addView(close(u,s));page.addView(head,Ui.lp(-1,-2));

        long best=1;for(String id:racers)best=Math.max(best,current.total(id));
        List<View> people=new ArrayList<>();
        for(String id:racers){
            LinearLayout c=u.column(),top=u.row();top.addView(u.avatar(id,64));top.addView(u.space(24));
            LinearLayout who=u.column();who.addView(u.riderLabel(id,sp(28)));who.addView(u.space(12));
            TextView total=u.number(current.total(id)>0?BoardScreen.figure(RaceText.words(current.metric(),current.total(id)),sp(24)):"—",sp(64));if(current.total(id)==0)total.setTextColor(IDLE);
            Ui.fit(total,24);who.addView(total,Ui.tight(total,.04f,Ui.lp(-1,-2)));top.addView(who,Ui.weight(1));c.addView(top,Ui.lp(-1,-2));
            top.setClipChildren(false);c.setClipChildren(false); // the comma hangs below the tight line
            Ui.Meter bar=u.meter().set(current.total(id)/(float)best,riderColor(id));c.addView(bar,new LinearLayout.LayoutParams(-1,u.m(14)));((LinearLayout.LayoutParams)bar.getLayoutParams()).topMargin=u.m(26);
            String made=current.calories()?BoardScreen.calorieNote(race,id,now):current.bonusScore(id)>0?BoardScreen.ridden(current,id):"";
            if(!made.isEmpty()){c.addView(u.space(14));c.addView(u.text(made,sp(24),TERTIARY,MEDIUM));}
            c.addView(fund(a,s,id,won.get(id),Prize.monthsWon(months,id)),under(u,22));people.add(c);
        }
        LinearLayout all=u.column();grid(u,all,people,racers.size()==4?4:Math.min(3,Math.max(2,racers.size())),72,40);page.addView(all,under(u,44));

        if(!months.isEmpty()){
            page.addView(u.heading("Past Months"),under(u,44));page.addView(u.space(8));
            View[] rows=new View[months.size()];for(int i=0;i<rows.length;i++)rows[i]=month(u,months.get(i));
            u.rows(page,rows);
        }
        s.show();
    }
    /** What a person saves for, what the months have paid into it, and how far that is. Tap it to change it. */
    private static View fund(MainActivity a,Ui.Sheet s,String id,int saved,int wins){
        Ui u=a.u;long target=a.house.fundTarget(id);String name=a.house.fundName(id);
        LinearLayout f=u.column(),line=u.row(),words=u.column();
        words.addView(Ui.lines(u.text(name,sp(28),TEXT,SEMIBOLD),1));words.addView(u.space(6));
        words.addView(u.text(wins+(wins==1?" win":" wins")+(target>0?" · "+Ui.money(target)+" goal":""),sp(22),TERTIARY,MEDIUM));line.addView(words,Ui.weight(1));line.addView(u.space(20));
        TextView sum=u.number(Ui.money(saved),sp(46));sum.setTextColor(saved>0?GOLD:TERTIARY);line.addView(sum);line.addView(u.space(12));line.addView(u.glyph(R.drawable.ic_chevron,TERTIARY,28));
        f.addView(line,Ui.lp(-1,-2));
        if(target>0){f.addView(u.space(16));f.addView(u.meter().set(Math.min(1f,saved/(float)target),GOLD));}
        f.setPadding(0,u.m(20),0,u.m(20));f.setMinimumHeight(u.m(104));f.setContentDescription(riderName(id)+"’s "+name+" fund");
        return u.tappable(f,16,()->s.close(()->a.editFund(id)));
    }
    /** A month that's over: everybody's bar with what it came to, and who has the money. */
    private static View month(Ui u,Prize.Month m){
        Map<String,Long> totals=new LinkedHashMap<>();for(String id:m.riders())totals.put(id,m.total(id));
        List<String> winners=m.complete?m.winners:Collections.emptyList();
        String paid=!winners.isEmpty() && m.rule.dollars>0?Ui.money(m.dollars.get(winners.get(0)))+(winners.size()>1?" each":""):"";
        LinearLayout r=u.row();r.setPadding(0,u.m(22),0,u.m(22));r.setMinimumHeight(u.m(112));
        r.addView(u.text(Ui.date(m.startMs,"MMMM yyyy"),sp(28),TEXT,SEMIBOLD),new LinearLayout.LayoutParams(u.m(310),-2));
        long best=1;for(long total:totals.values())best=Math.max(best,total);
        LinearLayout bars=u.column();
        for(String id:totals.keySet()){
            long total=totals.get(id);LinearLayout line=u.row();if(bars.getChildCount()>0)bars.addView(u.space(10));
            line.addView(u.avatar(id,24));line.addView(u.space(16));line.addView(u.meter().set(total/(float)best,riderColor(id)),new LinearLayout.LayoutParams(0,u.m(10),1));line.addView(u.space(20));
            line.addView(u.text(total>0?BoardScreen.ridden(m,id):"—",sp(24),total>0?SECONDARY:IDLE,MEDIUM),new LinearLayout.LayoutParams(u.m(320),-2));
            bars.addView(line,Ui.lp(-1,-2));
        }
        r.addView(bars,Ui.weight(1));r.addView(u.space(32));
        LinearLayout end=u.row();end.setGravity(Gravity.CENTER_VERTICAL|Gravity.END);
        if(winners.isEmpty())end.addView(u.text(m.complete?"No winner":waiting(m),sp(24),TERTIARY,MEDIUM));
        else{
            for(String id:winners){end.addView(u.avatar(id,37));end.addView(u.space(winners.size()>1?8:16));}
            LinearLayout who=u.column();who.addView(Ui.lines(u.text(winners.size()>1?"Tie":riderName(winners.get(0)),sp(24),TEXT,SEMIBOLD),1),Ui.wrap());
            if(!paid.isEmpty()){who.addView(u.space(4));who.addView(u.text(paid,sp(26),GOLD,SEMIBOLD),Ui.wrap());}end.addView(who,Ui.wrap());
        }
        r.addView(end,new LinearLayout.LayoutParams(u.m(330),-2));
        return r;
    }
    /** The finished months of a race that pays nothing: who had how much, and who had the most. */
    static void past(MainActivity a){
        Ui u=a.u;long now=System.currentTimeMillis();
        List<Prize.Month> months=Prize.completed(a.house.scores(),Household.racers(),now,Household.race(),ChallengeCenter.bonus(a),a.house.calorieRace());
        Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=page(u,s,1560);page.addView(u.sheetHead("Past Months",null,close(u,s)));page.addView(u.space(24));
        View[] rows=new View[months.size()];
        for(int i=0;i<rows.length;i++)rows[i]=month(u,months.get(i));
        u.rows(page,rows);s.show();
    }
    /** A calorie month that's over: whose iPhone still owes its final number. */
    private static String waiting(Prize.Month m){
        List<String> names=new ArrayList<>();
        for(String rider:m.riders()){CalorieRace.Total t=m.burned.get(rider);if(t==null || !t.isFinal())names.add(riderName(rider));}
        return "Waiting for "+(names.size()==1?names.get(0)+"’s iPhone":names.size()==2?"both iPhones":names.size()+" iPhones");
    }

    // ---------------------------------------------------------------- Personal bests
    /** Everybody's four best rides: large figures, each with a bar against the best in the house. */
    static void bests(MainActivity a){
        Ui u=a.u;long now=System.currentTimeMillis();List<Leaderboard.Ride> rides=a.house.scores();List<String> people=Household.boardFor(a.rider);
        Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=page(u,s,1640);page.addView(u.sheetHead("Personal Bests",null,close(u,s)));page.addView(u.space(20));
        double[][] all=new double[people.size()][];double[] best=new double[4];
        for(int i=0;i<all.length;i++){
            PersonalStats p=PersonalStats.calculate(rides,people.get(i),now);all[i]=new double[]{p.longestMeters,p.longestMs,p.mostWorkJ,p.bestAverageWatts};
            for(int k=0;k<4;k++)best[k]=Math.max(best[k],all[i][k]);
        }
        LinearLayout names=u.row();names.addView(new View(a),new LinearLayout.LayoutParams(u.m(300),1));
        for(String name:new String[]{"Distance","Time","Work","Average Power"}){LinearLayout.LayoutParams p=Ui.weight(1);p.leftMargin=u.m(40);names.addView(u.text(name,sp(24),TERTIARY,MEDIUM),p);}
        page.addView(names,Ui.lp(-1,-2));
        for(int i=0;i<all.length;i++){
            LinearLayout r=u.row();r.setPadding(0,u.m(26),0,u.m(i+1<all.length?26:0));String id=people.get(i);
            LinearLayout who=u.row();who.addView(u.avatar(id,59));who.addView(u.space(20));who.addView(u.riderLabel(id,sp(28)),Ui.weight(1));r.addView(who,new LinearLayout.LayoutParams(u.m(300),-2));
            for(int k=0;k<4;k++){
                double v=all[i][k];String words=!(v>0)?"—":k==0?Ui.miles(v)+" mi":k==1?Ui.clock((long)v):k==2?Ui.kj(v):Math.round(v)+" W";
                LinearLayout c=u.column();TextView n=u.number(BoardScreen.figure(words,sp(24)),sp(60));n.setSingleLine(true);if(!(v>0))n.setTextColor(IDLE);
                c.addView(n,Ui.tight(n,.05f,Ui.lp(-1,-2)));c.addView(u.space(18));c.addView(u.meter().set(best[k]>0?(float)(v/best[k]):0,riderColor(id)));
                LinearLayout.LayoutParams p=Ui.weight(1);p.leftMargin=u.m(40);r.addView(c,p);
            }
            page.addView(r,Ui.lp(-1,-2));
        }
        s.show();
    }

    // ---------------------------------------------------------------- How it's scored
    static void scoring(MainActivity a){
        if(Household.raceMetric(a.rider,System.currentTimeMillis())==Leaderboard.Metric.CALORIES){calories(a);return;}
        Ui u=a.u;Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=page(u,s,1240);
        page.addView(u.sheetHead("How Points Work","Points for every minute in a heart zone",close(u,s)));
        // The harder the zone, the higher the step.
        LinearLayout steps=u.row();steps.setGravity(Gravity.BOTTOM);steps.setBaselineAligned(false);
        for(int zone=1;zone<=5;zone++){
            LinearLayout c=u.column();c.setGravity(Gravity.BOTTOM);
            TextView n=u.number(HeartSheet.pointsPerMinute(zone),sp(60));c.addView(n,Ui.tight(n,.04f,Ui.wrap()));
            View step=new View(a);step.setBackground(u.shape(HeartSheet.zoneColor(zone),24/1.5f));LinearLayout.LayoutParams tall=Ui.lp(u.m(96),u.m(30+ZoneScore.QUARTERS[zone-1]*18));tall.topMargin=u.m(18);tall.bottomMargin=u.m(20);c.addView(step,tall);
            c.addView(u.text("Zone "+zone,sp(26),TEXT,SEMIBOLD));c.addView(u.space(4));c.addView(u.text(Effort.ZONE_NAMES[zone-1],sp(22),TERTIARY,MEDIUM));
            LinearLayout.LayoutParams p=Ui.weight(1);if(zone>1)p.leftMargin=u.m(24);steps.addView(c,p);
        }
        page.addView(steps,new LinearLayout.LayoutParams(-1,u.m(430)));page.addView(u.space(36));
        note(u,page,"Every second counts, once the ride is saved. "+(a.house.typedMaxHeart(a.rider)>0?"Your max heart rate sets your zones.":"Apple Health sets your zones."));
        if(a.house.prizeOn(a.rider,System.currentTimeMillis()))note(u,page,Household.rule().paysBonus()?"The prize also counts challenge bonuses. Tied leaders split it.":"Tied leaders split the prize.");
        else if(Household.rule().paysBonus())note(u,page,"Challenge bonuses count too.");
        int undated=a.house.undatedCount();
        if(undated>0)note(u,page,undated+(undated==1?" ride has":" rides have")+" no date and "+(undated==1?"counts":"count")+" in All Time only.");
        s.show();
    }
    private static void note(Ui u,LinearLayout page,String words){page.addView(u.text(words,sp(26),SECONDARY,MEDIUM),under(u,10));}

    /** The calorie race: the Move ring, and how much of each person's calories counts where that isn't all of them. */
    private static void calories(MainActivity a){
        Ui u=a.u;Race.Rule rule=Household.rule();Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=page(u,s,1240);
        page.addView(u.sheetHead("How Calories Work",null,close(u,s)));
        LinearLayout top=u.row();top.addView(new Ui.Ring(a,u.m(34)).set(.82f,0,RED),new LinearLayout.LayoutParams(u.m(220),u.m(220)));top.addView(u.space(48));
        LinearLayout words=u.column();words.addView(u.text("Everything on the red Move ring counts, all day, not just rides.",sp(36),TEXT,SEMIBOLD));words.addView(u.space(14));
        words.addView(u.text("Each iPhone shares its own month.",sp(26),TERTIARY,MEDIUM));top.addView(words,Ui.weight(1));page.addView(top,under(u,36));
        List<View> people=new ArrayList<>();
        if(!rule.percent.isEmpty())for(String id:Household.racers()){
            String share=rule.multiplier(id);LinearLayout r=u.row();r.addView(u.avatar(id,75));r.addView(u.space(28));LinearLayout c=u.column();
            c.addView(u.riderLabel(id,sp(28)));c.addView(u.space(12));TextView n=u.number("× "+(share==null?"1":share),sp(72));c.addView(n,Ui.tight(n,.04f,Ui.wrap()));r.addView(c,Ui.weight(1));people.add(r);
        }
        if(!people.isEmpty()){LinearLayout all=u.column();grid(u,all,people,people.size()==2?2:3,48,30);page.addView(all,under(u,48));}
        page.addView(u.space(30));
        if(people.size()==2)note(u,page,"Walking a mile scores the same for both of you.");
        note(u,page,(rule.challenges?"Challenges don’t add to it.":"")+(rule.challenges && rule.dollars>0?" ":"")+(rule.dollars>0?"Tied leaders split the prize.":""));
        s.show();
    }
}
