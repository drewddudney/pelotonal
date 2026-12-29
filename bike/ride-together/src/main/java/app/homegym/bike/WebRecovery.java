package app.homegym.bike;

import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.util.function.Supplier;
import org.mozilla.geckoview.GeckoSession;
import org.mozilla.geckoview.WebRequestError;
import static app.homegym.bike.Ui.*;

/**
 * Recovery for a top-level page in a GeckoSession: a thin progress line while it loads, and Ride Together's own page instead
 * (Try Again, Start Page, Account &amp; Reset) when it can't be reached, its certificate can't be verified, the service
 * answers with an error, or it takes over 30 s. Failed ads, images and media segments never replace a working player: only
 * the top-level document counts.
 *
 * The screen calls in from its own delegates: {@link #begin} for each navigation it starts (and every top-level https load
 * request), {@link #started}/{@link #stopped} from its ProgressDelegate, {@link #error} from its NavigationDelegate's
 * onLoadError, and {@link #http} when the page reports an HTTP error status.
 */
final class WebRecovery {
    private final GeckoSession session;
    private final FrameLayout parent,overlay;
    private final ProgressBar progress;
    private final Ui u;
    private final Supplier<String> name;
    private final Runnable home,repair;
    private final Handler main=new Handler(Looper.getMainLooper());
    private String page;
    private boolean failed,closed,timedOut;
    private final Runnable timeout=()->{timedOut=true;fail("If this keeps happening, check the bike’s Wi-Fi.");};
    WebRecovery(GeckoSession session,FrameLayout parent,Ui u,int topDp,Supplier<String> name,Runnable home,Runnable repair){
        this.session=session;this.parent=parent;this.u=u;this.name=name;this.home=home;this.repair=repair;
        progress=new ProgressBar(u.context,null,android.R.attr.progressBarStyleHorizontal);progress.setIndeterminate(true);progress.setIndeterminateTintList(android.content.res.ColorStateList.valueOf(SECONDARY));progress.setVisibility(View.GONE);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,u.dp(2),Gravity.TOP);p.topMargin=u.dp(topDp);parent.addView(progress,p);
        overlay=new FrameLayout(u.context);overlay.setBackgroundColor(BG);overlay.setVisibility(View.GONE);
        FrameLayout.LayoutParams o=new FrameLayout.LayoutParams(-1,-1);o.topMargin=u.dp(topDp);parent.addView(overlay,o);
    }
    /** Keeps the error page clear of a bar along the bottom (Watch mode's ride deck). 0 is the video box: its own line says what's wrong, and nothing in it can be tapped. */
    void bottom(int px){
        FrameLayout.LayoutParams o=(FrameLayout.LayoutParams)overlay.getLayoutParams();
        if(o.bottomMargin!=px){o.bottomMargin=px;overlay.setLayoutParams(o);}
        words();
    }
    private void words(){
        int seen=((FrameLayout.LayoutParams)overlay.getLayoutParams()).bottomMargin==0?View.GONE:View.VISIBLE;
        if(overlay.getChildCount()>0)overlay.getChildAt(0).setVisibility(seen);
    }
    /** Explicit navigation/retry (and each top-level load request) begins a new attempt, even when its URL is unchanged. */
    void begin(String url){reset(url);}
    /** ProgressDelegate.onPageStart. */
    void started(String url){
        if(closed)return;
        // The engine's own error page for a failure already shown (it may start under the failed address): keep the card.
        if(failed && !timedOut && (same(url) || (url!=null && (url.startsWith("about:neterror") || url.startsWith("about:certerror")))))return;
        reset(url);
    }
    private void reset(String url){
        if(closed)return;page=address(url);failed=false;timedOut=false;overlay.setVisibility(View.GONE);main.removeCallbacks(timeout);
        if(url==null || url.startsWith("about:") || url.startsWith("file:") || url.startsWith("data:") || url.startsWith("resource:")){progress.setVisibility(View.GONE);return;}
        progress.setVisibility(View.VISIBLE);main.postDelayed(timeout,30000);
    }
    /** ProgressDelegate.onPageStop: the page finished (or stopped). A failure keeps its recovery card. */
    void stopped(boolean success){
        if(closed)return;main.removeCallbacks(timeout);progress.setVisibility(View.GONE);
        if(timedOut){timedOut=false;failed=false;}
        if(!failed)overlay.setVisibility(View.GONE);
    }
    /** NavigationDelegate.onLoadError: the top-level page couldn't load. Certificate errors are never bypassed, sign-in pages included. */
    void error(String url,WebRequestError error){
        if(closed || error==null)return;
        if(url!=null)page=address(url);
        timedOut=false;
        if(error.category==WebRequestError.ERROR_CATEGORY_SECURITY || error.code==WebRequestError.ERROR_BAD_HSTS_CERT)
            fail("The connection couldn’t be verified as secure.\nCheck the bike’s date and Wi-Fi, then try again.");
        else if(error.code==WebRequestError.ERROR_UNKNOWN_HOST || error.code==WebRequestError.ERROR_CONNECTION_REFUSED || error.code==WebRequestError.ERROR_NET_TIMEOUT
            || error.code==WebRequestError.ERROR_OFFLINE || error.code==WebRequestError.ERROR_NET_RESET || error.code==WebRequestError.ERROR_NET_INTERRUPT)
            fail("Check the bike’s Wi-Fi, then try again.\nYour ride and your sign-in are safe.");
        else fail("If this keeps happening, try Account & Reset.");
    }
    /** The top-level page answered with an HTTP error (the screen reads the status from the page once it stops). */
    void http(String url,int status){
        if(closed || status<400 || (page!=null && url!=null && !same(url)))return;
        timedOut=false;
        fail("The service returned an error ("+status+"). Try again in a moment.");
    }
    /** Its page stands over the show now. */
    boolean showing(){return overlay.getVisibility()==View.VISIBLE;}
    private boolean same(String url){return page!=null && page.equals(address(url));}
    private static String address(String url){return url==null?null:Uri.parse(url).buildUpon().fragment(null).build().toString();}
    private void fail(String message){
        if(closed)return;failed=true;main.removeCallbacks(timeout);progress.setVisibility(View.GONE);overlay.removeAllViews();
        String retryUrl=page;
        LinearLayout words=(LinearLayout)Studio.empty(u,name.get()+(timedOut?" is taking a while":" couldn’t load"),message,"Try Again",()->{
            if(retryUrl==null){home.run();return;}session.stop();begin(retryUrl);session.loadUri(retryUrl);
        });
        TextView retry=(TextView)words.getChildAt(words.getChildCount()-1);retry.setMinHeight(u.m(96));retry.setMinimumHeight(u.m(96));retry.setMinWidth(u.m(260));retry.setGravity(Gravity.CENTER);
        LinearLayout others=u.row();others.addView(other("Start Page",home));others.addView(u.space(16));others.addView(other("Account & Reset",repair));
        if(timedOut){others.addView(u.space(16));others.addView(other("Continue Waiting",()->overlay.setVisibility(View.GONE)));}
        words.addView(u.space(28));words.addView(others,Ui.wrap());
        overlay.addView(words,new FrameLayout.LayoutParams(-1,-1));words();
        overlay.setVisibility(View.VISIBLE);
    }
    private TextView other(String label,Runnable run){TextView b=u.button(label,0,Style.SECONDARY,run);b.setMinHeight(u.m(84));b.setMinimumHeight(u.m(84));return b;}
    void destroy(){closed=true;main.removeCallbacksAndMessages(null);parent.removeView(progress);parent.removeView(overlay);}
}
