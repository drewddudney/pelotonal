package app.homegym.bike;

import android.content.Context;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * The current rider's heart rate, as a sheet of plain rows: the live reading in words after a dot, max heart rate (which sets the
 * zones; tap to change it), the five zones with their ranges, and the strap.
 */
final class HeartSheet {
    private HeartSheet(){}
    /** Zone colours, from the palette: every zone the app shows (heart numbers, charts, the HUD) comes through {@link #zoneColor}. */
    private static final int[] ZONE_COLORS={BLUE,GREEN,GOLD,ORANGE,RED};
    static int zoneColor(int zone){return zone>=1 && zone<=5?ZONE_COLORS[zone-1]:TEXT;}
    /** Live heart text such as "142" plus its zone (0 when unknown or stale). */
    static int liveZone(RideService ride){RideService.Heart h=ride==null?null:ride.heart;return h!=null && h.fresh()?Effort.zone(h.bpm,ride.engine.maxHeartRate):0;}

    /** No max heart rate is known for this rider, so their heart rate has no zones and earns no points. */
    static boolean needsMax(RideService ride){return ride!=null && !Effort.validMax(ride.engine.maxHeartRate);}

    /** @param findStrap starts the strap search, or null where that isn't offered (Watch mode). */
    static Ui.Sheet show(Context c,Ui u,RideService ride,Runnable findStrap){
        if(ride==null)return null;
        String who=ride.rider;Household h=new Household(c.getSharedPreferences("household",Context.MODE_PRIVATE));
        Ui.Sheet s=u.sheet("Heart rate",riderName(who));
        RideService.Heart now=ride.heart;boolean fresh=now!=null && now.fresh();
        String live=fresh?String.format(Locale.US,"%.0f bpm now, from %s",now.bpm,now.source):!ride.heartStatus.isEmpty()?ride.heartStatus:"No heart rate right now";
        s.body.addView(u.space(24));
        LinearLayout status=u.status(fresh?GREEN:IDLE,live);((TextView)status.getChildAt(2)).setTextSize(sp(22));((TextView)status.getChildAt(2)).setTextColor(fresh?TEXT:SECONDARY);
        s.body.addView(status);s.body.addView(u.space(20));
        // The rider's own number first, else what their watch sent. Without one there are no zones and no points, and it says so.
        int m=h.zoneMaxHeart(who);boolean known=Effort.validMax(m);
        s.body.addView(u.divider());
        String detail=!known?"Not set. Heart zones and points need it.":h.maxHeart(who)>0?"Set on this bike":"From the watch";
        LinearLayout end=u.row();end.addView(u.rowValue(known?m+" bpm":"Set"));end.addView(u.space(12));end.addView(u.glyph(R.drawable.ic_chevron,IDLE,20));
        s.body.addView(u.listRow("Max heart rate",detail,end,()->{s.dialog.dismiss();max(c,u,h,who,()->show(c,u,ride,findStrap));}));
        s.body.addView(u.divider());
        if(known)for(int z=1;z<=5;z++){
            LinearLayout r=u.row();r.setPadding(0,u.m(14),0,u.m(14));
            View dot=u.dot(zoneColor(z),0);r.addView(dot,new LinearLayout.LayoutParams(u.m(8),u.m(8)));r.addView(u.space(16));
            r.addView(u.text("Zone "+z+"  ·  "+Effort.ZONE_NAMES[z-1]+"  ·  "+pointsPerMinute(z)+" pts/min",sp(22),TEXT,MEDIUM),Ui.weight(1));
            r.addView(u.rowValue(Effort.zoneRange(z,m)));s.body.addView(r);s.body.addView(u.divider());
        }
        String strap=h.strapName(who);
        if(!strap.isEmpty() || findStrap!=null){
            View strapEnd=!strap.isEmpty()?u.quietLink("Forget",()->{h.setStrap(who,"",null);ride.heartSettingsChanged();s.dialog.dismiss();})
                :u.quietLink("Find a strap",()->{s.dialog.dismiss();findStrap.run();});
            s.body.addView(u.listRow(strap.isEmpty()?"No strap paired":strap,strap.isEmpty()?null:ride.heartStatus.isEmpty()?"Bluetooth heart rate strap":ride.heartStatus,strapEnd,null));
        }
        s.action("Done",Style.PRIMARY,null,true);
        return s.show(700);
    }
    /** 220 minus age: only a rough guess, for riders who don't know their own maximum. 0 for an age it doesn't fit. */
    static int fromAge(int age){return age>=10 && age<=100?220-age:0;}
    /**
     * Sets a rider's max heart rate, typed or worked out from their age. RideService hears the change and uses it at once;
     * time already recorded keeps the zones it had.
     */
    static void max(Context c,Ui u,Household h,String who,Runnable done){
        int current=h.maxHeart(who);
        Ui.Sheet s=u.sheet("Max heart rate",riderName(who)+" · sets the heart zones and points");
        EditText bpm=u.input("Max heart rate in bpm");bpm.setInputType(android.text.InputType.TYPE_CLASS_NUMBER);bpm.setContentDescription("Max heart rate");
        if(current>0)bpm.setText(Integer.toString(current));
        EditText age=u.input("Or your age");age.setInputType(android.text.InputType.TYPE_CLASS_NUMBER);age.setContentDescription("Age");
        s.body.addView(u.space(28));s.body.addView(bpm,new LinearLayout.LayoutParams(-1,-2));
        s.body.addView(u.space(20));s.body.addView(age,new LinearLayout.LayoutParams(-1,-2));
        s.body.addView(u.space(20));
        s.body.addView(u.caption("Your highest measured heart rate is best. Age gives a rough guess: 220 minus age. The age isn’t kept."));
        age.addTextChangedListener(new android.text.TextWatcher(){
            public void beforeTextChanged(CharSequence t,int a,int b,int n){}
            public void onTextChanged(CharSequence t,int a,int b,int n){int guess=fromAge(number(t));if(guess>0)bpm.setText(Integer.toString(guess));}
            public void afterTextChanged(android.text.Editable e){}
        });
        if(current>0)s.leading("Clear",Style.DANGER,()->{h.setMaxHeart(who,0);if(done!=null)done.run();});
        s.action("Cancel",Style.SECONDARY,done,true);
        s.action("Save",Style.PRIMARY,()->{
            int value=number(bpm.getText());
            if(!Effort.validMax(value)){bpm.setError("Enter 120–230");return;}
            h.setMaxHeart(who,value);s.dialog.dismiss();if(done!=null)done.run();
        },false);
        s.show(620);
    }
    private static int number(CharSequence text){
        try{return Integer.parseInt(text.toString().trim());}catch(NumberFormatException e){return 0;}
    }
    /** What a minute in each zone is worth in the monthly race (ZoneScore.QUARTERS). */
    static String pointsPerMinute(int zone){
        return java.math.BigDecimal.valueOf(ZoneScore.QUARTERS[zone-1]*25L,2).stripTrailingZeros().toPlainString();
    }
}
