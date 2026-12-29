package app.homegym.bike;

import android.graphics.*;
import android.graphics.drawable.InsetDrawable;
import android.text.*;
import android.text.style.*;
import android.view.*;
import android.widget.*;
import java.time.*;
import java.time.temporal.ChronoUnit;
import java.time.temporal.TemporalAdjusters;
import java.util.*;
import static app.homegym.bike.Ui.*;

/**
 * The Board: who is ahead this month. One large figure a person beside their picture, under it their month with a bar for every
 * day, and at the foot what the month pays. One or two people share the whole width, three or four stand in columns, more take
 * turns. A month that counts calories has one number a person and nothing per day: a long bar against the leader stands there then.
 *
 * Only the measure that decides the month is a race, with places (and a prize where the home has one); every other one is just the
 * Board. A home without a race has no Board at all (Household.board). A ride that is going
 * on counts as it goes (RaceNow), as on the riding page and in the race panel, and is the white end of today's bar.
 */
final class BoardScreen {
    /** Mockup px: where the people and the foot start, and where This Month | All Time stands whatever the title says. */
    private static final int PEOPLE=236, FOOT=756, SEGMENTS=700;
    /** All Time shows this many weeks, one bar each. */
    private static final int WEEKS=26;

    // ---- Words and sums, without Android: the tests, the race panel and the winner's sheet use them too ----
    /** A person's figure, "—" without one. Miles and work are whole from a thousand on, with their comma, as in History: "1,371 mi". */
    static String score(Leaderboard.Metric metric,Leaderboard.Entry e){
        if(metric==Leaderboard.Metric.CALORIES)return e.calories>0?RaceText.words(metric,e.calories):"—"; // no ride needed
        if(e.rideCount==0)return "—";
        long score=metric.score(e);
        if(metric==Leaderboard.Metric.WORK)return e.workJoules>0?Ui.kj(e.workJoules):"—";
        if(metric==Leaderboard.Metric.DISTANCE && e.race==null)return e.distanceMeters>0?Ui.miles(e.distanceMeters)+" mi":"—";
        if(metric==Leaderboard.Metric.RIDES)return RideText.count(score);
        return score>0 || metric==Leaderboard.Metric.TIME?RaceText.words(metric,score):"—";
    }
    /** A difference in the metric's score, in its own words: "189.91 pts", "1 h 12 min", "2 rides". */
    static String gap(Leaderboard.Metric metric,long score){
        switch(metric){
            case WORK:return Ui.kj(score*100.0);
            default:return RaceText.words(metric,score);
        }
    }
    /** By how much the first leads, as the two figures on the page say it: ride time stands there in whole minutes, so its lead is between those. */
    static String lead(Leaderboard.Metric metric,long first,long second){
        return gap(metric,metric==Leaderboard.Metric.TIME && second>=60 && first/60>second/60?(first/60-second/60)*60:first-second);
    }
    static String monthLine(Prize.Month m){return monthLine(m, id->id);}
    static String monthLine(Prize.Month m, java.util.function.Function<String,String> name){
        StringBuilder b=new StringBuilder();
        for(String r:m.riders())b.append(b.length()>0?"  ·  ":"").append(name.apply(r)).append(" ").append(ridden(m,r));
        return b.toString();
    }
    /** What a rider's month came to, their challenge bonus beside it and never merged: "126.0 mi + 4.0 bonus", "206.50 pts + 10 bonus". */
    static String ridden(Prize.Month m,String rider){
        String own=RaceText.words(m.metric(),m.total(rider)-m.bonusScore(rider));
        return m.bonusScore(rider)>0?own+" + "+m.rule.bonusText(m.bonus(rider)).replaceAll(" .*","")+" bonus":own;
    }
    /** When a rider's iPhone counted this month's calories, or that it hasn't yet. */
    static String counted(CalorieRace race,String rider,long now){
        CalorieRace.Total t=race==null?null:race.total(rider,HomeTime.month(now));if(t==null)return "Not shared yet";
        String day="yyyy-MM-dd";return "Counted "+Ui.date(t.readAt,Ui.date(t.readAt,day).equals(Ui.date(now,day))?"h:mm a":"MMM d");
    }
    /** The same, after what the calories are made of where only a part of them counts. */
    static String calorieNote(CalorieRace race,String rider,long now){
        CalorieRace.Total t=race==null?null:race.total(rider,HomeTime.month(now));String share=race==null?null:race.race.at(now).multiplier(rider);
        return (t==null || share==null?"":CalorieRace.text(t.calories)+" cal × "+share+" · ")+counted(race,rider,now);
    }
    /**
     * What every day of this month brought the riders, or every one of the last {@link #WEEKS} weeks: in the metric's own unit, 0 for
     * a ride that brought nothing, -1 where there was no ride. The same rides count as in {@link Leaderboard#calculate}.
     */
    static Map<String,double[]> amounts(List<Leaderboard.Ride> rides,Collection<String> riders,Leaderboard.Metric metric,boolean month,long now){
        LocalDate today=day(now);long start=Leaderboard.monthStart(now);Map<String,double[]> all=new HashMap<>();Set<String> seen=new HashSet<>();
        for(String rider:riders){double[] none=new double[month?today.lengthOfMonth():WEEKS];Arrays.fill(none,-1);all.put(rider,none);}
        for(Leaderboard.Ride r:rides){
            if(!Leaderboard.countable(r,now) || !all.containsKey(r.rider) || month && r.completedAtMs<start || !seen.add(r.id))continue;
            LocalDate on=day(r.completedAtMs);int at=month?on.getDayOfMonth()-1:WEEKS-1-(int)ChronoUnit.WEEKS.between(monday(on),monday(today));
            double[] mine=all.get(r.rider);if(at>=0)mine[at]=Math.max(0,mine[at])+amount(r,metric);
        }
        return all;
    }
    private static double amount(Leaderboard.Ride r,Leaderboard.Metric metric){
        switch(metric){
            case POINTS:return r.racePoints();
            case DISTANCE:return Leaderboard.measuredDistance(r.distanceMeters,r.measuredMs,r.durationMs)?r.distanceMeters:0;
            case TIME:return r.durationMs;
            case WORK:return Leaderboard.measured(r.workJoules,r.measuredMs,r.durationMs)?r.workJoules:0;
            case RIDES:return 1;
            case BURNED:return r.burned();
            default:return 0; // calories belong to a day, not to a ride
        }
    }
    /**
     * How high one bar is, and the white end on it: what was saved (-1 for no ride) and what the ride that is going on has brought (-1
     * without one). The highest one, {@code most}, is {@code h}. Whatever is there shows, and together with the gap between them the two never stand higher.
     */
    static float[] bar(double saved,double going,double most,float h,float least,float apart){
        float own=most>0 && saved>0?Math.max(least,(float)(h*saved/most)):least,white=most>0 && going>0?Math.max(least,(float)(h*going/most)):least;
        if(going<0)return new float[]{own,0};
        if(saved<0)return new float[]{0,white};
        own=Math.max(least,Math.min(own,h-apart-white));return new float[]{own,Math.min(white,h-apart-own)};
    }
    /**
     * Whether the page shows the month's race itself: this month, in the measure that decides it, to somebody who races. Only that has
     * places and a prize; everything else is the Board and says who has how much.
     */
    static boolean contest(RiderProfiles p,Race race,String rider,Leaderboard.Metric metric,Leaderboard.Period period,long now){
        return p.racing(race,rider,now) && period==Leaderboard.Period.MONTH && metric==p.raceMetric(race,rider,now);
    }
    /** What the Board can show, the race's own measure first. Work and a ride's calories are the same thing twice, and points mean something only in a race for them. */
    static List<Leaderboard.Metric> metrics(RiderProfiles p,Race race,String rider,long now){
        Leaderboard.Metric first=p.boardMetric(race,rider,now);
        List<Leaderboard.Metric> all=new ArrayList<>(Collections.singletonList(first));
        for(Leaderboard.Metric m:new Leaderboard.Metric[]{Leaderboard.Metric.DISTANCE,Leaderboard.Metric.TIME,Leaderboard.Metric.WORK,Leaderboard.Metric.RIDES})
            if(m!=first && !(m==Leaderboard.Metric.WORK && first==Leaderboard.Metric.BURNED))all.add(m);
        return all;
    }
    static String name(Leaderboard.Metric metric){
        switch(metric){
            case CALORIES:case BURNED:return "Calories";
            case POINTS:return "Race Points";
            case TIME:return "Ride Time";
            case WORK:return "Work";
            case RIDES:return "Rides";
            default:return "Distance";
        }
    }
    /** What a fund holds, where that says something new: on the way to its goal, or once it isn't just this month's prize. */
    static String fund(int won,long target,int dollars){return target>0?Ui.money(won)+" of "+Ui.money(target):won==dollars?"":Ui.money(won);}
    private static LocalDate day(long at){return Instant.ofEpochMilli(at).atZone(HomeTime.zone()).toLocalDate();}
    private static LocalDate monday(LocalDate d){return d.with(TemporalAdjusters.previousOrSame(DayOfWeek.MONDAY));}
    /** "1st", "2nd", "3rd", "4th". */
    static String place(int rank){int last=rank%10,two=rank%100;return rank+(two>10 && two<14?"th":last==1?"st":last==2?"nd":last==3?"rd":"th");}

