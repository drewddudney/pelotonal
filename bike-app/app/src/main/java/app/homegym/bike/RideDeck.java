package app.homegym.bike;

import android.graphics.drawable.Drawable;
import android.graphics.drawable.LayerDrawable;
import android.view.*;
import android.widget.*;
import static app.homegym.bike.Ui.*;

/**
 * The ride's numbers along the bottom of the full-screen screens (Watch mode, Scenic): the ride clock and this ride's miles,
 * then cadence, power and resistance big enough to read from the saddle, heart rate in its zone colour, and the screen's own
 * controls at the right end ({@link #trailing}). It never folds away.
 *
 * The figures are alive, and their colour means something (StatMeter under each number): miles roll like an odometer over a bar
 * in the rider's colour filling toward the next whole mile (MilesStat marks each mile); cadence fills white on a 0–130 rpm
 * scale; power fills gold toward the ride's best; resistance is cut from a blue-to-red scale of 0–100; heart rate is five zone
 * segments lit up to the current one. A missing reading is a dim "—".
 *
 * It's a SURFACE bar with a hairline on top, and the page sits above it, so the deck never covers a service's own controls;
 * {@link #leading} holds Back.
 */
final class RideDeck {
    /** The deck's height and the clock's size in design px (1920×1080). */
    static final int HEIGHT_PX=176;
    private static final float CLOCK=64;
    /** The gauge under each figure: its bar's thickness and how far under the digits it sits (design px). */
    private static final float METER_PX=6,METER_GAP=9;
    /** The figures' size: 72 px, to leave room for Back and the screen's controls. */
    private static final float BIG=72;
    /** A figure's width, and its gauge's. */
    private static final int CELL_PX=196,METER_WIDTH_PX=140;

    final FrameLayout view;
    /** Before the clock: Back. */
    final LinearLayout leading;
    /** After the metrics: the screen's own controls. */
    final LinearLayout trailing;
    final Cell time,distance,cadence,resistance,power,heart;
    private final Ui u;
    private final LinearLayout row;
    private final MilesStat miles;

    /**
     * One metric: its label over the number, the unit after it, its gauge just under the digits ({@link #meter}; null for the
     * clock and a screen's own cell, which keep the same room so every cell's lines match), and an optional line under that.
     */
    final class Cell {
        final LinearLayout view;final TextView label,value,unit,sub;final float size;
        final StatMeter meter;
        /** Miles only: the rolling figure that stands in for {@link #value}. */
        final OdometerView odometer;
        Cell(String name,String unitText,float sizePx,int widthPx){this(name,unitText,sizePx,widthPx,false,null);}
        Cell(String name,String unitText,float sizePx,int widthPx,boolean metered,String odometerWidest){
            size=sizePx;view=u.column();view.setGravity(Gravity.TOP);view.setClipChildren(false);
            label=u.metricLabel(name);view.addView(label,wrap());
            // Every cell's number sits in a row as tall as the biggest, and every cell keeps room for its gauge and its second
            // line, so the labels, numbers, gauges and notes each line up across the deck.
            LinearLayout line=u.row();line.setGravity(Gravity.BOTTOM);line.setMinimumHeight(u.m(BIG*1.22f));line.setClipChildren(false);
            value=u.number("—",sp(sizePx));value.setSingleLine(true);
            odometer=odometerWidest==null?null:new OdometerView(u.context,sp(sizePx),odometerWidest);
            line.addView(odometer==null?value:odometer,wrap());
            unit=u.text(unitText,sp(24),TERTIARY,MEDIUM);unit.setSingleLine(true);
            LinearLayout.LayoutParams up=wrap();up.leftMargin=u.m(6);up.bottomMargin=u.m(sizePx*.11f);
            if(!unitText.isEmpty())line.addView(unit,up);
            LinearLayout.LayoutParams lp=wrap();lp.topMargin=u.m(4);view.addView(line,lp);
            meter=metered?new StatMeter(u.context,u.m(METER_PX)):null;View gauge=meter==null?new View(u.context):meter;
            int thick=meter==null?new StatMeter(u.context,u.m(METER_PX)).thickness():meter.thickness();
            LinearLayout.LayoutParams gp=new LinearLayout.LayoutParams(u.m(METER_WIDTH_PX),thick);
            // The gauge sits in the room under the digits' baseline (they have no descenders), so the deck is no taller for it.
            gp.topMargin=u.m(METER_GAP)-u.m(BIG*.2f);view.addView(gauge,gp);
            sub=u.text(" ",sp(20),TERTIARY,SEMIBOLD);sub.setSingleLine(true);sub.setVisibility(View.INVISIBLE);
            LinearLayout.LayoutParams sp=wrap();sp.topMargin=u.m(2);view.addView(sub,sp);
            row.addView(view,new LinearLayout.LayoutParams(u.m(widthPx),-2));
        }
        private String spoken;
        void set(String v,boolean live){setColored(v,live?TEXT:IDLE);}
        void setColored(String v,int color){
            if(value.getCurrentTextColor()!=color)value.setTextColor(color);
            // Some screens replace a cell's accessible label while showing controls.
            // Restore it on the next update, even if the number itself didn't move.
            if(v.contentEquals(value.getText()) && spoken!=null && spoken.equals(view.getContentDescription()))return;
            MainActivity.setText(value,v);
            spoken=label.getText()+" "+v+(unit.getText().length()>0?" "+unit.getText():"");
            view.setContentDescription(spoken);
        }
        void note(String text,int color){
            boolean show=text!=null && !text.isEmpty();
            int visibility=show?View.VISIBLE:View.INVISIBLE;
            if(sub.getVisibility()!=visibility)sub.setVisibility(visibility);
            if(show){
                MainActivity.setText(sub,text);
                if(sub.getCurrentTextColor()!=color)sub.setTextColor(color);
            }
        }
    }

