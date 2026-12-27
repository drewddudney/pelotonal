package app.homegym.bike;

import android.view.*;
import android.widget.*;
import org.json.JSONObject;
import java.time.LocalDate;
import java.time.YearMonth;
import java.time.format.DateTimeFormatter;
import java.util.*;
import static app.homegym.bike.Ui.*;

/** A rider's calendar and the selected effort. The full archive also includes undated rides. */
final class HistoryScreen {
    private HistoryScreen(){}

    static String modeLabel(String mode){return "watch".equals(mode)?"Watch mode":"scenic".equals(mode)?"Scenic ride":"Free ride";}
    static String when(JSONObject ride,String pattern){long at=ride.optLong("completed_at_ms",0);return at>0?Ui.date(at,pattern):ride.optString("date","Date not recorded");}
    static boolean measured(JSONObject r){return Leaderboard.measured(r.optDouble("work_joules",0),r.optDouble("measured_ms",0),r.optLong("duration_ms"));}
    static boolean hasDistance(JSONObject r){return r.optDouble("distance_m",0)>0 && Leaderboard.measuredDistance(r.optDouble("distance_m",0),r.optDouble("measured_ms",0),r.optLong("duration_ms"));}

    static TextView title(Ui u,String saved,float sp,String family){return u.text(saved, sp, TEXT, family);}

    /** Each position represents a ride. Its heading or divider depends only on the preceding date. */
    private static final class RideList extends BaseAdapter {
        private final MainActivity activity;
        private final List<JSONObject> rides;
        private final ScrollView details;
        private JSONObject selected;

        RideList(MainActivity activity, List<JSONObject> rides, ScrollView details) {
            this.activity = activity;
            this.rides = rides;
            this.details = details;
            selected = rides.get(0);
            for (JSONObject ride : rides) {
                if (ride.optString("id").equals(activity.selectedRideId)) selected = ride;
            }
            details.addView(summary(activity, selected));
        }

        @Override public int getCount() { return rides.size(); }
        @Override public JSONObject getItem(int position) { return rides.get(position); }
        @Override public long getItemId(int position) { return position; }

        private String month(int position) {
            long at = getItem(position).optLong("completed_at_ms", 0);
            return at > 0 ? Ui.date(at, "MMMM yyyy") : "Earlier";
        }

        @Override public View getView(int position, View recycled, ViewGroup parent) {
            Row row = recycled == null ? new Row(activity, this::open) : (Row) recycled;
            JSONObject ride = getItem(position);
            String month = month(position);
            boolean first = position == 0 || !month.equals(month(position - 1));
            row.bind(ride, ride == selected, first ? month : null, position == 0);
            return row;
        }

        private void open(JSONObject ride) {
            activity.selectedRideId = ride.optString("id");
            if (selected != ride) {
                selected = ride;
                details.removeAllViews();
                details.addView(summary(activity, ride));
                details.scrollTo(0, 0);
                notifyDataSetChanged();
            }
            RideDetailScreen.open(activity, ride);
        }
    }

    /** Only visible rows own views. Rebind the selection, missing fields and tap target on every reuse. */
    private static final class Row extends LinearLayout {
        private final Ui ui;
        private final TextView heading, day, time, title, duration, miles, energy;
        private final View divider;
        private JSONObject ride;

        Row(MainActivity activity, java.util.function.Consumer<JSONObject> open) {
            super(activity);
            ui = activity.u;
            setOrientation(VERTICAL);
            heading = ui.eyebrow("");
            heading.setGravity(Gravity.CENTER_VERTICAL);
            addView(heading);
            divider = ui.divider();
            addView(divider);

            LinearLayout body = ui.row();
            body.setPadding(0, ui.m(22), 0, ui.m(22));
            LinearLayout date = ui.column();
            day = ui.text("", sp(20), SECONDARY, MEDIUM);
            time = ui.text("", sp(20), TERTIARY, REGULAR);
            time.setPadding(0, ui.m(4), 0, 0);
            date.addView(day);
            date.addView(time);
            body.addView(date, new LayoutParams(ui.m(150), -2));
            body.addView(ui.space(24));
            title = ui.text("", T_SUBHEAD, TEXT, MEDIUM);
            body.addView(title, new LayoutParams(0, -2, 1));
            duration = figure(body, 92);
            miles = figure(body, 112);
            energy = figure(body, 108);
            body.addView(ui.space(28));
            body.addView(ui.glyph(R.drawable.ic_chevron, IDLE, 20));
            addView(ui.tappable(body, 8, () -> open.accept(ride)));
        }

