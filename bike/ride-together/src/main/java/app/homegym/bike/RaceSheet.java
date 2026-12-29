package app.homegym.bike;

import android.view.*;
import android.widget.*;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The race between riders, from the Control Center: whether there is one, what a month goes by, and the weekly challenges. Where the
 * home's server has the setting, or the build brings its own home's, this only shows it.
 */
final class RaceSheet {
    private RaceSheet(){}
    /** Mockup px, as wide as the five measures side by side need. */
    private static final int WIDE=1180;

    /** Nobody races alone. */
    static boolean due(){return Household.racers().size()>1;}
    static boolean on(){return Household.rule().on();}
    /** For the Control Center: "Off", "Ride Time". */
    static String state(){return !on()?"Off":name(Household.rule().counts);}
    /** Whether this bike's riders can change it here. */
    private static boolean open(MainActivity a){return Household.own().isEmpty() && !HomeServer.get(a).connected();}

    private static String name(Leaderboard.Metric counts){return counts==Leaderboard.Metric.POINTS?"Zone Points":BoardScreen.name(counts);}
    /** How each is counted, in a line. */
    private static String how(Leaderboard.Metric counts){
        switch(counts){
            case BURNED:return "What each ride took, worked out from its power.";
            case TIME:return "Every minute on the bike.";
            case RIDES:return "One for every saved ride.";
            case POINTS:return "Minutes in heart zones, the harder the more. Needs a heart rate sensor.";
            case CALORIES:return "The red Move ring, all day, from each iPhone.";
            default:return "Miles ridden.";
        }
    }

    static void show(MainActivity a){
        Ui u=a.u;Ui.Sheet s=u.panel(Gravity.CENTER,.94f);LinearLayout page=BoardSheets.page(u,s,WIDE);
        List<String> names=new ArrayList<>();for(String id:Household.racers())names.add(riderName(id));
        page.addView(u.sheetHead("Race",String.join(" · ",names),BoardSheets.close(u,s)));page.addView(u.space(20));
        LinearLayout rows=u.column();page.addView(rows,Ui.lp(-1,-2));
        if(open(a))choose(a,rows);else fixed(a,rows);
        s.show();
    }

    /** The switch, and once it's on what counts and the challenges. */
    private static void choose(MainActivity a,LinearLayout rows){
        Ui u=a.u;Race.Rule race=Household.rule();rows.removeAllViews();
        rows.addView(tall(u,u.listRow("Monthly Race",race.on()?"Starts over on the 1st":"See who does the most each month",u.toggle(race.on()),()->change(a,rows,race.on()?null:Leaderboard.Metric.DISTANCE,false))));
        if(!race.on())return;
        rows.addView(u.divider());
        LinearLayout counts=u.column();counts.setPadding(0,u.m(26),0,u.m(30));counts.addView(u.text("What Counts",T_SUBHEAD,TEXT,MEDIUM));counts.addView(u.space(8));
        String[] labels=new String[Race.CHOICES.size()];for(int i=0;i<labels.length;i++)labels[i]=name(Race.CHOICES.get(i));
        LinearLayout measures=BoardScreen.roomy(u,u.segmented(labels,Race.CHOICES.indexOf(race.counts),i->change(a,rows,Race.CHOICES.get(i),race.challenges)));
        counts.addView(measures,Ui.wrap());counts.addView(u.space(8));counts.addView(u.text(how(race.counts),sp(22),TERTIARY,REGULAR));rows.addView(counts,Ui.lp(-1,-2));
        if(Household.racers().size()!=2)return;
        rows.addView(u.divider());
        rows.addView(tall(u,u.listRow("Weekly Challenges",challenges(race),u.toggle(race.challenges),()->change(a,rows,race.counts,!race.challenges))));
    }
    private static String challenges(Race.Rule race){
        return "Three a week, together and against each other"+(race.counts==Leaderboard.Metric.POINTS?". They add points to the race.":race.counts==Leaderboard.Metric.DISTANCE?". They add miles to the race.":"");
    }
    private static void change(MainActivity a,LinearLayout rows,Leaderboard.Metric counts,boolean challenges){
        if(!a.house.setRace(Household.race().choose(counts,challenges,HomeTime.month(System.currentTimeMillis())))){a.notice("Couldn’t save. Check storage.");return;}
        choose(a,rows);a.raceChanged();
    }

    /** The rules of this month, to read. */
    private static void fixed(MainActivity a,LinearLayout rows){
        Ui u=a.u;Race.Rule race=Household.rule();List<View> all=new ArrayList<>();
        if(!race.on())all.add(tall(u,u.listRow("Monthly Race","Set on your home server",u.rowValue("Off"),null)));
        else{
            String how=how(race.counts);
            all.add(tall(u,u.listRow("What Counts",how.substring(0,how.length()-1),u.rowValue(name(race.counts)),null))); // a row has no full stop
            if(race.dollars>0)all.add(tall(u,u.listRow("Prize","For the most each month",u.rowValue(Ui.money(race.dollars)),null)));
            if(Household.racers().size()==2)all.add(tall(u,u.listRow("Weekly Challenges",!race.challenges?challenges(race):race.takesBonus()?"They add "+(race.counts==Leaderboard.Metric.POINTS?"points":"miles")+" to the race":"Just for fun, they don’t add to the race",u.rowValue(race.challenges?"On":"Off"),null)));
        }
        u.rows(rows,all.toArray(new View[0]));
        rows.addView(u.space(20));rows.addView(u.text(HomeServer.get(a).connected()?"Set on your home server.":"Only for this home.",sp(22),TERTIARY,REGULAR));
    }
    /** As high as every target during a ride. */
    private static LinearLayout tall(Ui u,LinearLayout row){row.setMinimumHeight(u.m(112));return row;}
}