    // ---------------------------------------------------------------- The page
    static View build(MainActivity a){return new BoardScreen(a).page;}

    private final MainActivity a;private final Ui u;private long now;
    private final Leaderboard.Metric metric;private final boolean month,contest,readable;
    private final List<String> riders;private final CalorieRace race;
    /** The saved rides, the one that is going on (null without one), and both together. */
    private final List<Leaderboard.Ride> saved;private Leaderboard.Ride going;private List<Leaderboard.Ride> rides;
    /** How everybody stands with it, the best first. */
    private List<Leaderboard.Entry> entries;private Map<String,double[]> amounts;
    private final Studio.Page page;private final FrameLayout people;private final List<Column> standing=new ArrayList<>();
    /** What stands instead of the people while nobody has a figure, else null. */
    private final String[] instead;
    /** Everybody as they stood when the page opened; more than four take turns in the same columns. */
    private final List<String> order=new ArrayList<>();private int columns=2,turns=1,turn;private Runnable showTurn;
    private FrameLayout prize;private float prizeWide;private String leader;

    private BoardScreen(MainActivity a){
        this.a=a;u=a.u;month=a.boardPeriod==Leaderboard.Period.MONTH;now=System.currentTimeMillis();
        // The race's own unit comes first; the rest are the rides' numbers.
        List<Leaderboard.Metric> metrics=metrics(Household.profiles(),Household.race(),a.rider,now);
        if(!metrics.contains(a.boardMetric))a.boardMetric=metrics.get(0); // the month changed while the app was open
        metric=a.boardMetric;saved=a.house.scores();readable=a.house.historyReadable();race=a.house.calorieRace();
        // A guest's iPhone shares no calories, so those are for the ones who race.
        riders=metric==Leaderboard.Metric.CALORIES?Household.racers():Household.boardFor(a.rider);
        count();for(Leaderboard.Entry e:entries)order.add(e.rider);

        contest=contest(Household.profiles(),Household.race(),a.rider,metric,a.boardPeriod,now);
        page=Studio.page(u,contest?RaceText.title(true,now):"Board");
        // Beside the race how long it runs, and over all time since when calories count. What the Board shows, its pills say.
        YearMonth since=!month && metric==Leaderboard.Metric.CALORIES?Household.race().first(metric):null;
        String words=contest?RaceMath.daysLeft(now)==0?"Last day":RaceMath.daysLeftText(now)
                :since!=null?"Since "+Ui.date(HomeTime.start(since),"MMMM yyyy"):"";
        if(!words.isEmpty()){
            TextView beside=u.text(words,sp(24),TERTIARY,MEDIUM);
            beside.setTranslationY(u.m(13));page.head.addView(u.space(20));page.head.addView(beside); // on the title's baseline
        }
        // At a fixed place: the title changes with it, and a switch mustn't move away from the finger.
        u.at(page,roomy(u,u.segmented(new String[]{"This Month","All Time"},month?0:1,i->{
            a.boardPeriod=i==0?Leaderboard.Period.MONTH:Leaderboard.Period.ALL;a.show(MainActivity.Screen.BOARD);
        })),SEGMENTS,44,-2,-2);
        LinearLayout chips=u.row();
        for(int i=0;i<metrics.size();i++){
            Leaderboard.Metric m=metrics.get(i);if(i>0)chips.addView(u.space(12));
            chips.addView(roomy(u,u.chip(name(m),m==metric,()->{a.boardMetric=m;a.show(MainActivity.Screen.BOARD);}),12),Ui.lp(-2,u.m(88)));
        }
        u.at(page,chips,Studio.EDGE,Studio.TOP-12,-2,-2);

        people=new FrameLayout(a);u.shellLayer(people);u.at(page,people,0,PEOPLE,1920,FOOT-PEOPLE-8);
        instead=nothing();
        if(instead!=null)people.addView(empty(instead),new FrameLayout.LayoutParams(-1,-1));
        else{
            if(metric!=Leaderboard.Metric.CALORIES)amounts=amounts(saved,riders,metric,month,now);
            turns=(order.size()+3)/4;columns=(order.size()+turns-1)/turns;if(turns>1)pager();else stand(order);
        }
        u.enter(people,15);

        LinearLayout more=u.row();
        more(more,"Personal Bests",()->BoardSheets.bests(a));
        // Distance, time and rides need no explanation.
        if(metrics.get(0)==Leaderboard.Metric.CALORIES)more(more,"How Calories Work",()->BoardSheets.scoring(a));
        if(metrics.get(0)==Leaderboard.Metric.POINTS)more(more,"How Points Work",()->BoardSheets.scoring(a));
        // Where a month pays, the ones before stand beside the prize.
        if(Household.rule().dollars==0 && readable && Household.race().hasPast(saved,riders,now))more(more,"Past Months",()->BoardSheets.past(a));
        u.at(page,more,Studio.EDGE,FOOT,-2,-2);
        // Under the last column, or the last two of four; ends above Auto's switch. The rides say who has won what, so without them it isn't there.
        if(contest && a.house.prizeOn(a.rider,now) && readable){
            float x=columns<2?1016:at(columns==4?2:columns-1);prizeWide=1856-x;
            prize=u.at(page,u.tappable(new FrameLayout(a),R_SHELF/1.5f,()->BoardSheets.prize(a)),x-16,FOOT-8,1888-x,100);prize();
        }
        // Calories only change when an iPhone shares them, and then the page opens again anyway.
        if(metric!=Leaderboard.Metric.CALORIES)page.addOnAttachStateChangeListener(new View.OnAttachStateChangeListener(){
            private final Runnable tick=new Runnable(){public void run(){page.postDelayed(this,1000);if(page.getWindowVisibility()==View.VISIBLE)follow();}};
            public void onViewAttachedToWindow(View v){page.postDelayed(tick,1000);}
            public void onViewDetachedFromWindow(View v){page.removeCallbacks(tick);}
        });
    }
    private void more(LinearLayout into,String label,Runnable open){
        if(into.getChildCount()>0)into.addView(u.space(16));into.addView(roomy(u,u.button(label,0,Style.SECONDARY,open),12),Ui.lp(-2,u.m(96)));
    }
    /** How everybody stands this moment. */
    private void count(){
        now=System.currentTimeMillis();going=RaceNow.ride(a.rideService,now);rides=RaceNow.with(saved,going);
        entries=Leaderboard.calculate(rides,riders,metric,a.boardPeriod,now,Household.race(),ChallengeCenter.monthBonus(a,now),race);
    }
    /**
     * During a ride the figures, the places and today's bar go on once a second, as in the race panel. Nobody changes columns before the
     * page opens again; a ride's start and end, the first figure of all (or other words instead of one) and midnight open it.
     */
    private void follow(){
        boolean rode=going!=null;if(!rode && !a.riding())return;
        LocalDate before=day(now);count();
        if(rode!=(going!=null) || !before.equals(day(now)) || !Arrays.equals(instead,nothing())){a.show(MainActivity.Screen.BOARD);return;}
        boolean fits=true;for(Column c:standing)fits&=c.say();
        if(!fits){List<String> same=new ArrayList<>();for(Column c:standing)same.add(c.rider);stand(same);}
        if(prize!=null)prize();
    }
    private Leaderboard.Entry entry(String rider){for(Leaderboard.Entry e:entries)if(e.rider.equals(rider))return e;return new Leaderboard.Entry(rider);}
    /** A pill that's easier to hit than it looks: this much above and below it belongs to it too. */
    static <T extends View> T roomy(Ui u,T v,float air){
        int l=v.getPaddingLeft(),r=v.getPaddingRight(),in=u.m(air);v.setBackground(new InsetDrawable(v.getBackground(),0,in,0,in));v.setPadding(l,0,r,0);return v;
    }
    /** The kit's segments, 84 px high to a finger as everything is during a ride. They look the same. */
    static LinearLayout roomy(Ui u,LinearLayout segments){
        for(int i=0;i<segments.getChildCount();i++){View v=segments.getChildAt(i);if(v.isSelected())roomy(u,v,14);v.getLayoutParams().height=u.m(84);}
        return roomy(u,segments,10);
    }
    /** Inter's letters stand this far under the top of their line, in parts of their size. */
    private static final float ASCENT=.96875f;
    /** One line of words on a baseline, cut off with "…" where its room ends. */
    private TextView words(FrameLayout into,CharSequence s,float x,float baseline,float room,float px,int color,String face){
        TextView t=u.text(s,sp(px),color,face);t.setSingleLine(true);t.setEllipsize(TextUtils.TruncateAt.END);return u.at(into,t,x,baseline-ASCENT*px,room,-2);
    }
    /** How wide a line of words is, in mockup px. */
    private float width(TextView t){return Layout.getDesiredWidth(t.getText(),t.getPaint())*1000/u.m(1000);}

