package app.homegym.bike;

import java.io.IOException;
import java.net.*;
import java.security.*;
import java.security.cert.*;
import java.util.Locale;
import java.util.concurrent.atomic.AtomicReference;
import javax.net.ssl.*;

/**
 * A server of a home can make its own certificate, for which nobody vouches. Then the riders do: the bike shows the certificate's check
 * number, the same one stands beside the code in My Gym, and from then on the bike accepts exactly this certificate at this address.
 * Nothing is ever sent to somebody who isn't trusted yet: the connection that looks at a certificate ends before a word is said.
 */
final class HomeTrust {
    private HomeTrust() {}

    /** The certificate's SHA-256, which is what the bike keeps. */
    static String print(byte[] der) { return RideHex.prefix(sha256(der), 32); }

    /** The first 40 bits of the same as a number of 13 digits: "01234 5678 9012". */
    static String check(byte[] der) { return check(print(der)); }
    static String check(String print) {
        String digits = String.format(Locale.ROOT, "%013d", Long.parseLong(print.substring(0, 10), 16));
        return digits.substring(0, 5) + " " + digits.substring(5, 9) + " " + digits.substring(9);
    }

    /** Accepts one certificate only, whoever signed it and whatever name or date is in it. */
    static SSLSocketFactory only(String print) throws IOException {
        return factory(leaf -> { if (!print(leaf.getEncoded()).equals(print)) throw new CertificateException("Another certificate"); });
    }

    /** The SHA-256 of the certificate that is shown at {@code base}, or null when nobody shows one. */
    static String seen(String base, int timeout) throws IOException {
        AtomicReference<String> found = new AtomicReference<>();
        SSLSocketFactory look = factory(leaf -> { found.set(print(leaf.getEncoded())); throw new CertificateException("Only looked"); });
        URL at = new URL(base);
        try (Socket plain = new Socket()) {
            plain.connect(new InetSocketAddress(at.getHost(), at.getPort() == -1 ? 443 : at.getPort()), timeout);
            plain.setSoTimeout(timeout);
            try (SSLSocket s = (SSLSocket)look.createSocket(plain, at.getHost(), at.getPort(), true)) { s.startHandshake(); }
        } catch (IOException ended) { if (found.get() == null) throw ended; }
        return found.get();
    }

    private interface Judge { void look(X509Certificate leaf) throws CertificateException; }

    private static SSLSocketFactory factory(Judge judge) throws IOException {
        TrustManager[] one = {new X509TrustManager() {
            @Override public void checkClientTrusted(X509Certificate[] chain, String type) throws CertificateException { throw new CertificateException("Not a server"); }
            @Override public void checkServerTrusted(X509Certificate[] chain, String type) throws CertificateException {
                if (chain == null || chain.length == 0) throw new CertificateException("No certificate");
                judge.look(chain[0]);
            }
            @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
        }};
        try {
            SSLContext tls = SSLContext.getInstance("TLS");
            tls.init(null, one, null);
            return tls.getSocketFactory();
        } catch (GeneralSecurityException never) { throw new IOException(never); }
    }

    private static byte[] sha256(byte[] of) {
        try { return MessageDigest.getInstance("SHA-256").digest(of); }
        catch (NoSuchAlgorithmException never) { throw new IllegalStateException(never); }
    }
}
