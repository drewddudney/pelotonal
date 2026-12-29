package app.homegym.bike;

import android.view.*;
import android.widget.*;
import java.time.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The weekly challenges of two riders: the short words for them on Home and the riding page, and the sheet with this week's three
 * (a ring the two fill together, or two bars against each other), what they pay and how the weeks before went. Numbers and words
 * come from ChallengeRules; saved rides only.
 */
final class ChallengeViews {
    private ChallengeViews(){}

    // ---- In few words ----
    static String compact(ChallengeRules.Progress p){return compact(p,Ui::riderName);}
    /**
     * Where a challenge stands, in one line under its title: "24 of 85 min" together, "Alex 58% · Sam 0%" against each other, and
     * "Alex 1 · Sam 1 of 4 days" where each has the same goal (riders in household order).
     */
    static String compact(ChallengeRules.Progress p,java.util.function.Function<String,String> name){
        ChallengeRules.Challenge c=p.challenge;boolean coop=ChallengeRules.COOP.equals(c.kind),same=new HashSet<>(c.targets.values()).size()==1;
        if(coop && c.target>0)return c.type.equals("coop-miles")?RaceMath.miles(p.combined)+" of "+(c.target/100)+" mi":p.combined+" of "+c.target+" min";
        StringBuilder b=new StringBuilder();String goal="";
        for(String r:p.values.keySet()){
            long v=p.values.get(r);b.append(b.length()>0?" · ":"").append(name.apply(r)).append(' ');
            if(!coop){b.append(c.baselines.isEmpty()?amount(c,v):p.relative.get(r)/10+"%");continue;}
            goal=" of "+c.targets.get(r);b.append(Math.min(v,c.targets.get(r))).append(same?"":goal);
        }
        return b+(coop?(same?goal:"")+" days":"");
    }
    /** Render structured scores with the current display names, never the underlying keys. */
    private static String status(ChallengeRules.Progress p){
        if("won".equals(p.status))return riderName(p.winner)+" won";
        if(!p.leader.isEmpty() && p.state.endsWith(" leads"))return riderName(p.leader)+" leads";
        return p.state;
    }
    static String summary(ChallengeRules.Progress p){
        return p.challenge.title+", "+compact(p)+", "+status(p);
    }
    /** "ends tonight" / "3 days left". */
    static String resets(ChallengeRules.Week w,long now){
        long left=java.time.temporal.ChronoUnit.DAYS.between(HomeTime.day(now),w.monday.plusWeeks(1))-1; // calendar days, so a DST week isn't short a day
        return left<=0?"ends tonight":left==1?"1 day left":left+" days left";
    }
    /** "Oct 12 – 18". */
    private static String range(ChallengeRules.Week w){
        LocalDate end=w.monday.plusDays(6);
        String a=Ui.date(w.startMs,"MMM d"),b=end.getMonth()==w.monday.getMonth()?Integer.toString(end.getDayOfMonth()):Ui.date(w.endMs-1,"MMM d");
        return a+" – "+b;
    }

    // ---------------------------------------------------------------- This week
    /** Mockup px: the ring or the bars of a challenge. */
    private static final int GRAPH=240;

