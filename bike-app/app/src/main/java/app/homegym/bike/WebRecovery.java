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
 * Recovery for a top-level page in a GeckoSession: a thin progress line while it loads, and the app's own error card
 * (Retry, the service's home, Account &amp; reset) when it can't be reached, its certificate can't be verified, the service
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
    private final Runnable timeout=()->{timedOut=true;fail("This page is taking longer than usual. You can wait, retry, or open the service’s home page.");};
    WebRecovery(GeckoSession session,FrameLayout parent,Ui u,int topDp,Supplier<String> name,Runnable home,Runnable repair){
        this.session=session;this.parent=parent;this.u=u;this.name=name;this.home=home;this.repair=repair;
        progress=new ProgressBar(u.context,null,android.R.attr.progressBarStyleHorizontal);progress.setIndeterminate(true);progress.setVisibility(View.GONE);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(-1,u.dp(2),Gravity.TOP);p.topMargin=u.dp(topDp);parent.addView(progress,p);
        overlay=new FrameLayout(u.context);overlay.setBackgroundColor(BG);overlay.setVisibility(View.GONE);
        FrameLayout.LayoutParams o=new FrameLayout.LayoutParams(-1,-1);o.topMargin=u.dp(topDp);parent.addView(overlay,o);
    }
    /** Keeps the error page clear of a bar along the bottom (Watch mode's ride deck); 0 runs it to the bottom (the video box). */
    void bottom(int px){
        FrameLayout.LayoutParams o=(FrameLayout.LayoutParams)overlay.getLayoutParams();
        if(o.bottomMargin!=px){o.bottomMargin=px;overlay.setLayoutParams(o);}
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
            fail("A secure connection to the service couldn’t be verified. Check the bike’s date and Wi-Fi, then retry.");
        else if(error.code==WebRequestError.ERROR_UNKNOWN_HOST || error.code==WebRequestError.ERROR_CONNECTION_REFUSED || error.code==WebRequestError.ERROR_NET_TIMEOUT
            || error.code==WebRequestError.ERROR_OFFLINE || error.code==WebRequestError.ERROR_NET_RESET || error.code==WebRequestError.ERROR_NET_INTERRUPT)
            fail("The service couldn’t be reached. Check the bike’s Wi-Fi, then retry. Your sign-in and ride are still saved.");
        else fail("The page couldn’t load. Retry first. If this service keeps failing, its account menu has a reset option.");
    }
    /** The top-level page answered with an HTTP error (the screen reads the status from the page once it stops). */
    void http(String url,int status){
        if(closed || status<400 || (page!=null && url!=null && !same(url)))return;
        timedOut=false;
        fail("The service returned an error ("+status+"). Retry in a moment, or open its home page.");
    }
    boolean failed(){return failed;}
    private boolean same(String url){return page!=null && page.equals(address(url));}
    private static String address(String url){return url==null?null:Uri.parse(url).buildUpon().fragment(null).build().toString();}
    private void fail(String message){
        if(closed)return;failed=true;main.removeCallbacks(timeout);progress.setVisibility(View.GONE);overlay.removeAllViews();
        LinearLayout words=u.column();words.setPadding(u.dp(28),u.dp(20),u.dp(28),u.dp(20));
        words.addView(u.title(name.get()+" couldn’t load"));words.addView(u.space(14));words.addView(u.caption(message));words.addView(u.space(24));
        String retryUrl=page;
        LinearLayout buttons=u.row();buttons.addView(u.button("Retry",0,Style.PRIMARY,()->{
            if(retryUrl==null){home.run();return;}session.stop();begin(retryUrl);session.loadUri(retryUrl);
        }));buttons.addView(u.space(20));
        buttons.addView(u.button("Service home",0,Style.GHOST,home));buttons.addView(u.space(20));buttons.addView(u.button("Account & reset",0,Style.GHOST,repair));words.addView(buttons);
        if(timedOut){words.addView(u.space(14));words.addView(u.quietLink("Continue waiting",()->overlay.setVisibility(View.GONE)));}
        ScrollView scroll=new ScrollView(u.context);scroll.addView(words);scroll.setFillViewport(false);
        FrameLayout.LayoutParams p=new FrameLayout.LayoutParams(Math.min(u.dp(740),u.context.getResources().getDisplayMetrics().widthPixels),-2,Gravity.CENTER);overlay.addView(scroll,p);
        overlay.setVisibility(View.VISIBLE);
    }
    void destroy(){closed=true;main.removeCallbacksAndMessages(null);parent.removeView(progress);parent.removeView(overlay);}
}
