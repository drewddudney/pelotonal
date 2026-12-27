package app.homegym.bike;

import android.view.*;
import android.widget.*;
import java.time.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The weekly challenges for two riders, on the bike: Home's short words for them (Home's challenge column draws its own rows) and the
 * Challenges sheet (details, what each pays, this month's bonus points and past weeks with the W/L record). Numbers and words come
 * from ChallengeRules; saved rides only.
 */
final class ChallengeViews {
    private ChallengeViews(){}

    private static boolean allZero(ChallengeRules.Progress p){for(long v:p.relative.values())if(v>0)return false;return true;}
    /** A challenge's state in words after a dot, in the colour of who it belongs to. */
    private static TextView state(Ui u,ChallengeRules.Progress p){
        int color;
        switch(p.status){
            case "done":color=GREEN;break;
            case "won":color=riderColor(p.winner);break;
            case "tied":color=GOLD;break;
            case "missed":case "none":color=IDLE;break;
            default:color=p.leader.isEmpty()?SECONDARY:riderColor(p.leader);
        }
        return u.badge(status(p),color,0);
    }
    /** Home's short progress at a row's end: "24 / 85 min", "58% · 0%", "1/2 · 0/2" (riders in their usual order). */
    static String compact(ChallengeRules.Progress p){
        ChallengeRules.Challenge c=p.challenge;
        if(ChallengeRules.COOP.equals(c.kind) && c.target>0)
            return c.type.equals("coop-miles")?RaceMath.miles(p.combined)+" / "+(c.target/100)+" mi":p.combined+" / "+c.target+" min";
        StringBuilder b=new StringBuilder();
        for(String r:p.values.keySet()){
            if(b.length()>0)b.append(" · ");
            if(ChallengeRules.COOP.equals(c.kind)){Long t=c.targets.get(r);long v=p.values.get(r);b.append(t==null?v:Math.min(v,t)).append("/").append(t==null?"—":t);}
            else if(!c.baselines.isEmpty())b.append(p.relative.get(r)/10).append("%");
            else b.append(p.values.get(r));
        }
        return b.toString();
    }
    /** A challenge's state in words, with the riders' names. */
    static String status(ChallengeRules.Progress p){
        switch(p.status){
            case "done":return "Done";
            case "missed":return "Missed";
            case "won":return riderName(p.winner)+" won";
            case "tied":return "Tied";
            case "none":return "No winner";
            default:
                if(ChallengeRules.COOP.equals(p.challenge.kind))return p.percent+"%";
                return !p.leader.isEmpty()?riderName(p.leader)+" leads":allZero(p)?"Not started":"Tied so far";
        }
    }
    static String summary(ChallengeRules.Progress p){
        return p.challenge.title+", "+compact(p)+", "+status(p);
    }
    /** "ends tonight" / "3 days left". */
    static String resets(ChallengeRules.Week w,long now){
        long left=java.time.temporal.ChronoUnit.DAYS.between(HomeTime.day(now),w.monday.plusWeeks(1))-1; // calendar days, so a DST week isn't short a day
        return left<=0?"ends tonight":left==1?"1 day left":left+" days left";
    }

    // ---------------------------------------------------------------- The sheet

    /**
     * The Challenges sheet: a bottom panel with the sheet head, then two columns divided by a rule. On the left each
     * challenge as a plain section (kind and state, title, detail, its bar, each rider's value, what it pays in gold words); on the
     * right this month's bonus points and past weeks, as plain sections with hairline rows. No cards, badges or icon chips.
     */
    static void showSheet(MainActivity a){
        if(Household.pair().size()!=2)return;
        Ui u=a.u;long now=System.currentTimeMillis();
        ChallengeRules.Result r=ChallengeCenter.current(a,now);
        Ui.Sheet s=u.panel(Gravity.BOTTOM,.92f);
        LinearLayout page=u.column();page.setPadding(u.m(72),u.m(12),u.m(72),u.m(56));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        String note=range(r.week)+"  ·  "+resets(r.week,now);
        page.addView(u.sheetHead("Weekly challenges",note,u.iconButton(R.drawable.ic_expand_more,"Close",52,OUTLINE,SECONDARY,()->s.close(null))));
        page.addView(u.space(40));
        LinearLayout cols=u.row();cols.setGravity(Gravity.TOP);page.addView(cols,new LinearLayout.LayoutParams(-1,-2));
        LinearLayout left=u.column(),right=u.column();
        left.setPadding(0,0,u.m(56),0);right.setPadding(u.m(56),0,0,0);
        cols.addView(left,new LinearLayout.LayoutParams(0,-2,1.4f));cols.addView(u.rule());cols.addView(right,new LinearLayout.LayoutParams(0,-2,1));
        if(r.progress.isEmpty())left.addView(u.secondary("No challenges this week."));
        View[] sections=new View[r.progress.size()];
        for(int i=0;i<sections.length;i++){View d=detail(a,r.progress.get(i));d.setPadding(0,i==0?0:u.m(32),0,u.m(32));sections[i]=d;}
        u.rows(left,sections);
        // This month's bonus points: part of the race, never part of the ridden points.
        right.addView(u.sectionHead(Ui.date(Leaderboard.monthStart(now),"MMMM")+" bonus points",null));
        Map<String,Long> bonus=ChallengeCenter.monthBonus(a,now);
        View[] bonusRows=new View[Household.pair().size()];
        for(int i=0;i<bonusRows.length;i++){
            String who=Household.pair().get(i);long b=bonus.containsKey(who)?bonus.get(who):0;
            LinearLayout br=u.row();br.setPadding(0,u.m(16),0,u.m(16));
            br.addView(u.riderLabel(who,T_SUBHEAD),Ui.weight(1));
            br.addView(u.text(ZoneScore.text(b)+" pts",sp(22),b>0?GOLD:TERTIARY,b>0?SEMIBOLD:REGULAR));
            bonusRows[i]=br;
        }
        u.rows(right,bonusRows);
        right.addView(u.space(32));
        // Past weeks, with the W/L record.
        List<ChallengeRules.Result> past=ChallengeCenter.past(a,now,8);
        right.addView(u.sectionHead("Past weeks",null));right.addView(u.space(8));
        if(past.isEmpty())right.addView(u.caption("No completed weeks yet"));
        else{
            ChallengeRules.Record rec=ChallengeRules.record(past,Household.pair());
            LinearLayout score=u.row();score.setGravity(Gravity.TOP);
            for(String who:Household.pair())score.addView(tally(u,Integer.toString(rec.wins.get(who)),riderName(who)+" wins"),Ui.weight(1));
            score.addView(tally(u,Integer.toString(rec.ties),"ties"),Ui.weight(1));
            score.addView(tally(u,rec.coopDone+"/"+rec.coopTotal,"co-ops done"),Ui.weight(1));
            right.addView(score);right.addView(u.space(20));
            View[] weeks=new View[past.size()];
            for(int i=0;i<weeks.length;i++){
                ChallengeRules.Result w=past.get(i);
                LinearLayout wr=u.column();wr.setPadding(0,u.m(18),0,u.m(18));
                wr.addView(u.text(range(w.week),sp(22),TEXT,MEDIUM));wr.addView(u.space(8));
                for(ChallengeRules.Progress p:w.progress){
                    LinearLayout line=u.row();line.setPadding(0,u.m(4),0,u.m(4));
                    int dot=p.status.equals("done")?GREEN:p.status.equals("won")?riderColor(p.winner):p.status.equals("tied")?GOLD:IDLE;
                    line.addView(u.dot(dot,0),new LinearLayout.LayoutParams(u.m(8),u.m(8)));line.addView(u.space(12));
                    line.addView(u.text(p.challenge.title,sp(20),SECONDARY,REGULAR),Ui.weight(1));line.addView(u.space(12));
                    line.addView(u.text(status(p),sp(20),p.status.equals("missed") || p.status.equals("none")?IDLE:TEXT,MEDIUM));
                    wr.addView(line);
                }
                weeks[i]=wr;
            }
            right.addView(u.divider());u.rows(right,weeks);
        }
        s.show();
    }
    /** A number (44 px condensed) over its words, for the past weeks' record. */
    private static View tally(Ui u,String number,String words){
        LinearLayout c=u.column();TextView n=u.number(number,N_MEDIUM);c.addView(n,Ui.tight(n,.12f,Ui.wrap()));c.addView(u.space(12));c.addView(u.caption(words));return c;
    }
    /** One challenge in full: its kind and state, what it is, its bar, where each rider stands, and what it pays. */
    private static View detail(MainActivity a,ChallengeRules.Progress p){
        Ui u=a.u;ChallengeRules.Challenge c=p.challenge;boolean coop=ChallengeRules.COOP.equals(c.kind);
        LinearLayout col=u.column();
        col.addView(u.sectionHead((c.slot.equals(ChallengeRules.WILD)?"Wildcard · ":"")+(coop?"Co-op":"Head-to-head"),state(u,p)));col.addView(u.space(6));
        col.addView(u.title(c.title));col.addView(u.space(10));
        if("coop-days".equals(c.type) || "h2h-days".equals(c.type) || "wild-streak".equals(c.type))
            col.addView(u.caption("10 minutes per ride day"));
        else if("coop-miles".equals(c.type))col.addView(u.caption("Measured distance from both riders"));
        col.addView(u.space(18));
        Ui.Meter bar=u.meter();
        if(coop)bar.set(Math.max(0,Math.min(1,p.percent/100f)),p.status.equals("done")?GREEN:p.status.equals("missed")?IDLE:TEXT);
        else if(allZero(p))bar.set(0,TEXT);
        else{float d=p.percent/100f;bar.segments(new float[]{d,1-d},new int[]{riderColor(Household.pair().get(0)),riderColor(Household.pair().get(Math.min(1,Household.pair().size()-1)))});}
        col.addView(bar);col.addView(u.space(14));
        for(String who:Household.pair()){
            LinearLayout r=u.row();r.setPadding(0,u.m(8),0,u.m(8));
            r.addView(u.riderLabel(who,T_BODY),Ui.weight(1));
            Long base=c.baselines.get(who);
            String target=base==null?"":("h2h-miles".equals(c.type)?RaceMath.miles(base)+" mi":base/60000+" min")+" target  ·  ";
            r.addView(u.text(target+value(c,p,who),T_BODY,SECONDARY,REGULAR));
            col.addView(r);
        }
        col.addView(u.space(12));
        col.addView(u.text(coop?"+"+ZoneScore.text(ChallengeRules.COOP_BONUS)+" pts each":"Win +"+ZoneScore.text(ChallengeRules.WIN_BONUS)+" pts · Tie +"+ZoneScore.text(ChallengeRules.TIE_BONUS)+" pts each",sp(20),GOLD,MEDIUM));
        col.setContentDescription(summary(p));
        return col;
    }
    /** A rider's number in the challenge's own unit. */
    static String value(ChallengeRules.Challenge c,ChallengeRules.Progress p,String who){
        long v=p.values.containsKey(who)?p.values.get(who):0;Long t=c.targets.get(who);
        switch(c.type){
            case "coop-minutes":return (v/60000)+" min";
            case "coop-miles":return RaceMath.miles(v)+" mi";
            case "wild-zone":return (v/60000)+" min in zones 3–5";
            case "coop-days":return Math.min(v,t==null?v:t)+" of "+t+" days";
            case "wild-streak":return v+" of "+t+" days";
            case "h2h-days":return v+(v==1?" day":" days");
            case "h2h-miles":return RaceMath.miles(v)+" mi  ·  "+(p.relative.get(who)/10)+"%";
            case "h2h-longest":return (v/60000)+" min ride  ·  "+(p.relative.get(who)/10)+"%";
            default:return (v/60000)+" min  ·  "+(p.relative.get(who)/10)+"%";
        }
    }
    /** "Oct 12 – 18". */
    static String range(ChallengeRules.Week w){
        LocalDate end=w.monday.plusDays(6);
        String a=Ui.date(w.startMs,"MMM d"),b=end.getMonth()==w.monday.getMonth()?Integer.toString(end.getDayOfMonth()):Ui.date(w.endMs-1,"MMM d");
        return a+" – "+b;
    }
}