        private TextView figure(LinearLayout body, int width) {
            TextView view = ui.number("", N_SMALL);
            view.setGravity(Gravity.END);
            body.addView(view, new LayoutParams(ui.m(width), -2));
            return view;
        }

        private void setFigure(TextView view, String value) {
            view.setText(BoardScreen.figure(value, sp(18)));
            view.setTextColor("—".equals(value) ? IDLE : TEXT);
        }

        void bind(JSONObject ride, boolean selected, String month, boolean first) {
            this.ride = ride;
            divider.setVisibility(month == null ? VISIBLE : GONE);
            heading.setVisibility(month == null ? GONE : VISIBLE);
            if (month != null) {
                int gap = first ? 0 : ui.m(36);
                heading.setPadding(0, gap, 0, 0);
                heading.setMinimumHeight(ui.m(46) + gap);
                heading.setText(month.toUpperCase(Locale.ROOT));
            }
            long at = ride.optLong("completed_at_ms", 0);
            day.setText(when(ride, "EEE, MMM d"));
            day.setTextColor(selected ? riderColor(ride.optString("rider")) : SECONDARY);
            day.setTypeface(Ui.face(selected && at > 0 ? SEMIBOLD : MEDIUM));
            time.setVisibility(at > 0 ? VISIBLE : GONE);
            if (at > 0) time.setText(Ui.date(at, "h:mm a"));
            title.setText(ride.optString("title", "Free ride"));
            setFigure(duration, Ui.clock(ride.optLong("duration_ms")));
            setFigure(miles, hasDistance(ride) ? Ui.miles(ride.optDouble("distance_m")) + " mi" : "—");
            double work = ride.optDouble("work_joules", 0);
            setFigure(energy, measured(ride) && work > 0 ? String.format(Locale.US, "%.0f kJ", work / 1000) : "—");
        }
    }

    static View build(MainActivity a){
        Ui u=a.u;
        List<JSONObject> rides=a.house.rides(a.rider);
        if(rides.isEmpty()){
            FrameLayout empty=Studio.scene(u,"coast");
            LinearLayout page=u.column();
            page.setGravity(Gravity.CENTER_VERTICAL);
            page.setPadding(a.padL(),0,a.padR(),u.m(24));
            page.addView(Studio.headline(u,a.house.historyReadable()?"No saved rides":"Couldn’t read saved rides",76),Ui.wrap());
            page.addView(u.space(38));
            LinearLayout actions=u.row();
            actions.addView(u.button(a.riding()?"Current ride":"Start a ride",0,Style.PRIMARY,()->a.show(MainActivity.Screen.HOME)));
            actions.addView(Studio.gap(u,16));
            actions.addView(Studio.action(u,a.house.goalMinutes(a.rider)>0?"Edit goal":"Set goal",a::editGoal));
            page.addView(actions,Ui.wrap());
            empty.addView(page,new FrameLayout.LayoutParams(-1,-1));
            return empty;
        }
        return new Archive(a,rides).page;
    }

    private static final class Archive {
        final MainActivity a;
        final Ui u;
        final LinearLayout page;
        final List<JSONObject> rides;
        // Newest ride first within each date. Skipping empty months keeps older rides in reach.
        final NavigableMap<YearMonth,NavigableMap<LocalDate,List<JSONObject>>> months=new TreeMap<>();
        JSONObject selected;

        Archive(MainActivity a,List<JSONObject> rides){
            this.a=a;u=a.u;this.rides=rides;
            page=u.column();
            page.setPadding(a.padL(),u.m(16),a.padR(),0);
            selected=rides.get(0);
            for(JSONObject ride:rides){
                if(ride.optString("id").equals(a.selectedRideId))selected=ride;
                if(ride.optLong("completed_at_ms")<=0)continue;
                LocalDate day=date(ride);
                months.computeIfAbsent(YearMonth.from(day),k->new TreeMap<>())
                        .computeIfAbsent(day,k->new ArrayList<>()).add(ride);
            }
            display(selected.optLong("completed_at_ms")<=0);
        }

