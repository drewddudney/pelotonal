package app.homegym.bike;

import java.util.Arrays;
import java.util.Locale;

/**
 * Address rules without Android, shared by the web screens' allow-lists (Watch, Music), the updates listener (UpdateLink) and
 * the phone controller (RideKartHost): the host a browser would open for a URL, https, site ownership, the home network
 * (RFC 1918, the Wi-Fi's own subnet), hex, and a small rate limit.
 */
final class NetRules {
    private NetRules(){}

    // ---------------------------------------------------------------- web addresses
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
    /** The host is one of {@code sites} or a subdomain of one. */
    static boolean owns(String host,String[] sites){
        if(host==null || host.isEmpty())return false;
        for(String d:sites)if(host.equals(d) || host.endsWith("."+d))return true;
        return false;
    }
    /**
     * Sites that never open in the bike's web screens ({@link Extras#closedSites}: none, unless a build has some). Fails closed: an
     * http(s) address with no readable host counts as one of them. A trailing dot is dropped here, so "example.org." is caught too.
     */
    static boolean closed(String url){
        String authority=authority(url);if(authority==null)return false;
        String h=hostOf(authority);if(h.endsWith("."))h=h.substring(0,h.length()-1);
        return h.isEmpty() || owns(h,BuildFlags.EXTRAS.closedSites());
    }
    static boolean https(String url){return url!=null && url.regionMatches(true,0,"https://",0,8);}

    // ---------------------------------------------------------------- who may knock: the home network
    /** IPv4 private ranges (RFC 1918): 10/8, 172.16/12, 192.168/16. Loopback (127/8, ::1) only where allowed (QA's adb forward). IPv4-mapped IPv6 counts as IPv4. */
    static boolean privateSource(byte[] address,boolean loopbackOk){
        if(address!=null && address.length==16 && address[15]==1){boolean v6loop=true;for(int i=0;i<15;i++)if(address[i]!=0)v6loop=false;if(v6loop)return loopbackOk;} // ::1
        byte[] a=v4(address);if(a==null)return false;
        int b0=a[0]&255,b1=a[1]&255;
        if(b0==127)return loopbackOk;
        return b0==10 || (b0==172 && b1>=16 && b1<=31) || (b0==192 && b1==168);
    }
    /** Same IPv4 subnet as the bike's Wi-Fi address (prefix bits); true when the bike's own subnet isn't known. */
    static boolean sameSubnet(byte[] address,byte[] wifi,int prefix){
        byte[] a=v4(address),w=v4(wifi);if(w==null || prefix<=0 || prefix>32)return true;if(a==null)return false;
        int x=toInt(a),y=toInt(w),mask=prefix==32?-1:~((1<<(32-prefix))-1);
        return (x&mask)==(y&mask);
    }
    private static byte[] v4(byte[] a){
        if(a==null)return null;if(a.length==4)return a;
        if(a.length!=16)return null;
        for(int i=0;i<10;i++)if(a[i]!=0)return null;
        if((a[10]&255)!=255 || (a[11]&255)!=255)return null;
        return Arrays.copyOfRange(a,12,16);
    }
    private static int toInt(byte[] a){return ((a[0]&255)<<24)|((a[1]&255)<<16)|((a[2]&255)<<8)|(a[3]&255);}
    static String dotted(byte[] a){byte[] v=v4(a);return v==null?"":(v[0]&255)+"."+(v[1]&255)+"."+(v[2]&255)+"."+(v[3]&255);}

    static String hex(byte[] bytes){StringBuilder b=new StringBuilder(bytes.length*2);for(byte x:bytes)b.append(String.format(Locale.US,"%02x",x&255));return b.toString();}

    // ---------------------------------------------------------------- about one a second
    /** A small bucket: {@code capacity} at once, then one every {@code everyMs}. Not thread-safe; callers guard it. */
    static final class RateLimit {
        private final int capacity;private final long everyMs;private double tokens;private long last=Long.MIN_VALUE;
        RateLimit(int capacity,long everyMs){this.capacity=capacity;this.everyMs=everyMs;tokens=capacity;}
        boolean allow(long nowMs){
            if(last!=Long.MIN_VALUE && nowMs>last)tokens=Math.min(capacity,tokens+(nowMs-last)/(double)everyMs);
            if(last==Long.MIN_VALUE || nowMs>last)last=nowMs;
            if(tokens<1)return false;
            tokens-=1;return true;
        }
    }
}