    // ---------------------------------------------------------------- Nobody has a figure yet
    /** What is missing and what helps, or null while somebody has a figure. */
    private String[] nothing(){
        // Rides that can't be read are unknown, not none: the one that is going on alone would be a wrong standing.
        if(metric!=Leaderboard.Metric.CALORIES && !readable)return new String[]{"Couldn’t read saved rides",null};
        if(!entries.isEmpty() && metric.score(entries.get(0))>0)return null;
        if(metric==Leaderboard.Metric.CALORIES)return new String[]{"No calories yet","Open Pelotonal on each iPhone to count them."};
        boolean any=false;for(Leaderboard.Entry e:entries)any|=e.rideCount>0;
        if(!any)return new String[]{month?"No rides this month":"No saved rides",null};
        return metric==Leaderboard.Metric.POINTS?new String[]{"No race points yet","Ride with your heart rate on to earn them."}:new String[]{"No bike readings recorded",null};
    }
    private View empty(String[] words){
        LinearLayout all=(LinearLayout)Studio.empty(u,words[0],words[1],null,null),faces=u.row();
        for(int i=0;i<Math.min(6,entries.size());i++){if(i>0)faces.addView(u.space(28));faces.addView(u.avatar(entries.get(i).rider,107));}
        all.addView(faces,0,Ui.wrap());all.addView(u.space(40),1);return all;
    }

