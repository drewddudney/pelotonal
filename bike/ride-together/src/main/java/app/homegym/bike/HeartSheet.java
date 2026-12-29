package app.homegym.bike;

import android.content.Context;
import android.content.Intent;
import android.os.*;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import static app.homegym.bike.Ui.*;

/**
 * The current rider's heart: the beat right now as the one large number, the five zones side by side with the one it's in lit, and
 * under them the maximum they are worked out from and the strap. It follows the heart once a second while it's open.
 */
final class HeartSheet {
    private HeartSheet(){}
    /** Every zone the app shows (heart numbers, charts, the class player) takes its colour here. */
    static int zoneColor(int zone){return zone>=1 && zone<=5?Effort.ZONE_COLORS[zone-1]:TEXT;}
    /** Live heart text such as "142" plus its zone (0 when unknown or stale). */
    static int liveZone(RideService ride){RideService.Heart h=ride==null?null:ride.heart;return h!=null && h.fresh()?Effort.zone(h.bpm,ride.engine.maxHeartRate):0;}

    /** @param findStrap starts the strap search, or null where that isn't offered (Watch mode). */
    static Ui.Sheet show(Context c,Ui u,RideService ride,Runnable findStrap){
        if(ride==null)return null;
        String who=ride.rider;Household h=new Household(c.getSharedPreferences("household",Context.MODE_PRIVATE));
        // The watch's own maximum goes first and can't be changed here; without one a rider types theirs.
        int max=h.zoneMaxHeart(who);boolean known=Effort.validMax(max),assigned=Household.profiles().slot(who)>=0,types=h.typesMaxHeart(who);
        boolean points=Household.earnsPoints(who,System.currentTimeMillis()); // zones earn something only in a race for points
        Ui.Sheet s=u.panel(Gravity.CENTER,.95f).wide(1200);
        LinearLayout page=u.column();page.setPadding(u.m(64),u.m(48),u.m(64),u.m(36));s.body.addView(page,new LinearLayout.LayoutParams(-1,-2));
        page.addView(u.sheetHead("Heart Rate",riderName(who),u.iconButton(R.drawable.ic_close,"Close",56,GLASS,TEXT,()->s.close(null))));

        LinearLayout now=u.row();now.setBaselineAligned(false);now.setGravity(Gravity.CENTER_VERTICAL);
        TextView bpm=u.number("",sp(150)),name=u.text("",sp(38),TEXT,BOLD),from=u.text("",sp(24),TERTIARY,MEDIUM);
        View none=u.glyph(R.drawable.ic_heart,IDLE,96);now.addView(none);
        now.addView(bpm,Ui.tight(bpm,.06f,Ui.wrap()));now.addView(u.space(40));
        LinearLayout words=u.column();words.addView(name);words.addView(u.space(8));words.addView(from);now.addView(words,Ui.weight(1));
        now.setMinimumHeight(u.m(150));LinearLayout.LayoutParams np=Ui.lp(-1,-2);np.topMargin=u.m(38);page.addView(now,np);

        Zone[] zones=new Zone[known?5:0];
        if(known){
            LinearLayout row=u.row();row.setBaselineAligned(false);
            for(int z=1;z<=5;z++){zones[z-1]=new Zone(u,z,max,points);LinearLayout.LayoutParams p=Ui.weight(1);if(z>1)p.leftMargin=u.m(16);row.addView(zones[z-1].view,p);}
            LinearLayout.LayoutParams rp=Ui.lp(-1,-2);rp.topMargin=u.m(44);page.addView(row,rp);
        }
        page.addView(u.space(28));
        if(types){
            LinearLayout end=u.row();if(known){end.addView(u.rowValue(max+" bpm"));end.addView(u.space(20));}
            end.addView(u.rowButton(known?"Change":"Set",()->s.close(()->HouseSheets.maxHeart(u,h,who,()->show(c,u,ride,findStrap)))));
            page.addView(u.listRow("Max heart rate",known?"Set on this bike":"Heart zones need it",end,null));
        }else page.addView(u.listRow("Max heart rate",known?"From Apple Health":assigned?"Connect your Apple Watch for heart zones":"Heart zones need an assigned Apple Watch",u.rowValue(known?max+" bpm":"—"),null));
        String strap=h.strapName(who);
        if(!strap.isEmpty() || findStrap!=null){
            TextView end=!strap.isEmpty()?u.rowButton("Forget",()->{h.setStrap(who,"",null);ride.heartSettingsChanged();s.dialog.dismiss();})
                :u.rowButton("Find a Strap",()->s.close(findStrap));
            page.addView(u.divider());
            page.addView(u.listRow(strap.isEmpty()?"Heart rate strap":strap,strap.isEmpty()?"None paired":ride.heartStatus.isEmpty()?"Bluetooth heart rate strap":ride.heartStatus,end,null));
        }
        Handler ui=new Handler(Looper.getMainLooper());
        Runnable tick=new Runnable(){public void run(){
            RideService.Heart heart=ride.heart;boolean fresh=heart!=null && heart.fresh();int zone=fresh?Effort.zone(heart.bpm,max):0;
            if(fresh)MainActivity.setText(bpm,String.format(Locale.US,"%.0f",heart.bpm));
            int a=fresh?View.VISIBLE:View.GONE,b=fresh?View.GONE:View.VISIBLE;if(bpm.getVisibility()!=a)bpm.setVisibility(a);if(none.getVisibility()!=b)none.setVisibility(b);
            MainActivity.setText(name,!fresh?"No heart rate":zone>0?"Zone "+zone+" · "+Effort.ZONE_NAMES[zone-1]:"bpm");
            MainActivity.setText(from,fresh?(zone>0?"bpm, from ":"From ")+heart.source:ride.heartStatus.isEmpty()?"Start a workout on your Watch, or wear a strap":ride.heartStatus);
            for(Zone z:zones)z.lit(zone);
            if(s.dialog.isShowing())ui.postDelayed(this,1000);
        }};
        s.show();tick.run();
        return s;
    }
    /** A zone: its bar, its name and where it starts and ends, and what a minute in it is worth in a race for points. */
    private static final class Zone {
        final LinearLayout view;private final int zone;private final View bar;private final TextView title;private int now=-1;
        Zone(Ui u,int zone,int max,boolean points){
            this.zone=zone;view=u.column();bar=new View(u.context);bar.setBackground(u.shape(zoneColor(zone),200));view.addView(bar,Ui.lp(-1,u.m(18)));view.addView(u.space(18));
            title=u.text("Zone "+zone,sp(26),TEXT,SEMIBOLD);view.addView(title);view.addView(u.space(4));
            view.addView(u.text(Effort.ZONE_NAMES[zone-1],sp(22),TERTIARY,MEDIUM));view.addView(u.space(10));
            view.addView(u.text(Effort.zoneRange(zone,max),sp(22),SECONDARY,MEDIUM));
            if(points){view.addView(u.space(4));view.addView(u.text(pointsPerMinute(zone)+(ZoneScore.QUARTERS[zone-1]==4?" pt/min":" pts/min"),sp(22),TERTIARY,MEDIUM));}
        }
        void lit(int live){
            if(live==now)return;now=live;boolean on=live==0 || live==zone;
            bar.setAlpha(on?1f:.3f);title.setTextColor(on?TEXT:TERTIARY);view.setSelected(live==zone);
        }
    }
    /** What a minute in each zone is worth in a race for points (ZoneScore.QUARTERS). */
    static String pointsPerMinute(int zone){
        return java.math.BigDecimal.valueOf(ZoneScore.QUARTERS[zone-1]*25L,2).stripTrailingZeros().toPlainString();
    }

