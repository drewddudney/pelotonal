package app.homegym.bike;

import java.io.*;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.*;
import javax.net.ssl.HttpsURLConnection;

/**
 * The few questions this bike asks the home's own server. HTTPS only, to that one address, with a certificate the bike trusts or the
 * one its riders accepted (HomeTrust). No redirects, and no token, code or answer in an error.
 */
final class HomeClient {
    /** What this app is at home. A code made for a rower isn't for a bike. */
    static final String KIND = "peloton-bike";
    private static final int LARGEST = 1_000_000;
    /** An answer that isn't whole after this is none, however steadily it drips: the bike has only one line to the server. */
    private static final long LONGEST = 30_000_000_000L;

    /** The server answered, but not with what was asked for. */
    static final class Refused extends IOException {
        final int status;
        Refused(int status) { super("The home’s server answered " + status); this.status = status; }
    }

    static final class Look {
        final String answer, etag;
        Look(String answer, String etag) { this.answer = answer; this.etag = etag; }
    }

    private final String base, app, token, print;

    /** An address as it is kept: "https://gym.example.org" or "https://10.0.0.20:8443". Throws for anything else. */
    static String address(String raw) {
        String typed = raw.trim();
        URI uri = URI.create(typed.contains("://") ? typed : "https://" + typed);
        String path = uri.getRawPath();
        if (!"https".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null || uri.getUserInfo() != null ||
                uri.getRawQuery() != null || uri.getFragment() != null || uri.getPort() == 0 || uri.getPort() > 65535 ||
                uri.getRawAuthority().endsWith(":") || path == null ||
                !path.matches("(?:/[a-zA-Z0-9_~-][a-zA-Z0-9._~-]*)*/?"))
            throw new IllegalArgumentException("Enter an address like https://gym.example.org");
        return "https://" + uri.getHost().toLowerCase(Locale.ROOT) +
                (uri.getPort() == -1 || uri.getPort() == 443 ? "" : ":" + uri.getPort()) + path.replaceFirst("/$", "");
    }

    /**
     * @param token null: only {@link #knock} and {@link #pair}
     * @param print the SHA-256 of the only certificate that counts there, or "" for what the bike trusts anyway
     */
    HomeClient(String base, String app, String token, String print) {
        this.base = address(base);
        this.app = app;
        this.token = token;
        this.print = print;
        if (token != null && !token.matches("hgc_[A-Za-z0-9_-]{43}")) throw new IllegalArgumentException("Not a token");
    }

    /** Whether the server is there and can be trusted: it asks for a token, which is the right answer to somebody without one. */
    void knock() throws IOException {
        try { request("GET", "/v1/machine", null, null); }
        catch (Refused known) { if (known.status != 401) throw known; }
    }

    /** A code of eight digits for a token, together with the first answer. */
    Map<?, ?> pair(String code) throws IOException {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("code", code);
        body.put("kind", KIND);
        body.put("app", app);
        return json(request("POST", "/v1/machine/pair", body, null).answer);
    }

    /** All that a machine shows, or null when it's still what {@code etag} names. */
    Look look(String etag) throws IOException { return request("GET", "/v1/machine", null, etag); }

    /** Rides, deletions, goals and funds, all of them or none. */
    void put(Map<String, Object> changes) throws IOException {
        Map<?, ?> reply = json(request("PUT", "/v1/machine/sessions", changes, null).answer);
        if (!HomeOutbox.confirmed(changes, reply)) throw new IOException("Unconfirmed upload");
    }

    /** What the home learned about rides after {@code after}, in that order. */
    Map<?, ?> feed(long after) throws IOException {
        return json(request("GET", "/v1/machine/sessions?after=" + after + "&limit=" + HomeFeed.PAGE, null, null).answer);
    }

    /** A ride's chart as the bike that recorded it packed it, or null when there is none. */
    byte[] chart(String ride) throws IOException {
        try { return Base64.getDecoder().decode(String.valueOf(json(request("GET", "/v1/machine/trace/" + ride, null, null).answer).get("trace"))); }
        catch (Refused none) { if (none.status == 404) return null; throw none; }
        catch (IllegalArgumentException odd) { return null; }
    }
    void chart(String ride, byte[] packed) throws IOException {
        request("PUT", "/v1/machine/trace/" + ride, Collections.singletonMap("trace", Base64.getEncoder().encodeToString(packed)), null);
    }

    Map<?, ?> photo(String person) throws IOException { return json(request("GET", "/v1/machine/photo/" + person, null, null).answer); }

    /** {@code jpeg} null: the picture was taken away. The time the server has for it now, which is never ahead of its own clock. */
    long photo(String person, byte[] jpeg, long updatedAt) throws IOException {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("updatedAt", updatedAt);
        body.put("jpeg", jpeg == null ? null : Base64.getEncoder().encodeToString(jpeg));
        Object kept = json(request("PUT", "/v1/machine/photo/" + person, body, null).answer).get("photo");
        Long at = kept instanceof Map ? Json.whole(((Map<?, ?>)kept).get("updatedAt")) : null;
        if (at == null) throw new IOException("Unconfirmed picture");
        return at;
    }

    private static Map<?, ?> json(String answer) throws IOException {
        try { return HomeAnswer.map(Json.parse(answer)); }
        catch (IllegalArgumentException odd) { throw new IOException("Not an answer of the home’s server"); }
    }

    private Look request(String method, String path, Map<String, Object> body, String etag) throws IOException {
        HttpsURLConnection c = (HttpsURLConnection)new URL(base + path).openConnection();
        if (!print.isEmpty()) {
            c.setSSLSocketFactory(HomeTrust.only(print));
            c.setHostnameVerifier((name, session) -> true); // it's exactly the certificate the riders compared
        }
        try {
            c.setInstanceFollowRedirects(false);
            c.setUseCaches(false);
            c.setRequestMethod(method);
            c.setConnectTimeout(7000);
            c.setReadTimeout(15000);
            c.setRequestProperty("Accept", "application/json");
            c.setRequestProperty("X-HomeGym-App", app);
            if (token != null) c.setRequestProperty("Authorization", "Bearer " + token);
            if (etag != null && !etag.isEmpty()) c.setRequestProperty("If-None-Match", etag);
            if (body != null) {
                byte[] payload = Json.stringify(body).getBytes(StandardCharsets.UTF_8);
                c.setRequestProperty("Content-Type", "application/json");
                c.setDoOutput(true);
                c.setFixedLengthStreamingMode(payload.length);
                try (OutputStream out = c.getOutputStream()) { out.write(payload); }
            }
            int status = c.getResponseCode();
            if (status == 304 && etag != null) return null;
            if (status != 200 && status != 201) throw new Refused(status);
            ByteArrayOutputStream json = new ByteArrayOutputStream();
            long since = System.nanoTime();
            try (InputStream in = c.getInputStream()) {
                byte[] buf = new byte[8192];
                for (int n; (n = in.read(buf)) != -1;) {
                    if (json.size() + n > LARGEST) throw new IOException("Too much of an answer");
                    if (System.nanoTime() - since > LONGEST) throw new IOException("Too slow an answer");
                    json.write(buf, 0, n);
                }
            }
            return new Look(json.toString("UTF-8"), c.getHeaderField("ETag"));
        } finally {
            c.disconnect();
        }
    }
}
