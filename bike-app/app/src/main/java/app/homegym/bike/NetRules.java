package app.homegym.bike;

import java.util.Locale;

/** The host a browser would open for a URL, without Android, so it can be tested. */
final class NetRules {
    private NetRules(){}

    /**
     * The lowercase host a browser would open for an absolute URL, "" when there's none or it has user info (never followed).
     * It follows the browser's own URL rules, so a spelling can't point this check at one host and the page at another:
     * tabs and newlines are dropped, a backslash ends the host like a slash, http(s) may skip its slashes ("https:host"),
     * %-escapes in the host are decoded, and the port is dropped. A trailing dot is kept ("example.com." is its own host to a
     * browser), so it never matches an allow-list.
     */
    static String host(String url){
        String authority=authority(url);
        return authority==null || authority.contains("@")?"":hostOf(authority);
    }
    /** The authority part (user info, host, port) as a browser splits it, or null when the URL has none. */
    private static String authority(String url){
        if(url==null)return null;
        StringBuilder b=new StringBuilder(url.length());
        for(int i=0;i<url.length();i++){char c=url.charAt(i);if(c!='\t' && c!='\n' && c!='\r')b.append(c);}
        String u=b.toString().trim();
        int colon=u.indexOf(':');if(colon<1)return null;
        for(int i=0;i<colon;i++){char c=u.charAt(i);if(!(Character.isLetterOrDigit(c) && c<128 || c=='+' || c=='-' || c=='.'))return null;}
        String scheme=u.substring(0,colon).toLowerCase(Locale.ROOT);
        int start=colon+1;
        if(scheme.equals("http") || scheme.equals("https")){while(start<u.length() && (u.charAt(start)=='/' || u.charAt(start)=='\\'))start++;}
        else if(u.startsWith("//",start))start+=2;
        else return null;
        int end=u.length();
        for(int i=start;i<u.length();i++){char c=u.charAt(i);if(c=='/'||c=='\\'||c=='?'||c=='#'){end=i;break;}}
        return u.substring(start,end);
    }
    /** The host inside an authority: after any user info, without the port, %-escapes decoded; "" if malformed. */
    private static String hostOf(String authority){
        String h=authority.substring(authority.lastIndexOf('@')+1);
        int colon=h.lastIndexOf(':');if(colon>=0 && h.indexOf(']')<colon)h=h.substring(0,colon);
        StringBuilder b=new StringBuilder(h.length());
        for(int i=0;i<h.length();i++){
            char c=h.charAt(i);
            if(c=='%'){
                if(i+2>=h.length())return "";
                int hi=hexDigit(h.charAt(i+1)),lo=hexDigit(h.charAt(i+2));
                if(hi<0 || lo<0)return "";
                c=(char)(hi*16+lo);i+=2;
            }
            if(c<=' ' || c>=127)return "";
            b.append(c);
        }
        return b.toString().toLowerCase(Locale.ROOT);
    }
    /** 0-15 for an ASCII hex digit, else -1 (never another script's digits). */
    private static int hexDigit(char c){return c>='0' && c<='9'?c-'0':c>='a' && c<='f'?c-'a'+10:c>='A' && c<='F'?c-'A'+10:-1;}
}
