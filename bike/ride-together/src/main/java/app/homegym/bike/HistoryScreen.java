package app.homegym.bike;

import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.InsetDrawable;
import android.text.SpannableStringBuilder;
import android.text.TextUtils;
import android.view.*;
import android.view.accessibility.AccessibilityNodeInfo;
import android.widget.*;
import org.json.JSONArray;
import org.json.JSONObject;
import java.time.*;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.function.Supplier;
import static app.homegym.bike.Ui.*;

/**
 * What a rider has done, in three parts: a month with the chosen day's ride beside it, every ride with a picture of its kind, and this
 * week with the rider's bests. The list is the only part that also has rides without a date.
 *
 * The bike draws the shell in software, so what changes by itself is a layer of its own here. Choosing a day changes the look of two
 * days and the words beside the month; nothing is built again until the month changes.
 */
final class HistoryScreen {
    /** The parts of the page, as {@link MainActivity#historyPart} remembers them. */
    private static final int CALENDAR=0,ALL=1,RECORDS=2;
    private static final String[] PARTS={"Calendar","All Rides","Records"};
    /** How far down its line a letter of Inter starts and stands, in parts of its size. */
    private static final float CAP=.2415f,BASE=.96875f;

    private final MainActivity a;private final Ui u;private final List<JSONObject> rides;
    /** The rides with a date by month and day, the newest first on each day. Months without a ride aren't in it. */
    private final NavigableMap<YearMonth,NavigableMap<LocalDate,List<JSONObject>>> months=new TreeMap<>();
    private final Studio.Page page;private final FrameLayout tabs;private View shown;
    private JSONObject selected;

    static View build(MainActivity a){
        List<JSONObject> rides=a.house.rides(a.rider);
        return rides.isEmpty()?empty(a):new HistoryScreen(a,rides).page;
    }

    private HistoryScreen(MainActivity a,List<JSONObject> rides){
        this.a=a;u=a.u;this.rides=rides;selected=rides.get(0);
        for(JSONObject ride:rides){
            if(ride.optString("id").equals(a.selectedRideId))selected=ride;
            if(at(ride)>0)months.computeIfAbsent(YearMonth.from(date(ride)),k->new TreeMap<>()).computeIfAbsent(date(ride),k->new ArrayList<>()).add(ride);
        }
        page=Studio.page(u,"History");tabs=new FrameLayout(a);page.beside(tabs);
        if(backup(a)){View status=BoardScreen.roomy(u,u.button("Backup Details",0,Style.SECONDARY,()->a.cloud.showStatus(u)),10);status.setLayoutParams(Ui.lp(-2,u.m(MORE)));page.beside(status);}
        // After a saved or deleted ride, or for another rider, nothing is chosen yet and the page starts with its calendar.
        int part=a.selectedRideId==null?CALENDAR:a.historyPart;
        open(part==CALENDAR && at(selected)<=0?ALL:part);
    }
    private static boolean backup(MainActivity a){return Household.syncs(a.rider) && a.cloud.configured();}

    private void open(int part){
        a.historyPart=part;if(part!=CALENDAR)a.selectedRideId=selected.optString("id"); // the calendar shows the newest ride until one is chosen
        int first=months.isEmpty()?ALL:CALENDAR;tabs.removeAllViews();
        tabs.addView(BoardScreen.roomy(u,u.segmented(Arrays.copyOfRange(PARTS,first,PARTS.length),part-first,i->{if(i+first!=part)open(i+first);})));
        if(shown!=null)page.removeView(shown);
        shown=part==ALL?list():part==RECORDS?records():calendar();
        page.addView(shown,new FrameLayout.LayoutParams(-1,-1));
    }
    private void detail(JSONObject ride){selected=ride;a.selectedRideId=ride.optString("id");RideDetailScreen.open(a,ride);}
    private FrameLayout part(FrameLayout into,float x,float y,float w,float h){FrameLayout f=new FrameLayout(a);u.shellLayer(f);return u.at(into,f,x,y,w,h);}

    // ---------------------------------------------------------------- What a saved ride says
    /** What kind of ride it was; which class, show or game is the ride's title. */
    static String modeLabel(String mode){
        switch(mode){case "class":case "well":return "Class";case "scenic":return "Scenic Ride";case "watch":return "Show";case "game":return "Game";default:return "Free Ride";}
    }
    static String when(JSONObject ride,String pattern){long at=at(ride);return at>0?Ui.date(at,pattern):ride.optString("date","Date not recorded");}
    static boolean measured(JSONObject r){return Leaderboard.measured(r.optDouble("work_joules",0),r.optDouble("measured_ms",0),r.optLong("duration_ms"));}
    static boolean hasDistance(JSONObject r){return r.optDouble("distance_m",0)>0 && Leaderboard.measuredDistance(r.optDouble("distance_m",0),r.optDouble("measured_ms",0),r.optLong("duration_ms"));}
    /** Whether the bike told anything about this ride. */
    static boolean readings(JSONObject r){return measured(r) || r.optDouble("max_watts",0)>0;}
    private static boolean heard(JSONObject r){return r.optLong("heart_ms",0)>0;}
    /** What's missing of a ride that has the rest ({@link RideText#missing}). */
    static String missing(JSONObject r){return RideText.missing(r.optLong("duration_ms"),r.optDouble("heart_ms",0),readings(r)?r.optDouble("measured_ms",0):0);}
    private static long at(JSONObject ride){return ride.optLong("completed_at_ms",0);}
    private static LocalDate date(JSONObject ride){return HomeTime.day(at(ride));}
    private static String title(JSONObject ride){return ride.optString("title","Free ride");}
    /** The kind of ride and when it was, without the kind where the title already says it ("Free Ride", "Scenic · …"). */
    static String facts(JSONObject ride,String pattern){
        String kind=modeLabel(ride.optString("mode","free"));int word=kind.indexOf(' ');
        return (title(ride).regionMatches(true,0,kind,0,word<0?kind.length():word)?"":kind+" · ")+when(ride,pattern);
    }
    /** Watts over the measured part of the ride. */
    static double watts(JSONObject ride){return ride.optDouble("work_joules",0)*1000/Math.max(1,ride.optDouble("measured_ms",1));}
    static String kilojoules(double joules){return joules>=100000?whole(joules/1000):String.format(Locale.US,"%.1f",joules/1000);}
    static String whole(double value){return String.format(Locale.US,"%,.0f",value);}
    /** "1 ride", "17 rides". */
    static String count(int rides){return whole(rides)+(rides==1?" ride":" rides");}
    /** "11 h 20 min". */
    static String hours(long ms){return RideText.hours(ms);}