    RideDeck(Ui u){
        this.u=u;
        view=new FrameLayout(u.context);view.setClipChildren(false);
        row=u.row();row.setGravity(Gravity.BOTTOM);row.setClipChildren(false);row.setPadding(u.m(48),0,u.m(40),u.m(26));
        leading=u.row();leading.setVisibility(View.GONE);row.addView(leading,wrap());
        // The clock and the ride's miles at the left, the three figures a rider acts on together in the middle, heart rate and
        // the screen's controls at the right.
        time=new Cell("Ride time","",CLOCK,200);
        distance=new Cell("Distance","mi",BIG,200,true,"");miles=new MilesStat(distance.odometer,distance.meter,distance.label);
        rule();
        row.addView(u.fill());
        cadence=new Cell("Cadence","rpm",BIG,CELL_PX,true,null);
        power=new Cell("Power","W",BIG,CELL_PX,true,null);
        resistance=new Cell("Resistance","",BIG,CELL_PX-12,true,null);resistance.meter.ramp();
        row.addView(u.fill());
        heart=new Cell("Heart rate","bpm",BIG,CELL_PX,true,null);heart.meter.zones();
        trailing=u.row();trailing.setGravity(Gravity.CENTER_VERTICAL|Gravity.END);row.addView(trailing,wrap());
        LayerDrawable ground=new LayerDrawable(new Drawable[]{u.shape(SURFACE,0),u.shape(LINE,0)});ground.setLayerHeight(1,1);ground.setLayerGravity(1,Gravity.TOP|Gravity.FILL_HORIZONTAL);
        view.setBackground(ground);
        view.addView(row,new FrameLayout.LayoutParams(-1,-2,Gravity.BOTTOM));
    }
    /** A hairline between the totals (clock, miles) and the live figures. */
    private View rule(){View v=new View(u.context);v.setBackgroundColor(RULE);LinearLayout.LayoutParams p=new LinearLayout.LayoutParams(Math.max(1,u.dp(1)),u.m(88));p.rightMargin=u.m(44);p.bottomMargin=u.m(10);row.addView(v,p);return v;}

    /** The deck's height in pixels: what the page above it stays clear of. */
    int height(){return u.m(HEIGHT_PX);}

    /** A screen's own figure as one more cell after heart rate (Scenic's speed, Watch mode's gate), tappable. */
    Cell extra(String label,String unit,Runnable action){
        Cell c=new Cell(label,unit,BIG,CELL_PX);row.removeView(c.view);
        row.addView(c.view,row.indexOfChild(heart.view)+1,new LinearLayout.LayoutParams(u.m(CELL_PX),-2));
        if(action!=null){c.view.setContentDescription(label);u.tappable(c.view,8,action);}
        return c;
    }
    /** Back, before the clock. The page shows whose it is, so no name beside it. */
    void lead(View back){
        leading.setVisibility(View.VISIBLE);leading.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout.LayoutParams bp=wrap();bp.rightMargin=u.m(28);leading.addView(back,bp);
        ((LinearLayout.LayoutParams)leading.getLayoutParams()).bottomMargin=u.m(14);
    }

    /** The ride's live numbers, from the screen's own updates. Missing readings show "—", dimmed. */
    void update(RideService ride){
        if(ride==null)return;
        time.set(Ui.clock(ride.engine.durationMs),true);
        BikeTelemetry.Sample s=ride.latest;boolean fresh=s!=null && s.fresh();
        power.set(fresh?RideText.sensor(s.watts):"—",fresh);
        cadence.set(fresh?Long.toString(s.cadence):"—",fresh);
        resistance.set(fresh?Integer.toString(s.resistance):"—",fresh);
        miles.set(ride.engine.distanceMeters,ride.rider);
        String description="Distance "+distance.odometer.text()+" mi";
        if(!description.equals(distance.view.getContentDescription()))distance.view.setContentDescription(description);
        power.meter.fill(fresh?RideStats.fraction(s.watts,0,RideStats.powerScale(ride.engine.maxWatts)):-1,GOLD);
        resistance.meter.fill(fresh?RideStats.fraction(s.resistance,0,100):-1,TEXT);
        boolean heard=ride.heartFresh();int zone=HeartSheet.liveZone(ride);
        int heartColor=!heard?IDLE:zone>0?HeartSheet.zoneColor(zone):TEXT;
        heart.setColored(heard?RideText.sensor(ride.heart.bpm):"—",heartColor);
        heart.note(!heard?null:zone>0?"Zone "+zone:HeartSheet.needsMax(ride)?"Set max HR":null,zone>0?HeartSheet.zoneColor(zone):TERTIARY);heart.meter.zone(heard?zone:0);
        cadence.meter.fill(fresh?RideStats.fraction(s.cadence,0,RideStats.CADENCE_SCALE):-1,TEXT);
    }
}
