package app.homegym.bike;

import android.content.Context;
import android.net.Uri;
import android.util.Log;
import java.util.Locale;

/**
 * Sign-in pages in the app's WebViews (Music), and the household's hidden "Web diagnostics" switch.
 *
 * A "Desktop site" WebView sends a desktop Linux user agent while the same WebView still reports itself as Android WebView
 * (navigator.userAgentData and the Sec-CH-UA headers can't be changed without androidx). Sign-in risk checks (reCAPTCHA
 * Enterprise, Arkose, Turnstile) can silently refuse such a mixed fingerprint, so sign-in hosts get the WebView's own, unmodified
 * user agent; the service's own site gets the desktop one back as it loads.
 *
 * Web diagnostics (off by default; long-press the version line at the bottom of the Control Center) turns on Chrome DevTools for
 * the app's WebViews, reachable only over the adb connection already authorised to the home's Mac
 * (tools/web-diag/watch-signin.py). It's kept in the household preferences and applies at once and on every start.
 */
final class WebCompat {
    private WebCompat(){}
    private static final String TAG="WebCompat";
    static final String DIAG_KEY="web-diagnostics";

    /** Hosts (and their subdomains) whose pages are a sign-in. */
    private static final String[] AUTH_HOSTS={
        "accounts.google.com",
    };
    /** Whether a top-level page at this address is a sign-in page (https only). */
    static boolean authPage(Uri u){
        if(u==null || !"https".equals(u.getScheme()) || u.getHost()==null)return false;
        String h=u.getHost().toLowerCase(Locale.ROOT);
        for(String a:AUTH_HOSTS)if(h.equals(a) || h.endsWith("."+a))return true;
        return false;
    }
    static boolean authPage(String url){return url!=null && authPage(Uri.parse(url));}

    /** Web diagnostics: whether it's on (household preferences). */
    static boolean diagnostics(Context c){return c.getSharedPreferences("household",Context.MODE_PRIVATE).getBoolean(DIAG_KEY,false);}
    /** force: set it either way (the switch was just flipped); otherwise only when on, so WebView isn't loaded early for nothing. */
    private static void applyDiagnostics(Context c,boolean force){
        boolean on=BuildFlags.QA || diagnostics(c);
        if(!on && !force)return;
        GeckoHost.remoteDebugging(on); // Ride Together's own engine (GeckoView); it reads the switch when it starts
        if(on && !BuildFlags.QA)Log.i(TAG,"Web diagnostics on: Firefox remote debugging reachable over adb");
    }
    /** Turns Web diagnostics on or off; returns the new state. */
    static boolean toggleDiagnostics(Context c){
        boolean on=!diagnostics(c);
        c.getSharedPreferences("household",Context.MODE_PRIVATE).edit().putBoolean(DIAG_KEY,on).apply();
        applyDiagnostics(c,true);return on;
    }
}