        private static LocalDate date(JSONObject ride){
            return HomeTime.day(ride.optLong("completed_at_ms"));
        }

        private void display(boolean list){
            page.removeAllViews();
            LinearLayout head=u.row();
            head.addView(Studio.headline(u,"Ride history",47));
            if(!months.isEmpty()){
                head.addView(Studio.gap(u,54));
                head.addView(u.segmented(new String[]{"Calendar","All rides"},list?1:0,i->{
                    if(i==0 && list){
                        selected=rides.get(0);
                        for(JSONObject ride:rides)if(ride.optString("id").equals(a.selectedRideId) && ride.optLong("completed_at_ms")>0)selected=ride;
                    }
                    if((i==1)!=list)display(i==1);
                }));
            }
            head.addView(u.fill());
            head.addView(Studio.action(u,"Stats & records",()->{
                Ui.Sheet records=u.sheet("Stats & records",null);
                records.body.addView(u.space(32));
                records.body.addView(band(a,System.currentTimeMillis(),()->records.close(a::editGoal)));
                records.action("Done",Style.PRIMARY,null,true).show(1050);
            }));
            page.addView(head);
            page.addView(u.space(32));
            LinearLayout panes=u.row();
            panes.setGravity(Gravity.TOP);
            ScrollView details=new ScrollView(a);
            details.setVerticalScrollBarEnabled(false);
            details.setOverScrollMode(View.OVER_SCROLL_NEVER);
            if(list){
                ListView all=new ListView(a);
                all.setItemsCanFocus(true);
                all.setDivider(null);
                all.setSelector(android.R.color.transparent);
                all.setVerticalScrollBarEnabled(false);
                all.setOverScrollMode(View.OVER_SCROLL_NEVER);
                all.setPadding(0,0,u.m(48),u.m(48));
                all.setClipToPadding(false);
                all.setAdapter(new RideList(a,rides,details));
                panes.addView(all,new LinearLayout.LayoutParams(0,-1,1));
            }else{
                LocalDate day=date(selected);
                NavigableMap<LocalDate,List<JSONObject>> days=months.get(YearMonth.from(day));
                panes.addView(calendar(day,days),new LinearLayout.LayoutParams(0,-1,1));
                LinearLayout focus=u.column();
                List<JSONObject> sameDay=days.get(day);
                if(sameDay.size()>1)focus.addView(stepper(sameDay));
                focus.addView(summary(a,selected));
                details.addView(focus);
            }
            panes.addView(u.rule());
            panes.addView(details,new LinearLayout.LayoutParams(u.m(list?705:852),-1));
            page.addView(panes,new LinearLayout.LayoutParams(-1,0,1));
        }

        private void select(JSONObject ride){
            selected=ride;
            a.selectedRideId=ride.optString("id");
            display(false);
        }

        private View stepper(List<JSONObject> day){
            int index=day.indexOf(selected);
            LinearLayout nav=u.row();
            nav.setPadding(u.m(48),0,0,u.m(10));
            nav.addView(u.text("Ride "+(index+1)+" of "+day.size(),T_SUBHEAD,TEXT,SEMIBOLD),Ui.weight(1));
            View prev=Studio.arrow(u,true,"Previous ride",()->select(day.get(index-1)));
            View next=Studio.arrow(u,false,"Next ride",()->select(day.get(index+1)));
            Ui.enable(prev,index>0);Ui.enable(next,index+1<day.size());
            nav.addView(prev);nav.addView(next);
            return nav;
        }