    // ---------------------------------------------------------------- The people
    /** Mockup px: the space between two columns, a column's width, and where the one with this number starts. */
    private float between(){return columns==2?112:56;}
    private float wide(){return (Studio.WIDE-(columns-1)*between())/columns;}
    private float at(int column){return Studio.EDGE+column*(wide()+between());}
    /** Arrows for more than four people, and who of them stands here. */
    private void pager(){
        int size=order.size();LinearLayout r=u.row();TextView range=u.text("",sp(24),SECONDARY,SEMIBOLD);
        View back=u.round(R.drawable.ic_chevron,"Previous riders",84,()->turn(-1)),on=u.round(R.drawable.ic_chevron,"Next riders",84,()->turn(1));back.setRotation(180);
        r.addView(range);r.addView(u.space(24));r.addView(back);r.addView(u.space(16));r.addView(on);u.end(page,r,Studio.EDGE,Studio.TOP-12,-2,-2);
        showTurn=()->{
            int first=turn*columns,end=Math.min(size,first+columns);stand(order.subList(first,end));
            range.setText((first+1)+"–"+end+" of "+size);Ui.enable(back,turn>0);Ui.enable(on,turn+1<turns);
        };
        showTurn.run();
    }
    private void turn(int by){turn+=by;showTurn.run();u.enter(people,0);}