    /** Only a race for miles or points takes a bonus. In any other the challenges are for their own sake: no pay and no bonus. */
    static void showSheet(MainActivity a){
        if(Household.pair().size()!=2)return;
        Ui u=a.u;long now=System.currentTimeMillis();ChallengeRules.Result r=ChallengeCenter.current(a,now);
        Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=BoardSheets.page(u,s,1760);
        page.addView(u.sheetHead("Weekly Challenges",range(r.week)+" · "+resets(r.week,now),BoardSheets.close(u,s)));page.addView(u.space(32));
        if(!a.house.historyReadable()){page.addView(u.text("Couldn’t read saved rides",sp(28),TERTIARY,MEDIUM));s.show();return;}
        LinearLayout all=u.row(),side=u.column();all.setGravity(Gravity.TOP);all.setBaselineAligned(false);
        if(r.progress.isEmpty())all.addView(u.text("No challenges this week",sp(28),TERTIARY,MEDIUM),Ui.weight(1));
        for(ChallengeRules.Progress p:r.progress){LinearLayout.LayoutParams one=Ui.weight(1);one.rightMargin=u.m(44);all.addView(challenge(u,r.week,p,now),one);}
        if(pays(now)){bonus(a,side,now);side.addView(u.space(32));}
        past(a,side,ChallengeCenter.past(a,now,8));
        all.addView(side,new LinearLayout.LayoutParams(u.m(372),-2));page.addView(all,Ui.lp(-1,-2));s.show();
    }
    /** One challenge: its kind and how it stands, the picture of it, what it is, where the two are, and what it pays. */
    private static View challenge(Ui u,ChallengeRules.Week week,ChallengeRules.Progress p,long now){
        ChallengeRules.Challenge c=p.challenge;boolean coop=ChallengeRules.COOP.equals(c.kind);LinearLayout col=u.column(),top=u.row(),what=u.column();
        TextView kind=u.text(c.slot.equals(ChallengeRules.WILD)?"Wildcard":coop?"Co-op":"Head-to-head",sp(24),TERTIARY,MEDIUM);kind.setFontFeatureSettings(null);top.addView(kind,Ui.weight(1));
        if(!coop || p.finished())top.addView(Ui.lines(u.text(status(p),sp(24),color(p),SEMIBOLD),1),Ui.wrap());
        col.addView(top,Ui.lp(-1,-2));col.addView(u.space(20));
        col.addView(!coop?against(u,p):c.target>0?together(u,p):each(u,p),new LinearLayout.LayoutParams(coop?u.m(GRAPH):-1,u.m(GRAPH)));col.addView(u.space(24));
        // The names stand on the same line in all three, whether the title takes one line or two.
        what.addView(u.text(c.title,sp(32),TEXT,SEMIBOLD));what.addView(u.space(8));boolean days=c.type.endsWith("-days") || c.type.equals("wild-streak");
        String small=days?"10 minutes per ride day":c.type.equals("coop-miles")?"Measured distance":"";if(!small.isEmpty())what.addView(u.text(small,sp(22),TERTIARY,MEDIUM));
        what.setMinimumHeight(u.m(128));col.addView(what,Ui.lp(-1,-2));
        for(String who:p.values.keySet()){
            LinearLayout r=u.row(),name=u.column();r.setMinimumHeight(u.m(66));r.addView(u.avatar(who,32));r.addView(u.space(16));name.addView(u.riderLabel(who,sp(24)));
            Long usual=c.baselines.get(who);if(usual!=null)name.addView(u.text("Usually "+amount(c,usual),sp(20),TERTIARY,MEDIUM));
            r.addView(name,Ui.weight(1));r.addView(u.space(12));Long target=c.targets.get(who);
            r.addView(u.text(target!=null?Math.min(p.values.get(who),target)+" of "+target+" days":amount(c,p.values.get(who)),sp(26),readable(riderColor(who),SURFACE),SEMIBOLD));col.addView(r,Ui.lp(-1,-2));
        }
        // A co-op pays the month it's done in, a head-to-head the month its week ends in.
        long at=!coop?week.endMs-1:p.doneAt>0?p.doneAt:now;
        if(pays(at)){
            Race.Rule rule=Household.race().at(at);col.addView(u.space(14));
            col.addView(u.text(coop?"+"+rule.bonusText(ChallengeRules.COOP_BONUS)+" each":"Win +"+rule.bonusText(ChallengeRules.WIN_BONUS)+" · Tie +"+rule.bonusText(ChallengeRules.TIE_BONUS)+" each",sp(22),GOLD,SEMIBOLD));
        }
        col.setContentDescription(summary(p));return col;
    }
    /** A target for the two of them: one ring, filled by both in their colours, with the sum in it. */
    private static View together(Ui u,ChallengeRules.Progress p){
        ChallengeRules.Challenge c=p.challenge;boolean miles=c.type.equals("coop-miles");
        long sum=0,target=miles?c.target:c.target*60000L;List<Long> parts=new ArrayList<>(p.values.values());List<String> who=new ArrayList<>(p.values.keySet());for(long v:parts)sum+=v;
        float whole=Math.max(target,sum);FrameLayout f=new FrameLayout(u.context);
        RacePanel.Fill ring=new RacePanel.Fill(u.context,u.m(26)).set(parts.get(0)/whole,parts.get(1)/whole,riderColor(who.get(0)),riderColor(who.get(1)));
        f.addView(ring,new FrameLayout.LayoutParams(-1,-1));ring.post(ring::grow);
        String value=miles?RaceMath.miles(p.combined):Long.toString(p.combined);LinearLayout in=u.column();in.setGravity(Gravity.CENTER_HORIZONTAL);
        TextView n=u.number(value,sp(value.length()>5?46:58));in.addView(n,Ui.tight(n,.05f,Ui.wrap()));in.addView(u.space(10));
        in.addView(u.text("of "+(miles?c.target/100+" mi":c.target+" min"),sp(22),TERTIARY,MEDIUM),Ui.wrap());f.addView(in,new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER));return f;
    }
    /** A target for each of them: a ring for the first around one for the second. */
    private static View each(Ui u,ChallengeRules.Progress p){
        FrameLayout f=new FrameLayout(u.context);int size=GRAPH;
        for(String who:p.values.keySet()){
            f.addView(new Ui.Ring(u.context,u.m(26)).set(Math.min(1f,p.values.get(who)/(float)p.challenge.targets.get(who)),0,riderColor(who)),new FrameLayout.LayoutParams(u.m(size),u.m(size),Gravity.CENTER));size-=72;
        }
        if("done".equals(p.status))f.addView(u.glyph(R.drawable.ic_check,GREEN,64),new FrameLayout.LayoutParams(u.m(64),u.m(64),Gravity.CENTER));
        return f;
    }
    /** Against each other: two bars as high as what each has done, against their own usual or, for days, the week. */
    private static View against(Ui u,ChallengeRules.Progress p){
        FrameLayout f=new FrameLayout(u.context);boolean usual=!p.challenge.baselines.isEmpty();long top=usual?1000:7000;for(long v:p.relative.values())top=Math.max(top,v);
        int x=0;
        for(String who:p.relative.keySet()){
            long v=p.relative.get(who);int tall=Math.max(12,Math.round(180f*v/top));
            View bar=new View(u.context);bar.setBackground(u.shape(v>0?readable(riderColor(who),SURFACE):RAISED,Math.min(24,tall/2f)/1.5f));
            u.at(f,bar,x,GRAPH-tall,96,tall);u.at(f,u.number(usual?v/10+"%":Long.toString(v/1000),sp(40)),x,GRAPH-tall-54,-2,-2);x+=GRAPH-96;
        }
        return f;
    }
    /** An amount in the challenge's own unit: "20.9 mi", "96 min", "3 days". */
    private static String amount(ChallengeRules.Challenge c,long v){
        return c.type.endsWith("-days")?v+(v==1?" day":" days"):c.type.endsWith("-miles")?RaceMath.miles(v)+" mi":v/60000+" min";
    }
    /** The colour of how it stands: whose it is, or green when they did it. */
    private static int color(ChallengeRules.Progress p){
        String who=p.winner.isEmpty()?p.leader:p.winner;
        return p.status.equals("done")?GREEN:!who.isEmpty()?readable(riderColor(who),SURFACE):p.status.equals("tied")?GOLD:TERTIARY;
    }
    /** Whether a bonus earned at this moment still adds to the monthly race. */
    private static boolean pays(long at){return Household.race().at(at).takesBonus();}
    /** This month's bonus: part of the race, never part of what was ridden. */
    private static void bonus(MainActivity a,LinearLayout into,long now){
        Ui u=a.u;Map<String,Long> bonus=ChallengeCenter.monthBonus(a,now);into.addView(u.heading(Ui.date(now,"MMMM")+" Bonus"));into.addView(u.space(12));
        for(String who:Household.pair()){
            long b=bonus.containsKey(who)?bonus.get(who):0;LinearLayout r=u.row();r.setPadding(0,u.m(8),0,u.m(8));r.addView(u.avatar(who,32));r.addView(u.space(16));
            r.addView(u.riderLabel(who,sp(26)),Ui.weight(1));String[] text=Household.race().at(now).bonusText(b).split(" ");
            TextView n=u.number(Ui.withUnit(text[0],text[1],sp(22),MEDIUM),sp(34));n.setTextColor(b>0?GOLD:IDLE);r.addView(n);into.addView(r,Ui.lp(-1,-2));
        }
    }

    // ---------------------------------------------------------------- The weeks before
    /** Who won how often, and a line of three marks for every week. A tap opens them with their names. */
    private static void past(MainActivity a,LinearLayout into,List<ChallengeRules.Result> weeks){
        Ui u=a.u;LinearLayout all=u.column(),head=u.row();head.addView(u.heading("Past Weeks"));all.addView(head);
        if(weeks.isEmpty()){all.addView(u.space(12));all.addView(u.text("No completed weeks yet",sp(24),TERTIARY,MEDIUM));into.addView(all,Ui.lp(-1,-2));return;}
        head.addView(u.space(6));head.addView(u.glyph(R.drawable.ic_chevron,TERTIARY,30));all.addView(u.space(16));
        ChallengeRules.Record record=ChallengeRules.record(weeks,Household.pair());LinearLayout wins=u.row();StringBuilder says=new StringBuilder("Past weeks");
        for(String who:Household.pair()){
            int n=record.wins.get(who);wins.addView(u.avatar(who,32));wins.addView(u.space(14));wins.addView(u.number(Ui.withUnit(Integer.toString(n),n==1?"win":"wins",sp(22),MEDIUM),sp(34)));wins.addView(u.space(36));
            says.append(". ").append(riderName(who)).append(" ").append(n).append(n==1?" win":" wins");
        }
        all.addView(wins);all.addView(u.space(16));
        for(ChallengeRules.Result w:weeks){
            LinearLayout r=u.row();r.setPadding(0,u.m(5),0,u.m(5));r.addView(u.text(range(w.week),sp(24),SECONDARY,MEDIUM),Ui.weight(1));
            for(ChallengeRules.Progress p:w.progress){r.addView(u.space(14));r.addView(mark(u,p,36));}
            all.addView(r,Ui.lp(-1,-2));
        }
        // The ground of a touch reaches a little past the words.
        int in=u.m(16);all.setPadding(in,in,in,in);all.setContentDescription(says);
        LinearLayout.LayoutParams at=Ui.lp(-1,-2);at.leftMargin=at.rightMargin=at.topMargin=at.bottomMargin=-in;into.addView(u.tappable(all,24,()->pastWeeks(a,weeks,record)),at);
    }
    /** How a challenge ended, at a glance: a green check, the winner's picture, "=" for a tie, an empty place. */
    private static View mark(Ui u,ChallengeRules.Progress p,int px){
        if(p.status.equals("won"))return u.avatar(p.winner,Math.round(px/1.5f));
        FrameLayout f=new FrameLayout(u.context);boolean done=p.status.equals("done");f.setBackground(u.oval(done?Ui.alpha(GREEN,.2f):RAISED));
        if(done)f.addView(u.glyph(R.drawable.ic_check,GREEN,px*.62f),new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER));
        else if(p.status.equals("tied"))f.addView(u.text("=",sp(px*.6f),SECONDARY,SEMIBOLD),new FrameLayout.LayoutParams(-2,-2,Gravity.CENTER));
        f.setLayoutParams(new LinearLayout.LayoutParams(u.m(px),u.m(px)));return f;
    }
    /** The four columns of the past weeks: the week, then a challenge each. */
    private static LinearLayout.LayoutParams column(Ui u,int i){
        if(i==0)return new LinearLayout.LayoutParams(u.m(260),-2);
        LinearLayout.LayoutParams p=Ui.weight(1);p.leftMargin=u.m(28);return p;
    }
    /** The last weeks with what they asked and how it ended. */
    private static void pastWeeks(MainActivity a,List<ChallengeRules.Result> weeks,ChallengeRules.Record record){
        Ui u=a.u;Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=BoardSheets.page(u,s,1640);page.addView(u.sheetHead("Past Weeks",null,BoardSheets.close(u,s)));page.addView(u.space(28));
        LinearLayout sums=u.row();
        for(String who:Household.pair()){int n=record.wins.get(who);LinearLayout one=u.row();one.addView(u.avatar(who,59));one.addView(u.space(20));one.addView(u.number(Ui.withUnit(Integer.toString(n),n==1?"win":"wins",sp(24),MEDIUM),sp(64)));sums.addView(one,column(u,sums.getChildCount()));}
        sums.addView(u.number(Ui.withUnit(Integer.toString(record.ties),record.ties==1?"tie":"ties",sp(24),MEDIUM),sp(64)),column(u,2));
        TextView coops=u.number(Ui.withUnit(Integer.toString(record.coopDone),"of "+record.coopTotal+" co-ops",sp(24),MEDIUM),sp(64));coops.setFontFeatureSettings(null);sums.addView(coops,column(u,3));
        page.addView(sums,Ui.lp(-1,-2));page.addView(u.space(28));
        View[] rows=new View[weeks.size()];
        for(int i=0;i<rows.length;i++){
            ChallengeRules.Result w=weeks.get(i);LinearLayout r=u.row();r.setPadding(0,u.m(20),0,u.m(20));r.setBaselineAligned(false);r.addView(u.text(range(w.week),sp(26),TEXT,SEMIBOLD),column(u,0));
            for(ChallengeRules.Progress p:w.progress){
                LinearLayout cell=u.row(),words=u.column();cell.addView(mark(u,p,48));cell.addView(u.space(18));
                words.addView(u.text(p.challenge.title,sp(24),TEXT,MEDIUM));words.addView(u.space(4));words.addView(u.text(status(p),sp(22),color(p),SEMIBOLD));cell.addView(words,Ui.weight(1));r.addView(cell,column(u,1));
            }
            rows[i]=r;
        }
        u.rows(page,rows);s.show();
    }
}