    /** A ride's title as shown (no bracketed tags or theme suffix), still read out, and found by the checks, as it was saved. */
    static TextView title(Ui u,String saved,float sp,String family){
        TextView view=u.text("",sp,TEXT,family);view.setFontFeatureSettings(null);bindTitle(view,saved);return view;
    }
    private static void bindTitle(TextView view,String saved){
        String clean=Ui.cleanTitle(RideText.title(saved));view.setText(clean);
        view.setAccessibilityDelegate(clean.equals(saved)?null:new View.AccessibilityDelegate(){
            @Override public void onInitializeAccessibilityNodeInfo(View host,AccessibilityNodeInfo info){super.onInitializeAccessibilityNodeInfo(host,info);info.setText(saved);}
        });
    }

    /** The app's own picture for this kind of ride: what Home, Scenic, Games and the classes show for it. */
    static Scene scene(JSONObject ride){
        String title=title(ride);
        switch(ride.optString("mode","free")){
            case "class":case "well":return STUDIOS[Math.floorMod(title.hashCode(),STUDIOS.length)];
            case "game":return says(title,"siege")?Scene.TOWERS:Scene.TRACK;
            case "watch":return Scene.SHOW;
            case "scenic":return road(title);
            default:return Scene.RIDE;
        }
    }
    private static final Scene[] STUDIOS={Scene.STUDIO,Scene.ROOM,Scene.BARS};
    /** A scenic ride by its video: one from the chooser by its category, any other by the words in its name. */
    private static Scene road(String title){
        String kind="";
        for(ScenicRules.Category c:ScenicRules.CATEGORIES)for(ScenicRules.Video v:c.videos)if(title.endsWith(v.title))kind=c.id;
        if(kind.equals("night") || says(title,"night","neon","evening"))return Scene.NIGHT;
        if(kind.equals("mountains") || says(title,"alp","pass","mountain","climb","dolomit","summit","peak","canyon","hills"))return Scene.MOUNTAINS;
        if(kind.equals("forest") || says(title,"forest","redwood","wood","trail","gravel","jungle"))return Scene.FOREST;
        if(kind.equals("cities") || says(title,"city","paris","amsterdam","london","rome","tokyo","new york","old town","street"))return Scene.CITIES;
        return Scene.COAST;
    }
    private static boolean says(String title,String... words){String t=title.toLowerCase(Locale.ROOT);for(String w:words)if(t.contains(w))return true;return false;}
    /** The scene cropped around what it's about, in a row and in the wide shapes; {@code radius} and {@code width} in mockup px. */
    static Ui.Picture picture(Ui u,JSONObject ride,float radius,float width){
        Scene scene=scene(ride);float x=.5f,y=.55f;
        if(scene==Scene.RIDE){x=.75f;y=.13f;}
        else if(scene==Scene.TRACK){x=.86f;y=.2f;}
        else if(scene==Scene.STUDIO){x=.85f;y=.67f;}
        else if(scene==Scene.TOWERS)y=width<300?0:.32f; // the small rider on top is whole in a row and left out of a wide one
        else if(scene==Scene.MOUNTAINS)y=.11f;
        else if(scene==Scene.NIGHT)y=.21f;
        else if(scene==Scene.COAST)y=.4f;
        return Studio.picture(u,scene,radius,width,x,y);
    }

    // ---------------------------------------------------------------- Calendar
    private FrameLayout grid;private TextView name,sums;private View earlier,later;private YearMonth month;
    private final Map<LocalDate,Day> days=new HashMap<>();private Chosen beside;