    private void stand(List<String> riders){
        List<Leaderboard.Entry> group=new ArrayList<>();for(String id:riders)group.add(entry(id));
        people.removeAllViews();standing.clear();
        if(metric==Leaderboard.Metric.CALORIES){lanes(group);return;}
        float wide=wide(),face=columns==1?220:columns==2?200:columns==3?120:104,px=size(group,columns<3?wide-face-36:wide,columns==1?140:columns==2?116:columns==3?88:70);
        for(int i=0;i<group.size();i++)standing.add(new Column(group.get(i),at(i),wide,face,px));
    }
    /** One person: their picture and name, the figure, by how much they lead, and their month in bars. */
    private final class Column {
        final String rider;private final TextView place,figure,ahead,counts;private final Bars bars;private final float px,room;private final boolean none;
        Column(Leaderboard.Entry e,float x,float wide,float face,float px){
            rider=e.rider;this.px=px;boolean beside=columns<3;float left=beside?x+face+36:x,named=x+wide-left;
            u.at(people,u.avatar(rider,Math.round(face/1.5f)),x,12,face,face);
            // The name's line at the picture's top, the lead's at its foot; in narrow columns the name stands beside a small picture.
            float line=beside?12+face*.17f:12+face*(contest?.45f:.6f),base=beside?line+24+px*.727f:12+face+26+px*.727f;
            if(beside)place=named(e,left,line,named,columns==1?44:36);
            else{words(people,riderName(rider),x+face+20,line,wide-face-20,30,TEXT,SEMIBOLD);place=words(people,"",x+face+20,line+34,wide-face-20,24,TERTIARY,MEDIUM);}
            figure=figure(e,left,base,px);none="—".contentEquals(figure.getText());room=Math.max(named,width(figure))+1;
            ahead=words(people,"",left,base+px*.18f+28,named,beside?28:24,readable(riderColor(rider)),SEMIBOLD);
            float y=beside?12+face+38:base+68,tall=columns==3?130:150;LocalDate today=day(now);
            bars=u.at(people,new Bars(u,readable(riderColor(rider))),x,y,wide,tall);
            words(people,Ui.date(month?Leaderboard.monthStart(now):start(monday(today).minusWeeks(WEEKS-1)),"MMM d"),x,y+tall+32,-2,20,IDLE,MEDIUM);
            words(people,month?Integer.toString(today.lengthOfMonth()):"This week",x,y+tall+32,wide,20,IDLE,MEDIUM).setGravity(Gravity.END);
            counts=words(people,"",x,y+tall+78,wide,24,SECONDARY,MEDIUM);say();
        }
        /** What they have this moment. False once the figure has outgrown its place, or comes where a dash stands. */
        boolean say(){
            Leaderboard.Entry e=entry(rider);MainActivity.setText(place,place(e));MainActivity.setText(ahead,ahead(e));MainActivity.setText(counts,counts(e));
            bars.set(amounts.get(rider),past(),now(rider),most());
            if(none)return "—".equals(score(metric,e));
            CharSequence total=total(e,px);if(!total.toString().contentEquals(figure.getText()))figure.setText(total);
            return width(figure)<=room;
        }
    }
    /** Calories have no amount per ride: everybody gets the whole width and one long bar, so that the two stand right under each other. */
    private void lanes(List<Leaderboard.Entry> group){
        float face=204,left=Studio.EDGE+face+36,wide=1920-Studio.EDGE-left,px=size(group,900,128);long best=metric.score(entries.get(0));
        for(int i=0;i<group.size();i++){
            Leaderboard.Entry e=group.get(i);float y=12+i*(face+44),line=y+30,base=line+20+px*.727f;
            u.at(people,u.avatar(e.rider,Math.round(face/1.5f)),Studio.EDGE,y,face,face);named(e,left,line,wide/2,36);
            if(month)words(people,calorieNote(race,e.rider,now),left,line,wide,24,TERTIARY,MEDIUM).setGravity(Gravity.END);
            figure(e,left,base,px);words(people,ahead(e),left,base,wide,36,readable(riderColor(e.rider)),SEMIBOLD).setGravity(Gravity.END);
            u.at(people,new Ui.Meter(a).set(best>0?e.calories/(float)best:0,riderColor(e.rider)),left,y+face-32,wide,32);
        }
    }
    /** The name, and their place in small words beside it. */
    private TextView named(Leaderboard.Entry e,float x,float baseline,float room,float px){
        TextView who=words(people,riderName(e.rider),x,baseline,-2,px,TEXT,SEMIBOLD),rank=words(people,place(e),0,baseline,-2,24,TERTIARY,MEDIUM);
        room-=width(rank)+16;who.setMaxWidth(u.m(room));((FrameLayout.LayoutParams)rank.getLayoutParams()).leftMargin=u.m(x+Math.min(room,width(who))+16);return rank;
    }
    /** The second one's figure; 0 while only one person has any, and then there's no place and no lead either. */
    private long second(){return entries.size()>1?metric.score(entries.get(1)):0;}
    /** "1st", "Tied for 1st" in the race; nothing where no race is run. */
    private String place(Leaderboard.Entry e){return !contest || e.rank==0 || second()<=0?"":(e.rank==1 && second()==metric.score(e)?"Tied for ":"")+place(e.rank);}
    /** By how much the leader leads; nothing for everybody else. */
    private String ahead(Leaderboard.Entry e){long mine=metric.score(e),second=second();return e.rank!=1 || second<=0 || mine<=second?"":lead(metric,mine,second)+" ahead";}
    /** A person's figure with its unit on a baseline; a small quiet dash while there's none. */
    private TextView figure(Leaderboard.Entry e,float x,float baseline,float px){
        TextView n=number(e,px);if("—".contentEquals(n.getText())){px/=2;n.setTextSize(sp(px));n.setTextColor(IDLE);}
        return u.at(people,n,x-px*.03f,baseline-ASCENT*px,-2,-2);
    }
    private TextView number(Leaderboard.Entry e,float px){TextView n=u.number(total(e,px),sp(px));n.setSingleLine(true);n.setLetterSpacing(-.03f);return n;}
    private CharSequence total(Leaderboard.Entry e,float px){
        String value=score(metric,e);float unit=sp(Math.max(24,px*.28f));
        return metric==Leaderboard.Metric.RIDES && e.rideCount>0?Ui.withUnit(value,e.rideCount==1?"ride":"rides",unit,MEDIUM):figure(value,unit);
    }
    /** One size for everybody's figure: the largest up to {@code px} with which the longest one fits. */
    private float size(List<Leaderboard.Entry> group,float room,float px){
        float most=px;for(Leaderboard.Entry e:group)most=Math.min(most,px*room/Math.max(room,width(number(e,px))));return (float)Math.floor(most);
    }
    private static long start(LocalDate d){return HomeTime.start(d);}
    /** "17 rides · 17 active days", or over all time "46 rides · 27 h 42 min"; not what the figure above already says. */
    private String counts(Leaderboard.Entry e){
        List<String> all=new ArrayList<>();
        if(metric!=Leaderboard.Metric.RIDES)all.add(RideText.count(e.rideCount)+(e.rideCount==1?" ride":" rides"));
        if(month){
            double[] mine=amounts.get(e.rider);int days=now(e.rider)>=0 && mine[past()-1]<0?1:0; // today with the first ride going on
            for(double v:mine)if(v>=0)days++;
            all.add(days+(days==1?" active day":" active days"));
        }else if(metric!=Leaderboard.Metric.TIME)all.add(RideText.hours(e.durationMs)+(all.isEmpty()?" ride time":""));
        return String.join(" · ",all);
    }
    /** What the ride that is going on has brought them; -1 without one. */
    private double now(String rider){return Leaderboard.countable(going,now) && going.rider.equals(rider)?amount(going,metric):-1;}
    /** How many of the bars are today (this week) or before it: the last of them is where a ride lands now. */
    private int past(){return month?day(now).getDayOfMonth():WEEKS;}
    /** The highest bar of anybody's: one scale for everybody. */
    private double most(){
        double most=0;
        for(String id:amounts.keySet()){double[] all=amounts.get(id);for(double v:all)most=Math.max(most,v);most=Math.max(most,Math.max(0,all[past()-1])+Math.max(0,now(id)));}
        return most;
    }
    /**
     * One bar for every day of the month (or every week), as high as what it brought against the best one on the page. The ride that is
     * going on is the white end of today's. A day without a ride is a short grey mark, one still to come a fainter one.
     */
    private static final class Bars extends View {
        private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);private final int color;private final float least,corner;
        private double[] values={};private int past;private double going,most;
        Bars(Ui u,int color){super(u.context);this.color=color;least=u.m(8);corner=u.m(8);setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        /** {@code past}: how many of the places are today or before it. {@code going}: what the ride that is going on has brought, -1 without one. */
        void set(double[] values,int past,double going,double most){
            if(this.values==values && this.past==past && this.going==going && this.most==most)return;
            this.values=values;this.past=past;this.going=going;this.most=most;invalidate();
        }
        @Override protected void onDraw(Canvas c){
            float h=getHeight(),step=getWidth()/(values.length-.42f),w=step*.58f,apart=w/3;
            for(int i=0;i<values.length;i++){
                boolean rode=values[i]>=0,now=i==past-1 && going>=0;float[] tall=bar(values[i],now?going:-1,most,h,least,apart);
                if(tall[0]>0)draw(c,i*step,h,w,tall[0],rode?color:i<past?RAISED:SURFACE);
                if(now)draw(c,i*step,tall[0]>0?h-tall[0]-apart:h,w,tall[1],TEXT);
            }
        }
        private void draw(Canvas c,float x,float foot,float w,float tall,int color){
            float r=Math.min(corner,Math.min(w,tall)/2);paint.setColor(color);c.drawRoundRect(x,foot-tall,x+w,foot,r,r,paint);
        }
    }