    /** Lists the heart rate straps nearby so that the rider can pick theirs once. The shell has asked for what Android needs first. */
    static void find(MainActivity a){
        Ui u=a.u;String who=a.rider;
        android.location.LocationManager places=(android.location.LocationManager)a.getSystemService(Context.LOCATION_SERVICE);
        if(Build.VERSION.SDK_INT<31 && places!=null && !places.isLocationEnabled()){
            u.sheet("Turn On Location","Android only lets apps find Bluetooth heart rate straps while Location is on. Pelotonal doesn’t use your location.")
                .action("Cancel",Style.SECONDARY,null,true)
                .action("Open Location Settings",Style.PRIMARY,()->{try{a.startActivity(new Intent(android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS));}catch(RuntimeException e){a.notice("Location settings aren’t available on this bike");}},true).show();
            return;
        }
        Ui.Sheet s=u.sheet("Find a Strap","Wear it and wet the pads, so that it wakes up.");
        LinearLayout list=u.column();s.body.addView(u.space(26));s.body.addView(list);
        LinearLayout state=u.status(a.u.accent(),"Searching…");TextView words=(TextView)state.getChildAt(2);words.setTextSize(sp(24));words.setSingleLine(false);
        state.setGravity(Gravity.CENTER);state.setMinimumHeight(u.m(88));list.addView(state);
        Runnable[] stop={null};
        stop[0]=HeartMonitor.find(a,new HeartMonitor.Found(){
            public void found(String address,String name){
                MainActivity.setText(words,"Tap yours");
                list.addView(u.divider());list.addView(u.listRow(name,null,null,()->{a.house.setStrap(who,address,name);if(a.rideService!=null)a.rideService.heartSettingsChanged();s.dialog.dismiss();a.notice("Paired "+name+" with "+riderName(who));}));
            }
            public void finished(String problem){MainActivity.setText(words,problem!=null?problem:list.getChildCount()>1?"Tap yours":"No strap found");state.getChildAt(0).setVisibility(View.GONE);}
        });
        s.dialog.setOnDismissListener(d->{if(stop[0]!=null)stop[0].run();});
        s.action("Cancel",Style.SECONDARY,null,true).show();
    }
}