    /** The month at the left, the chosen ride at the right. */
    private View calendar(){
        if(at(selected)<=0)selected=months.lastEntry().getValue().lastEntry().getValue().get(0);
        FrameLayout both=new FrameLayout(a),left=part(both,32,140,900,800);
        name=u.text("",sp(40),TEXT,BOLD);name.setFontFeatureSettings(null);name.setAccessibilityHeading(true);u.at(left,name,32,4,-2,-2);
        sums=u.text("",sp(24),TERTIARY,MEDIUM);u.at(left,sums,32,56,-2,-2);
        ImageView back=reach(u,u.round(R.drawable.ic_chevron,"Previous month with rides",72,()->month(months.lowerKey(month))),REACH);back.setRotation(180);
        earlier=u.at(left,back,712-REACH,6-REACH,MORE,MORE);later=u.at(left,reach(u,u.round(R.drawable.ic_chevron,"Next month with rides",72,()->month(months.higherKey(month))),REACH),796-REACH,6-REACH,MORE,MORE);
        String[] names={"Mon","Tue","Wed","Thu","Fri","Sat","Sun"};
        for(int i=0;i<7;i++){TextView t=u.text(names[i],sp(21),TERTIARY,MEDIUM);t.setGravity(Gravity.CENTER);u.at(left,t,i*DAY,114,DAY,-2);}
        grid=u.at(left,new FrameLayout(a),0,GRID,900,-1);
        beside=new Chosen();u.at(both,beside.view,980,140,876,-1);
        fill(YearMonth.from(date(selected)));beside.show(selected);return both;
    }
    /** A day: how wide it is, where the first week starts under the page's title, and where in a day the marks under its number end. */
    private static final float DAY=900/7f,GRID=156,MARKS=87;
    /** How high a week is: all of them share the month's height, less where Manual and Auto may stand over the dock. */
    private static float tall(int weeks,boolean low){return Math.min(118,(low?555f:604f)/weeks);}
    /** Where a month ends on the screen. */
    static float monthEnds(int weeks,boolean low){return Studio.TOP+GRID+(weeks-1)*tall(weeks,low)+MARKS;}
    /** Another month opens on its newest ride. */
    private void month(YearMonth next){if(next!=null)choose(months.get(next).lastEntry().getValue().get(0));}
    private void choose(JSONObject ride){
        LocalDate before=date(selected),day=date(ride);selected=ride;a.selectedRideId=ride.optString("id");
        if(!YearMonth.from(day).equals(month))fill(YearMonth.from(day));
        else if(!day.equals(before)){days.get(before).look(false);days.get(day).look(true);}
        beside.show(ride);
    }
    /** The month's own days, week by week; the weeks share the height, whether there are four or six of them. */
    private void fill(YearMonth next){
        month=next;NavigableMap<LocalDate,List<JSONObject>> rode=months.get(next);int rides=0;long time=0;
        for(List<JSONObject> day:rode.values())for(JSONObject ride:day){rides++;time+=Math.max(0,ride.optLong("duration_ms"));}
        name.setText(Ui.withUnit(next.format(DateTimeFormatter.ofPattern("MMMM",Locale.US)),Integer.toString(next.getYear()),sp(40),BOLD));
        sums.setText(count(rides)+" · "+hours(time));
        Ui.enable(earlier,months.lowerKey(next)!=null);Ui.enable(later,months.higherKey(next)!=null);
        grid.removeAllViews();days.clear();
        LocalDate first=next.atDay(1),monday=first.minusDays(first.getDayOfWeek().getValue()-1),today=HomeTime.day(System.currentTimeMillis());
        int weeks=(int)(java.time.temporal.ChronoUnit.DAYS.between(monday,next.atEndOfMonth())/7)+1;float tall=tall(weeks,a.switchDue());
        for(int w=0;w<weeks;w++){
            LocalDate start=monday.plusDays(7L*w);boolean[] lifted=HomeServer.lifts(a,a.rider,start);
            for(int c=0;c<7;c++){
                LocalDate day=start.plusDays(c);if(!YearMonth.from(day).equals(next))continue;
                Day cell=new Day(day,rode.get(day),lifted[c],day.equals(today));cell.look(day.equals(date(selected)));
                days.put(day,cell);u.at(grid,cell,c*DAY,w*tall,DAY,tall);
            }
        }
    }
    /** A day: its number in a circle and what was done under it. White is the chosen day, a grey edge today. */
    private final class Day extends FrameLayout {
        private final TextView number;private final int words;private final GradientDrawable edge;
        Day(LocalDate day,List<JSONObject> rode,boolean lifted,boolean today){
            super(a);boolean rides=rode!=null;words=rides?TEXT:lifted?SECONDARY:IDLE;edge=today?u.oval(0):null;if(today)edge.setStroke(u.m(2),IDLE);
            number=u.text(Integer.toString(day.getDayOfMonth()),sp(28),words,rides?SEMIBOLD:MEDIUM);number.setGravity(Gravity.CENTER);u.at(this,number,(DAY-64)/2,4,64,64);
            if(rides || lifted)u.at(this,new HomeScreen.Marks(u,lifted,rides,riderColor(a.rider)),0,MARKS-14,DAY,14);
            if(!rides){setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);return;}
            setContentDescription(day.format(DateTimeFormatter.ofPattern("EEEE, MMMM d",Locale.US))+", "+count(rode.size()));
            u.tappable(this,20,()->choose(rode.get(0)));
        }
        void look(boolean on){number.setTextColor(on?BG:words);number.setBackground(on?u.oval(TEXT):edge);setSelected(on);}
    }

    /** The chosen ride. Its views stay; another ride changes their words, and the picture when it's another kind of ride. */
    private final class Chosen {
        final ScrollView view=new ScrollView(a);
        private final FrameLayout art=new FrameLayout(a),scenes=new FrameLayout(a),large=new FrameLayout(a),small=new FrameLayout(a),heart=new FrameLayout(a);
        private final LinearLayout head=u.row(),steps=u.row();
        private final TextView title,when,which;private final View previous,next,charts;private Scene scene;private JSONObject ride;
        private final Figure[] top=new Figure[3],more=new Figure[4];private final TextView silent;
        private final TextView beats,source;private final Ui.Meter zones=u.meter();private final TextView[] times=new TextView[5];
        private static final float DOT=25/876f;
        /** Where Manual and Auto may stand the picture is lower, so that the times in the zones are above them. */
        private final int less=a.switchDue()?90:0;

        Chosen(){
            view.setVerticalScrollBarEnabled(false);view.setOverScrollMode(View.OVER_SCROLL_NEVER);view.setClipToPadding(false);view.setPadding(0,0,0,u.m(Studio.foot(u)));
            LinearLayout all=u.column();view.addView(all,new FrameLayout.LayoutParams(-1,-2));
            art.addView(scenes,new FrameLayout.LayoutParams(-1,-1));art.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO); // "Ride Charts" does the same
            add(all,u.tappable(art,R_PICTURE/1.5f,()->detail(ride)),0,250-less);
            // With more rides that day their arrows lie on the picture, where they stay under the finger whatever the rides are called.
            previous=reach(u,Studio.arrow(u,true,"Previous ride",()->step(-1)),10);next=reach(u,Studio.arrow(u,false,"Next ride",()->step(1)),10);
            which=u.text("",sp(24),TEXT,SEMIBOLD);which.setGravity(Gravity.CENTER);which.setMinWidth(u.m(76));LinearLayout.LayoutParams between=Ui.wrap();between.leftMargin=between.rightMargin=-u.m(10);
            steps.addView(previous,Ui.lp(u.m(MORE),u.m(MORE)));steps.addView(which,between);steps.addView(next,Ui.lp(u.m(MORE),u.m(MORE)));steps.setBackground(new InsetDrawable(u.glass(200),u.m(10)));steps.setPadding(0,0,0,0);steps.setClickable(true);
            FrameLayout.LayoutParams corner=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.END);corner.setMargins(0,0,u.m(4),u.m(4));art.addView(steps,corner);

            LinearLayout words=u.column();title=Ui.lines(HistoryScreen.title(u,"",sp(44),BOLD),2);title.setAccessibilityHeading(true);title.setMinHeight(u.m(55));title.setGravity(Gravity.CENTER_VERTICAL);words.addView(title);
            when=u.text("",sp(24),TERTIARY,MEDIUM);when.setSingleLine(true);when.setEllipsize(TextUtils.TruncateAt.END);LinearLayout.LayoutParams under=Ui.lp(-1,-2);under.topMargin=u.m(9);words.addView(when,under);
            head.setGravity(Gravity.TOP);head.addView(words,Ui.weight(1));head.addView(u.space(24));
            head.addView(charts=BoardScreen.roomy(u,u.button("Ride Charts",0,Style.SECONDARY,()->detail(ride)),REACH),Ui.lp(-2,u.m(MORE)));
            // Both buttons can be touched a little above what one sees of them, so the words beside them stand lower by that much.
            ((LinearLayout.LayoutParams)words.getLayoutParams()).topMargin=u.m(REACH);
            head.addView(more(a,HistoryScreen.this.page,()->ride,()->{}),Ui.lp(u.m(MORE),u.m(MORE)));add(all,head,22-REACH,-2);

            float[] at={0,306,626,876};for(int i=0;i<3;i++)top[i]=new Figure(u,large,at[i],at[i+1]-at[i],72);add(all,large,37,98); // the time has the widest place, for "1:00:39"
            for(int i=0;i<4;i++)more[i]=new Figure(u,small,i*219,219,46);
            silent=u.text("No bike readings recorded.",sp(26),SECONDARY,MEDIUM);u.at(small,silent,0,4,-1,-2);add(all,small,32,74);

            u.at(heart,name("Heart Rate"),0,0,-2,-2);beats=u.text("",sp(24),TERTIARY,MEDIUM);beats.setSingleLine(true);u.end(heart,beats,0,3,-2,-2);
            u.at(heart,zones,0,46,-1,16);
            for(int i=0;i<5;i++){times[i]=u.text("",sp(22),TERTIARY,MEDIUM);times[i].setSingleLine(true);u.dotted(times[i],Ui.ZONES[i]);u.at(heart,times[i],i*175.2f,78,-2,-2);}
            add(all,heart,36,106);source=Ui.lines(u.text("",sp(22),TERTIARY,MEDIUM),2);add(all,source,12,-2);
        }
        /** One below the other, each a layer of its own. */
        private void add(LinearLayout all,View v,float gap,float height){
            u.shellLayer(v);LinearLayout.LayoutParams p=Ui.lp(-1,height<0?-2:u.m(height));p.topMargin=u.m(gap);all.addView(v,p);
        }
        private TextView name(String words){TextView t=u.text(words,sp(27),TEXT,SEMIBOLD);t.setSingleLine(true);t.setAccessibilityHeading(true);return t;}
        private void step(int by){List<JSONObject> day=months.get(month).get(date(ride));choose(day.get(day.indexOf(ride)+by));}

        void show(JSONObject ride){
            this.ride=ride;view.scrollTo(0,0);
            // The new picture lies over the old one, so there's no grey in between while it's read.
            if(scene!=scene(ride)){
                scene=scene(ride);if(scenes.getChildCount()>1)scenes.removeViewAt(0);
                scenes.addView(picture(u,ride,R_PICTURE,876).ground(scenes.getChildCount()==0?SURFACE:0),new FrameLayout.LayoutParams(-1,-1));
            }
            // Without readings and without a heart rate there's no chart to open.
            boolean any=readings(ride),chart=any || heard(ride);charts.setVisibility(chart?View.VISIBLE:View.GONE);art.setEnabled(chart);
            // A long title gets smaller; a very long one (some classes) takes two lines, and their room from the picture.
            bindTitle(title,HistoryScreen.title(ride));title.setTextSize(sp(44));float fits=44*u.m(chart?560:760)/title.getPaint().measureText(title.getText().toString());
            boolean two=fits<34;title.setTextSize(sp(two?34:Math.min(44,fits)));
            int high=u.m((two?216:250)-less);if(art.getLayoutParams().height!=high){art.getLayoutParams().height=high;art.requestLayout();}
            when.setText(facts(ride,"EEE, MMMM d · h:mm a")); // the whole weekday would push AM or PM out of the line
            List<JSONObject> day=months.get(month).get(date(ride));int index=day.indexOf(ride);steps.setVisibility(day.size()>1?View.VISIBLE:View.GONE);
            if(day.size()>1){which.setText((index+1)+" of "+day.size());which.setContentDescription("Ride "+(index+1)+" of "+day.size());Ui.enable(previous,index>0);Ui.enable(next,index+1<day.size());}

            boolean valid=measured(ride);double work=ride.optDouble("work_joules",0),peak=ride.optDouble("max_watts",0);long duration=Math.max(0,ride.optLong("duration_ms"));
            // Without any reading the time stands alone, with what's missing under it.
            top[1].shown(any);top[2].shown(any);for(Figure f:more)f.shown(any);silent.setVisibility(any?View.GONE:View.VISIBLE);
            if(!any)top[0].set("Time",Ui.clock(duration),"");
            else if(!hasDistance(ride) && valid && ride.has("pedaling_ms"))top[0].set("Pedaling Time",Ui.clock(ride.optLong("pedaling_ms")),"");
            else top[0].set("Distance",hasDistance(ride)?Ui.miles(ride.optDouble("distance_m")):null,"mi");
            top[1].set("Time",Ui.clock(duration),"");top[2].set("Work",valid?kilojoules(work):null,"kJ");
            more[0].set("Average Power",valid?whole(watts(ride)):null,"W");more[1].set("Best Power",peak>0?whole(peak):null,"W");
            more[2].set("Cadence",valid && ride.has("average_cadence")?whole(ride.optDouble("average_cadence")):null,"rpm");
            more[3].set("Calories",valid?whole(Effort.calories(work)):null,"cal");

            long beat=ride.optLong("heart_ms",0);JSONArray parts=ride.optJSONArray("zone_ms");boolean zoned=beat>0 && parts!=null && parts.length()==5;
            heart.setVisibility(beat>0?View.VISIBLE:View.GONE);
            if(beat>0){
                SpannableStringBuilder b=new SpannableStringBuilder();figure(b,Long.toString(ride.optLong("average_heart"))," bpm average · ");figure(b,Long.toString(ride.optLong("max_heart"))," highest");beats.setText(b);
                zones.setVisibility(zoned?View.VISIBLE:View.GONE);float[] share=new float[5];int longest=0;
                for(int z=0;z<5;z++){
                    long ms=zoned?parts.optLong(z):0;share[z]=(float)(ms/(double)beat);if(share[z]>share[longest])longest=z;times[z].setVisibility(zoned?View.VISIBLE:View.GONE);
                    times[z].setText("Z"+(z+1)+"  "+Ui.clock(ms));times[z].setTextColor(ms>0?SECONDARY:IDLE);
                }
                // A short time is still a whole dot with a gap after it; the longest gives up the room.
                for(int z=0;z<5;z++)if(share[z]>0 && share[z]<DOT){share[longest]-=DOT-share[z];share[z]=DOT;}
                if(zoned)zones.segments(share,Ui.ZONES);heart.getLayoutParams().height=u.m(zoned?106:34);
            }
            // Only what's missing: a whole ride needs no note.
            String lacks=missing(ride);if(beat>0 && !zoned)lacks="No max heart rate, so no zones"+(lacks.isEmpty()?"":" · "+lacks);
            source.setText(lacks);source.setVisibility(lacks.isEmpty()?View.GONE:View.VISIBLE);((LinearLayout.LayoutParams)source.getLayoutParams()).topMargin=u.m(beat>0?12:36);
        }
        private void figure(SpannableStringBuilder b,String value,String words){
            int from=b.length();b.append(value);b.setSpan(new android.text.style.ForegroundColorSpan(TEXT),from,b.length(),0);
            b.setSpan(new android.text.style.TypefaceSpan(Ui.face(SEMIBOLD)),from,b.length(),0);b.append(words);
        }
    }
    /** A figure with its unit and what it is under it. The views stay, their words change. */
    static final class Figure {
        private final TextView value,name;private final float unit;
        Figure(Ui u,FrameLayout into,float x,float wide,float size){this(u,into,x,0,wide,size);}
        Figure(Ui u,FrameLayout into,float x,float y,float wide,float size){
            unit=size>60?28:22;value=u.number("",sp(size));value.setSingleLine(true);u.at(into,value,x,y-size*CAP+2,wide,-2);
            name=u.text("",sp(22),TERTIARY,MEDIUM);name.setSingleLine(true);u.at(into,name,x,y+size*(BASE-CAP)+(size>60?16:11),wide,-2);
        }
        /** A null value is one nobody measured: "—". */
        Figure set(String what,String figure,String unit){
            name.setText(what);value.setTextColor(figure==null?IDLE:TEXT);value.setText(figure==null?"—":Ui.withUnit(figure,unit,sp(this.unit),MEDIUM));return this;
        }
        void shown(boolean on){value.setVisibility(on?View.VISIBLE:View.GONE);name.setVisibility(on?View.VISIBLE:View.GONE);}
    }

    /** What a finger finds of a button that looks 72 px high, and how far that reaches past what one sees of it. The circle of a ride's "…" stands at the right end of it. */
    static final int MORE=84,REACH=6;
    /** A round button a finger finds {@code air} px around what one sees of it. It looks the same. */
    static <T extends View> T reach(Ui u,T round,float air){
        int in=u.m(air),pad=round.getPaddingLeft()+in;round.setBackground(new InsetDrawable(round.getBackground(),in));round.setPadding(pad,pad,pad,pad);return round;
    }
    /**
     * The round "…" of a ride, in the calendar's pane and on the ride's own page. What it holds comes out beside it, at its left; a
     * touch anywhere else on the page puts that away. {@code gone}: what else goes when the ride does.
     */
    static View more(MainActivity a,FrameLayout page,Supplier<JSONObject> ride,Runnable gone){
        Ui u=a.u;ImageView dots=u.iconButton(R.drawable.rt_ic_more,"More",56,0,TEXT,()->{});
        dots.setBackground(new InsetDrawable(u.pressable(u.shape(SURFACE,200),200),u.m(2*REACH),u.m(REACH),0,u.m(REACH)));dots.setPadding(u.m(2*REACH+19),u.m(REACH+19),u.m(19),u.m(REACH+19));
        dots.setOnClickListener(v->{
            JSONObject shown=ride.get();if(shown==null)return;
            FrameLayout over=new FrameLayout(a);over.setContentDescription("Close");over.setOnClickListener(x->page.removeView(over));
            TextView delete=u.text("Delete Ride",sp(25),DANGER,SEMIBOLD);delete.setGravity(Gravity.CENTER);delete.setBackground(u.pressable(u.shape(RAISED,200),200));
            delete.setClickable(true);delete.setFocusable(true);delete.setOnClickListener(x->{
                page.removeView(over);
                // The calendar reuses this button. A change of selection must never retarget a deletion.
                if(ride.get()==shown)delete(a,shown,gone);
            });
            int[] at=new int[2],from=new int[2];dots.getLocationInWindow(at);page.getLocationInWindow(from);
            FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(u.m(230),dots.getHeight(),Gravity.TOP|Gravity.END);p.topMargin=at[1]-from[1];p.rightMargin=from[0]+page.getWidth()-at[0];
            // Keep the transparent dismissal area below Manual, even if Auto comes on with the menu open.
            int layer=page.getChildCount();
            for(int i=0;i<layer;i++)if(page.getChildAt(i) instanceof AutoSwitch){layer=i;break;}
            over.addView(delete,p);page.addView(over,layer,new FrameLayout.LayoutParams(-1,-1));
        });
        return dots;
    }
    private static void delete(MainActivity a,JSONObject ride,Runnable gone){
        String id=ride.optString("id"),owner=ride.optString("rider");
        a.u.sheet("Delete This Ride?","This removes the ride from "+riderName(owner)+"’s history and totals. This can’t be undone.")
            .action("Cancel",Style.SECONDARY,null,true)
            .action("Delete",Style.DANGER,()->{
                gone.run();
                if(!owner.equals(a.rider) || !a.house.delete(id,owner)){a.notice("The ride couldn’t be deleted");return;}
                a.selectedRideId=a.historyPart==CALENDAR?null:""; // the list and the records stay where they are
                a.show(a.screen);a.notice("Ride deleted");
            },true).show();
    }

    // ---------------------------------------------------------------- All rides
    /** The list in the page, for the shell: it puts it back to its place when the page is made anew. */
    static final String ALL_RIDES="all-rides";
    private View list(){
        FrameLayout f=new FrameLayout(a);ListView all=new ListView(a);all.setItemsCanFocus(true);all.setDivider(null);all.setSelector(android.R.color.transparent);
        all.setVerticalScrollBarEnabled(false);all.setOverScrollMode(View.OVER_SCROLL_NEVER);all.setPadding(0,0,0,u.m(Studio.foot(u)));all.setClipToPadding(false);
        all.setTag(ALL_RIDES);all.setAdapter(new Rides());u.at(f,all,Studio.EDGE-INSET,Studio.TOP,Studio.WIDE+2*INSET,-1);return f;
    }
    /** How far a row's touch reaches past the page's margins. */
    private static final int INSET=12;
    /** Numbers are set tight and reach past their end, where a view cuts them off: a space that counts as a letter keeps the "W" whole. */
    private static final String TAIL="\u00a0";
    /** One row for each ride; the first of a month has the month over it. */
    private final class Rides extends BaseAdapter {
        /** What each month came to, by its name ("December 2026", or "Earlier" for rides without a date). */
        private final Map<String,String> totals=new HashMap<>();
        Rides(){
            Map<String,double[]> sums=new HashMap<>();
            for(JSONObject r:rides){double[] s=sums.computeIfAbsent(month(r),k->new double[3]);s[0]++;s[1]+=Math.max(0,r.optLong("duration_ms"));if(hasDistance(r))s[2]+=r.optDouble("distance_m");}
            sums.forEach((name,s)->totals.put(name,count((int)s[0])+" · "+hours((long)s[1])+(s[2]>0?" · "+Ui.miles(s[2])+" mi":"")));
        }
        private String month(JSONObject r){return at(r)>0?Ui.date(at(r),"MMMM yyyy"):"Earlier";}
        @Override public int getCount(){return rides.size();}
        @Override public JSONObject getItem(int i){return rides.get(i);}
        @Override public long getItemId(int i){return i;}
        @Override public View getView(int i,View old,ViewGroup parent){
            Row row=old==null?new Row():(Row)old;String month=month(getItem(i));boolean first=i==0 || !month.equals(month(getItem(i-1)));
            row.show(getItem(i),first?month:null,totals.get(month),i==0);return row;
        }
    }
    /** Only the rows on the screen exist. Each is a layer of its own, so scrolling moves them without drawing them again. */
    private final class Row extends LinearLayout {
        private static final float COLUMN=196;
        private final FrameLayout heading=new FrameLayout(a),body=new FrameLayout(a),art=new FrameLayout(a);
        private final TextView month,sums,title,day;private final TextView[] figures=new TextView[5];private JSONObject ride;private Scene scene;
        Row(){
            super(a);setOrientation(VERTICAL);u.shellLayer(this);
            month=u.text("",T_HEADING,TEXT,TITLE);month.setFontFeatureSettings(null);month.setAccessibilityHeading(true);
            heading.addView(month,new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM));sums=u.text("",sp(24),TERTIARY,MEDIUM);FrameLayout.LayoutParams end=new FrameLayout.LayoutParams(-2,-2,Gravity.BOTTOM|Gravity.END);end.bottomMargin=u.m(3);heading.addView(sums,end);
            heading.setPadding(u.m(INSET),0,u.m(INSET),u.m(10));addView(heading);
            u.at(body,art,INSET,14,132,84);
            title=u.text("",sp(28),TEXT,SEMIBOLD);title.setSingleLine(true);title.setEllipsize(TextUtils.TruncateAt.END);u.at(body,title,INSET+160,21,640,-2);
            day=u.text("",sp(22),TERTIARY,MEDIUM);day.setSingleLine(true);day.setEllipsize(TextUtils.TruncateAt.END);u.at(body,day,INSET+160,62,640,-2);
            for(int i=0;i<5;i++){figures[i]=u.number("",sp(34));figures[i].setSingleLine(true);figures[i].setGravity(Gravity.END);u.end(body,figures[i],INSET-5+(4-i)*COLUMN,34,COLUMN,-2);}
            addView(u.tappable(body,16,()->detail(ride)),new LayoutParams(-1,u.m(112)));
        }
        void show(JSONObject ride,String name,String totals,boolean top){
            this.ride=ride;heading.setVisibility(name==null?GONE:VISIBLE);
            if(name!=null){int year=name.indexOf(' ');month.setText(year<0?name:Ui.withUnit(name.substring(0,year),name.substring(year+1),T_HEADING,TITLE));sums.setText(totals);heading.getLayoutParams().height=u.m(top?60:104);}
            if(scene!=scene(ride)){scene=scene(ride);art.removeAllViews();art.addView(picture(u,ride,20,132));}
            bindTitle(title,HistoryScreen.title(ride));day.setText(when(ride,"EEEE, MMMM d · h:mm a"));boolean valid=measured(ride);double work=ride.optDouble("work_joules",0);
            set(0,hasDistance(ride)?Ui.miles(ride.optDouble("distance_m")):null,"mi");set(1,Ui.clock(ride.optLong("duration_ms")),"");
            set(2,valid && work>0?kilojoules(work):null,"kJ");set(3,valid?whole(watts(ride)):null,"W");
            set(4,ride.optLong("heart_ms",0)>0?Long.toString(ride.optLong("average_heart")):null,"bpm");
        }
        private void set(int i,String value,String unit){figures[i].setTextColor(value==null?IDLE:TEXT);figures[i].setText(value==null?"—"+TAIL:Ui.withUnit(value,unit.isEmpty()?unit:unit+TAIL,sp(20),MEDIUM));}
    }

    // ---------------------------------------------------------------- Records
    /** This week against its goal as a ring, and the rider's bests with the ride each belongs to. */
    private View records(){
        long now=System.currentTimeMillis(),goal=a.house.goalMinutes(a.rider),done=0;int count=0;
        List<Leaderboard.Ride> scores=a.house.scores();PersonalStats best=PersonalStats.calculate(scores,a.rider,now);
        for(Leaderboard.Entry e:Leaderboard.calculate(scores,Household.riders(),Leaderboard.Metric.TIME,Leaderboard.Period.WEEK,now))
            if(e.rider.equals(a.rider)){done=RaceMath.savedMinutes(e.durationMs);count=(int)e.rideCount;}
        FrameLayout f=new FrameLayout(a),week=part(f,64,150,440,780);
        TextView head=u.heading("This Week");head.setGravity(Gravity.CENTER_HORIZONTAL);u.at(week,head,0,0,440,-2);
        u.at(week,new Ui.Ring(a,u.m(30)).set(goal>0?Math.min(1f,done/(float)goal):0,0,riderColor(a.rider)),0,72,440,440);
        TextView minutes=u.number(Long.toString(done),sp(132));minutes.setGravity(Gravity.CENTER);Ui.fit(minutes,40);u.at(week,minutes,50,196,340,160);
        TextView of=u.text(goal>0?"of "+goal+" min":"min",sp(28),TERTIARY,MEDIUM);of.setGravity(Gravity.CENTER_HORIZONTAL);u.at(week,of,50,352,340,-2);
        TextView note=u.text(count==0?"No rides this week":goal>0 && done>=goal?count(count)+" · Goal met":count(count)+(goal>0?" · "+(goal-done)+" min to go":""),sp(26),SECONDARY,MEDIUM);
        note.setGravity(Gravity.CENTER_HORIZONTAL);u.at(week,note,0,546,440,-2);
        FrameLayout edit=new FrameLayout(a);edit.addView(BoardScreen.roomy(u,u.button(goal>0?"Edit Goal":"Set Goal",0,Style.SECONDARY,a::editGoal),REACH),new FrameLayout.LayoutParams(-2,-1,Gravity.CENTER_HORIZONTAL));u.at(week,edit,0,604-REACH,440,MORE);

        FrameLayout bests=part(f,640,150,1240,780);
        best(bests,0,0,"Farthest Ride",best.longestMeters>0?Ui.miles(best.longestMeters):null,"mi",
            held(scores,r->r.distanceMeters==best.longestMeters && Leaderboard.measuredDistance(r.distanceMeters,r.measuredMs,r.durationMs)));
        best(bests,1,0,"Most Work",best.mostWorkJ>0?whole(best.mostWorkJ/1000):null,"kJ",
            held(scores,r->r.workJoules==best.mostWorkJ && Leaderboard.measured(r.workJoules,r.measuredMs,r.durationMs)));
        best(bests,0,1,"Best Average Power",best.bestAverageWatts>0?whole(best.bestAverageWatts):null,"W",
            held(scores,r->r.durationMs>=300000 && r.workJoules*1000/r.measuredMs==best.bestAverageWatts));
        best(bests,1,1,"All Time",best.totalMeters>0?Ui.miles(best.totalMeters):null,"mi",null);
        u.at(bests,u.text(best.rides>0?count((int)best.rides)+" · "+hours(best.totalMs):"No saved rides yet",sp(26),SECONDARY,MEDIUM),CELL+48+INSET,390+166,-2,-2);
        return f;
    }
    private static final float CELL=592;
    /** One of the four: what it is, the figure, and the ride it's from. A tap opens that ride. */
    private void best(FrameLayout into,int column,int row,String name,String value,String unit,JSONObject ride){
        FrameLayout f=new FrameLayout(a);
        TextView what=u.text(name,sp(27),TEXT,SEMIBOLD);what.setAccessibilityHeading(true);u.at(f,what,INSET,8,-2,-2);
        TextView figure=u.number(value==null?"—":Ui.withUnit(value,unit,sp(32),MEDIUM),sp(96));figure.setSingleLine(true);if(value==null)figure.setTextColor(IDLE);u.at(f,figure,INSET-3,34,CELL,-2);
        if(value!=null && ride!=null){
            u.at(f,picture(u,ride,20,132),INSET,166,132,84);
            TextView title=title(u,title(ride),sp(26),SEMIBOLD);title.setSingleLine(true);title.setEllipsize(TextUtils.TruncateAt.END);u.at(f,title,INSET+156,174,CELL-156,-2);
            u.at(f,u.text(when(ride,"EEEE, MMMM d, yyyy"),sp(22),TERTIARY,MEDIUM),INSET+156,212,-2,-2);
            u.tappable(f,20,()->detail(ride));
        }
        u.at(into,f,column*(CELL+48),row*390,CELL+2*INSET,266);
    }
    private interface Holds {boolean it(Leaderboard.Ride r);}
    /** This rider's ride that holds a record, by the same rules that found the record. */
    private JSONObject held(List<Leaderboard.Ride> scores,Holds record){
        for(Leaderboard.Ride r:scores)if(a.rider.equals(r.rider) && record.it(r))for(JSONObject ride:rides)if(ride.optString("id").equals(r.id))return ride;
        return null;
    }

    // ---------------------------------------------------------------- No rides
    /** Nothing saved, or nothing readable: a road, what's the matter, and where to go from here. */
    private static View empty(MainActivity a){
        Ui u=a.u;Studio.Page page=Studio.page(u,"History");
        View art=Studio.picture(u,Scene.COAST,R_PICTURE,Studio.WIDE,.5f,.5f);u.shellLayer(art);u.at(page,art,Studio.EDGE,Studio.TOP,Studio.WIDE,712-Studio.TOP);
        FrameLayout low=new FrameLayout(a);u.shellLayer(low);u.at(page,low,Studio.EDGE,712,Studio.WIDE,140);
        boolean readable=a.house.historyReadable();TextView what=u.text(readable?"No saved rides":"Couldn’t read saved rides",sp(48),TEXT,BOLD);what.setFontFeatureSettings(null);what.setAccessibilityHeading(true);u.at(low,what,0,38,-2,-2);
        LinearLayout actions=u.row();boolean classes=BuildFlags.EXTRAS.classes(a);
        if(backup(a)){actions.addView(u.button("Backup Details",0,Style.SECONDARY,()->a.cloud.showStatus(u)),Ui.lp(-2,-1));actions.addView(Studio.gap(u,16));}
        if(!readable)actions.addView(u.button("Try Again",0,Style.START,()->a.show(MainActivity.Screen.HISTORY)),Ui.lp(-2,-1));
        else{
            actions.addView(u.button(a.house.goalMinutes(a.rider)>0?"Edit Goal":"Set Goal",0,Style.SECONDARY,a::editGoal),Ui.lp(-2,-1));actions.addView(Studio.gap(u,16));
            actions.addView(u.button(a.riding()?"Current Ride":classes?"Browse Classes":"Browse Rides",0,Style.START,
                ()->a.show(a.riding()?MainActivity.Screen.HOME:classes?MainActivity.Screen.CLASSES:MainActivity.Screen.WATCH)),Ui.lp(-2,-1));
        }
        u.end(low,actions,0,22,-2,88);return page;
    }
}