        private View calendar(LocalDate day,NavigableMap<LocalDate,List<JSONObject>> days){
            LinearLayout calendar=u.column();
            calendar.setPadding(0,0,u.m(64),u.m(34));
            YearMonth month=YearMonth.from(day);
            YearMonth earlier=months.lowerKey(month),later=months.higherKey(month);
            LinearLayout nav=u.row();
            View prev=Studio.arrow(u,true,"Previous month with rides",()->select(months.get(earlier).lastEntry().getValue().get(0)));
            View next=Studio.arrow(u,false,"Next month with rides",()->select(months.get(later).lastEntry().getValue().get(0)));
            Ui.enable(prev,earlier!=null);Ui.enable(next,later!=null);
            nav.addView(prev);
            TextView title=u.text(day.format(DateTimeFormatter.ofPattern("MMMM yyyy",Locale.US)),sp(34),TEXT,SEMIBOLD);
            title.setGravity(Gravity.CENTER);
            nav.addView(title,Ui.weight(1));
            nav.addView(next);
            calendar.addView(nav);
            calendar.addView(u.space(24));
            LinearLayout names=u.row();
            for(String name:new String[]{"Mon","Tue","Wed","Thu","Fri","Sat","Sun"}){
                TextView label=u.text(name,sp(21),TERTIARY,MEDIUM);
                label.setGravity(Gravity.CENTER);names.addView(label,Ui.weight(1));
            }
            calendar.addView(names);
            calendar.addView(u.space(14));
            int offset=month.atDay(1).getDayOfWeek().getValue()-1;
            int weeks=(offset+month.lengthOfMonth()+6)/7;
            for(int w=0;w<weeks;w++){
                LinearLayout line=u.row();
                for(int c=0;c<7;c++){
                    int n=w*7+c-offset+1;
                    View cell=n>0 && n<=month.lengthOfMonth()?cell(month.atDay(n),day,days.get(month.atDay(n))):new Space(a);
                    line.addView(cell,new LinearLayout.LayoutParams(0,-1,1));
                }
                calendar.addView(line,new LinearLayout.LayoutParams(-1,0,1));
            }
            int count=0;long duration=0;
            for(List<JSONObject> sessions:days.values())for(JSONObject ride:sessions){
                count++;duration+=Math.max(0,ride.optLong("duration_ms"));
            }
            TextView totals=u.text(count+(count==1?" ride":" rides")+"   ·   "+Ui.clock(duration)+" total",T_BODY,SECONDARY,MEDIUM);
            totals.setGravity(Gravity.CENTER);
            calendar.addView(u.space(22));
            calendar.addView(totals);
            return calendar;
        }

        private View cell(LocalDate day,LocalDate focus,List<JSONObject> sessions){
            boolean picked=day.equals(focus),active=sessions!=null;
            FrameLayout box=new FrameLayout(a);
            TextView label=u.text(Integer.toString(day.getDayOfMonth()),sp(28),active?TEXT:IDLE,active?BOLD:MEDIUM);
            label.setGravity(Gravity.CENTER);
            if(active){
                label.setBackground(u.shape(picked?riderFill(a.rider):alpha(riderColor(a.rider),.16f),36));
                if(!picked)label.setTextColor(riderColor(a.rider));
                box.setSelected(picked);
                box.setContentDescription(day.format(DateTimeFormatter.ofPattern("EEEE, MMMM d",Locale.US))+
                        ", "+sessions.size()+(sessions.size()==1?" ride":" rides"));
                u.tappable(box,32,()->select(sessions.get(0)));
            }else box.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
            box.addView(label,new FrameLayout.LayoutParams(u.m(60),u.m(60),Gravity.CENTER));
            return box;
        }
    }

