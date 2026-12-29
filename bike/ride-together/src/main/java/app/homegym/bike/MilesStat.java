package app.homegym.bike;

import android.widget.TextView;
import static app.homegym.bike.Ui.*;

/**
 * This ride's miles as every ride screen shows them: the odometer, and under it a bar in the
 * rider's colour filling toward the next whole mile. Riding across a whole mile is marked once, briefly: the figure and the bar
 * turn gold, a highlight runs along the bar, and the label (where there is one) reads "Mile 7" for a moment. No sound.
 */
final class MilesStat {
    private static final long LABEL_MS=1950;
    final OdometerView figure;final StatMeter meter;
    private final TextView label;
    private final String name;
    private long last=-1;private String rider;
    private final Runnable restore;

    /** @param label the cell's label to borrow for "Mile 7", or null. */
    MilesStat(OdometerView figure,StatMeter meter,TextView label){
        this.figure=figure;this.meter=meter;this.label=label;name=label==null?"":label.getText().toString();
        restore=()->{if(label!=null){label.setText(name);label.setTextColor(TERTIARY);}};
    }
    /** The ride's distance, for {@code rider}. */
    void set(double meters,String rider){
        long now=RideStats.hundredths(meters);boolean same=rider==null?this.rider==null:rider.equals(this.rider);
        // A telemetry packet needn't change the visible hundredths. Keep the current roll
        // and celebration running; a different rider still needs their own gauge colour.
        if(same && now==last)return;
        int mile=same?RideStats.mileCrossed(last,now):0;
        last=now;this.rider=rider;
        figure.color(TEXT);figure.set(RideStats.milesText(now));meter.fill(RideStats.mileFraction(now),riderColor(rider));
        if(mile>0)celebrate(mile);
    }
    /** The ride itself: nothing measured yet is "—", not 0.00. */
    void set(RideEngine ride,String rider){if(ride.measuredMs>0)set(ride.distanceMeters,rider);else none();}
    /** No ride to show, or one without a reading: "—" and an empty bar. */
    void none(){last=-1;figure.color(IDLE);figure.set("—");meter.fill(-1,TEXT);}
    private void celebrate(int mile){
        figure.celebrate();meter.celebrate();
        if(label!=null){label.removeCallbacks(restore);label.setText("Mile "+mile);label.setTextColor(GOLD);label.postDelayed(restore,LABEL_MS);}
    }
}
