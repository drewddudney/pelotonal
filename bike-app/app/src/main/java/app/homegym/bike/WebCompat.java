package app.homegym.bike;

import android.net.Uri;
import java.util.Locale;

/** Which web pages are sign-ins: they must never be remembered, resized or played with. */
final class WebCompat {
    private WebCompat(){}
    /** Whether a top-level page at this address is Google's sign-in (https only). */
    static boolean authPage(String url){
        if(url==null)return false;
        Uri u=Uri.parse(url);
        if(!"https".equals(u.getScheme()) || u.getHost()==null)return false;
        String h=u.getHost().toLowerCase(Locale.ROOT);
        return h.equals("accounts.google.com") || h.endsWith(".accounts.google.com");
    }
}