    /** This week (with the goal as a quiet link) and the rider's bests: eyebrows over numbers, column rules between. */
    private static View band(MainActivity a,long now,Runnable editGoal){
        Ui u = a.u;
        List<Leaderboard.Ride> scores = a.house.scores();
        PersonalStats best = PersonalStats.calculate(scores, a.rider, now);
        long goal = a.house.goalMinutes(a.rider);
        long done = 0;
        int count = 0;
        for (Leaderboard.Entry entry : Leaderboard.calculate(scores, Household.riders(), Leaderboard.Metric.TIME, Leaderboard.Period.WEEK, now)) {
            if (!entry.rider.equals(a.rider)) continue;
            done = RaceMath.savedMinutes(entry.durationMs);
            count = (int) entry.rideCount;
            break;
        }
        LinearLayout band=u.row();band.setGravity(Gravity.TOP);
        LinearLayout week=u.column();
        week.addView(u.sectionHead("This week",u.quietLink(goal>0?"Edit goal":"Set goal",editGoal)));week.addView(u.space(4));
        TextView v=u.number(Ui.withUnit(Long.toString(done),goal>0?"  of "+goal+" min":"  min",sp(24),REGULAR),N_STAT);
        week.addView(v,Ui.tight(v,.1f,new LinearLayout.LayoutParams(-1,-2)));
        if(goal>0){
            week.addView(u.space(18));
            week.addView(u.meter().set(Math.min(1f,done/(float)goal),TEXT));
        }
        week.addView(u.space(goal>0?16:40));
        String note=count==0?"No rides this week":goal>0 && done>=goal?"Goal met":
            count+(count==1?" ride":" rides")+(goal>0?" · "+(goal-done)+" min to go":"");
        week.addView(u.caption(note));
        week.setPadding(0,0,u.m(48),0);band.addView(week,new LinearLayout.LayoutParams(0,-2,1.35f));
        band.addView(u.rule());
        band.addView(figureColumn(a,"Farthest ride",best.longestMeters>0?Ui.miles(best.longestMeters)+" mi":"—",best.rides>0?Ui.miles(best.totalMeters)+" mi in "+best.rides+" ride"+(best.rides==1?"":"s"):"No saved rides yet",false),new LinearLayout.LayoutParams(0,-2,1));
        band.addView(u.rule());
        band.addView(figureColumn(a,"Most work",best.mostWorkJ>0?String.format(Locale.US,"%.0f kJ",best.mostWorkJ/1000):"—","",false),new LinearLayout.LayoutParams(0,-2,1));
        band.addView(u.rule());
        band.addView(figureColumn(a,"Best avg power",best.bestAverageWatts>0?String.format(Locale.US,"%.0f W",best.bestAverageWatts):"—","5+ min · 90% coverage",true),new LinearLayout.LayoutParams(0,-2,1));
        return band;
    }
    private static View figureColumn(MainActivity a,String label,String value,String note,boolean last){
        Ui u=a.u;LinearLayout c=u.column();c.setPadding(u.m(48),0,last?0:u.m(48),0);
        c.addView(u.sectionHead(label,null));c.addView(u.space(4));
        TextView v=u.number(BoardScreen.figure(value,sp(24)),N_STAT);if("—".equals(value))v.setTextColor(IDLE);
        c.addView(v,Ui.tight(v,.1f,new LinearLayout.LayoutParams(-1,-2)));
        c.addView(u.space(40)); // the week's bar (6 px) and its gaps, so the notes share a line
        if(!note.isEmpty())c.addView(u.caption(note));
        return c;
    }