    // ---------------------------------------------------------------- The prize
    /** What the month pays, and once two have a figure the fund of who's ahead, filling up. A tap opens everything about it. */
    private void prize(){
        List<String> racers=Household.racers();Race rules=Household.race();Prize.Bonus bonus=ChallengeCenter.bonus(a);
        Prize.Month current=Prize.current(rides,racers,now,rules,bonus,race);int dollars=current.rule.dollars,figures=0;for(String id:racers)if(current.total(id)>0)figures++;
        String first=figures>1 && current.winners.size()==1?current.winners.get(0):"";if(first.equals(leader))return;
        leader=first;prize.removeAllViews();boolean leads=!leader.isEmpty();int down=leads?0:27; // alone it stands beside the pills
        words(prize,Ui.emphasis(Ui.money(dollars),GOLD,BOLD," for the winner"),16,40+down,-2,32,TEXT,SEMIBOLD);
        u.end(prize,u.glyph(R.drawable.ic_chevron,TERTIARY,30),12,14+down,30,30);
        String says=Ui.money(dollars)+" for the winner";
        if(leads){
            String fund=riderName(leader)+"’s "+a.house.fundName(leader);long target=a.house.fundTarget(leader);
            int won=Prize.totals(Prize.completed(saved,racers,now,rules,bonus,race),racers).get(leader);
            String sum=fund(won,target,dollars);
            if(target>0)u.at(prize,u.meter().set(Math.min(1f,won/(float)target),GOLD),16,54,prizeWide,8);
            words(prize,fund,16,target>0?91:80,prizeWide-(sum.isEmpty()?0:280),22,TERTIARY,MEDIUM);
            words(prize,sum,16,target>0?91:80,prizeWide,22,TERTIARY,MEDIUM).setGravity(Gravity.END);
            says+=". "+fund+(sum.isEmpty()?"":", "+sum);
        }
        prize.setContentDescription(says);
    }

    // ---- Shared with the sheets, the race panel and the challenges ----
    /** A figure with its letters as quieter, smaller units: "40.27 mi", "1,034.87 pts", "7,625 kJ" (unit size in sp). */
    static CharSequence figure(String s,float unitSp){
        SpannableStringBuilder b=new SpannableStringBuilder(s);
        for(int i=0;i<s.length();){
            if(!Character.isLetter(s.charAt(i))){i++;continue;}
            int j=i;while(j<s.length() && Character.isLetter(s.charAt(j)))j++;
            int from=i>0 && s.charAt(i-1)==' '?i-1:i;
            b.setSpan(new AbsoluteSizeSpan(Math.round(unitSp),true),from,j,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            b.setSpan(new ForegroundColorSpan(TERTIARY),from,j,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            b.setSpan(new TypefaceSpan(Ui.face(MEDIUM)),from,j,Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            i=j;
        }
        return b;
    }
}
