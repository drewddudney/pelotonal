package app.homegym.bike;

import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.view.Gravity;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import org.mozilla.geckoview.GeckoSession;
import org.mozilla.geckoview.GeckoView;
import static app.homegym.bike.Ui.*;

/**
 * QA only (reached from Apps in QA builds): Ride Together's own browser engine on a few real sites, with the page bridge's
 * media.state shown live, to check GeckoView, the ridebridge extension and media playback on a device.
 */
public final class GeckoCheckActivity extends Activity {
    private static final String[][] SITES={{"YouTube","https://m.youtube.com/watch?v=aqz-KE-bpKQ"},{"YouTube Music","https://music.youtube.com/"},{"DRM test","https://reference.dashif.org/dash.js/latest/samples/drm/widevine.html"},{"Disney+","https://www.disneyplus.com/"}};
    private GeckoSession session;private PageBridge bridge;private TextView status;
    private final Handler ui=new Handler();
    @Override protected void onCreate(Bundle state){
        super.onCreate(state);
        if(!BuildFlags.QA || GeckoHost.refuse(this)){finish();return;}
        Ui u=new Ui(this);
        FrameLayout root=new FrameLayout(this);root.setBackgroundColor(BG);
        GeckoView view=new GeckoView(this);
        int site=getIntent().getIntExtra("site",0);boolean desktop=site>=2;
        session=GeckoHost.session(this,u,GeckoHost.WEB,desktop);
        bridge=new PageBridge(session);
        view.setSession(session);
        FrameLayout.LayoutParams vp=new FrameLayout.LayoutParams(-1,-1);vp.bottomMargin=u.dp(72);root.addView(view,vp);
        LinearLayout bar=u.row();bar.setPadding(u.dp(16),0,u.dp(16),0);bar.setBackgroundColor(SURFACE);
        for(int i=0;i<SITES.length;i++){final int n=i;bar.addView(u.quietLink(SITES[i][0],()->{getIntent().putExtra("site",n);recreate();}));}
        status=u.text("starting…",14,TERTIARY,REGULAR);bar.addView(u.fill());bar.addView(status);
        root.addView(bar,new FrameLayout.LayoutParams(-1,u.dp(72),Gravity.BOTTOM));
        setContentView(root);
        session.loadUri(SITES[site][1]);
        ui.post(poll);
    }
    private final Runnable poll=new Runnable(){public void run(){
        if(bridge==null)return;
        bridge.call("media.state",null,state->bridge.call("page.info",null,info->{
            status.setText((bridge.connected()?"bridge ✓  ":"bridge …  ")+(state==null?"no media":state.toString())+"  "+(info==null?"":String.valueOf(info)).replaceAll("\\s+"," "));
        }));
        ui.postDelayed(this,2000);
    }};
    @Override protected void onDestroy(){ui.removeCallbacksAndMessages(null);if(bridge!=null)bridge.close();if(session!=null)session.close();super.onDestroy();}
}