    /** The chosen ride: kind, title and when; its numbers; heart zones; sensor coverage, or plainly why there's no power. */
    private static View summary(MainActivity a,JSONObject ride){
        Ui u=a.u;LinearLayout s=u.column();s.setPadding(u.m(48),0,0,u.m(48));
        String mode=ride.optString("mode","free");
        String id=ride.optString("id"),owner=ride.optString("rider");
        LinearLayout head=u.row();head.setMinimumHeight(u.m(46));
        head.addView(u.eyebrow(modeLabel(mode)),Ui.weight(1));
        head.addView(u.link("Ride charts",()->RideDetailScreen.open(a,ride)));
        s.addView(head);s.addView(u.space(10));
        s.addView(Ui.lines(title(u,ride.optString("title","Free ride"),sp(40),BOLD),2));s.addView(u.space(10));
        s.addView(u.caption(when(ride,"EEEE, MMMM d, yyyy  ·  h:mm a")));s.addView(u.space(36));
        long duration=Math.max(0,ride.optLong("duration_ms"));double measuredMs=ride.optDouble("measured_ms",0),work=ride.optDouble("work_joules",0);
        boolean valid=measured(ride);
        ArrayList<String[]> stats=new ArrayList<>();
        stats.add(new String[]{"Ride time",Ui.clock(duration),""});
        if(hasDistance(ride))stats.add(new String[]{"Distance",Ui.miles(ride.optDouble("distance_m")),"mi"});
        if(valid){
            stats.add(new String[]{"Measured work",String.format(Locale.US,"%.1f",work/1000.0),"kJ"});
            stats.add(new String[]{"Calories",Long.toString(Math.round(Effort.calories(work))),"kcal"});
            stats.add(new String[]{"Avg power",String.format(Locale.US,"%.0f",work*1000/measuredMs),"W"});
            if(ride.has("average_cadence"))stats.add(new String[]{"Avg cadence",String.format(Locale.US,"%.0f",ride.optDouble("average_cadence")),"rpm"});
            if(ride.has("pedaling_ms") && !hasDistance(ride))stats.add(new String[]{"Pedaling time",Ui.clock(ride.optLong("pedaling_ms")),""});
        }
        if(ride.optDouble("max_watts",0)>0)stats.add(new String[]{"Peak power",String.format(Locale.US,"%.0f",ride.optDouble("max_watts")),"W"});
        long heartMs=ride.optLong("heart_ms",0);
        if(heartMs>0){
            stats.add(new String[]{"Avg heart rate",Long.toString(ride.optLong("average_heart")),"bpm"});
            stats.add(new String[]{"Max heart rate",Long.toString(ride.optLong("max_heart")),"bpm"});
        }
        s.addView(grid(u,stats,3));s.addView(u.space(44));
        org.json.JSONArray zones=ride.optJSONArray("zone_ms");
        if(heartMs>0 && zones!=null && zones.length()==5){
            s.addView(u.sectionHead("Time in heart rate zones",null));s.addView(u.space(10));
            float[] parts=new float[5];int[] colors=new int[5];
            for(int z=0;z<5;z++){parts[z]=(float)(zones.optLong(z)/(double)heartMs);colors[z]=HeartSheet.zoneColor(z+1);}
            s.addView(u.meter().segments(parts,colors));s.addView(u.space(18));
            LinearLayout legend=u.row();
            for(int z=0;z<5;z++){
                LinearLayout k=u.row();View dot=u.dot(colors[z],0);k.addView(dot,new LinearLayout.LayoutParams(u.m(8),u.m(8)));k.addView(u.space(10));
                k.addView(u.text("Z"+(z+1)+"  "+Ui.clock(zones.optLong(z)),sp(20),zones.optLong(z)>0?SECONDARY:IDLE,MEDIUM));legend.addView(k,Ui.weight(1));
            }
            s.addView(legend);s.addView(u.space(16));
            s.addView(u.caption("Max "+ride.optInt("zone_max_heart")+" bpm · "+Ui.clock(heartMs)+" recorded"));
            s.addView(u.space(44));
        }else if(heartMs>0){s.addView(u.caption("Heart rate recorded for "+Ui.clock(heartMs)+" · No zones or points: no max heart rate was set"));s.addView(u.space(44));}
        if(valid){
            float coverage=(float)Math.min(1,measuredMs/Math.max(1,duration));
            s.addView(u.sectionHead("Sensor coverage",u.text(String.format(Locale.US,"%.0f%%",coverage*100),sp(22),SECONDARY,MEDIUM)));s.addView(u.space(10));
            s.addView(u.meter().set(coverage,TEXT));s.addView(u.space(16));
        }else s.addView(u.secondary("No bike readings recorded."));
        s.addView(u.space(16));
        s.addView(u.quietLink("Delete ride",()->u.sheet("Delete this ride?","This removes the ride from "+riderName(owner)+"’s history and totals. This can’t be undone.")
            .action("Cancel",Style.SECONDARY,null,true)
            .action("Delete",Style.DANGER,()->{if(owner.equals(a.rider) && a.house.delete(id,owner)){a.selectedRideId=null;a.show(MainActivity.Screen.HISTORY);a.notice("Ride deleted");}else a.notice("Ride could not be deleted");},true).show()),Ui.wrap());
        return s;
    }
    /** Numbers in rows of {@code across}: a metric label over a 44 px condensed number and its unit. "—" stays quiet. */
    static LinearLayout grid(Ui u,List<String[]> stats,int across){
        LinearLayout grid=u.column();LinearLayout line=null;
        for(int i=0;i<stats.size();i++){
            if(i%across==0){line=u.row();line.setGravity(Gravity.TOP);if(i>0)grid.addView(u.space(32));grid.addView(line);}
            String[] st=stats.get(i);boolean none="—".equals(st[1]);
            TextView v=u.number(st[1],N_MEDIUM);if(none)v.setTextColor(IDLE);
            line.addView(u.stat(st[0],v,none?"":st[2]),Ui.weight(1));
        }
        if(line!=null)for(int i=stats.size()%across;i>0 && i<across;i++)line.addView(new View(u.context),Ui.weight(1));
        return grid;
    }
}
