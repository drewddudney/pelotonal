package app.homegym.bike;

import java.io.*;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.*;

/** Only HTTPS, and only to the home server the user typed. No credentials in URLs, redirects, logs or error texts. */
final class GymClient {
    final String base;
    private final String token;

    static final class Rejected extends IOException {
        final int status;
        Rejected(int status) { super("The home server returned " + status); this.status = status; }
    }

    static String address(String raw) { return address(raw, BuildConfig.DEBUG); }

    /** @param test a debug build may also talk to a server on this very machine without HTTPS. */
    static String address(String raw, boolean test) {
        URI uri = URI.create(raw.trim());
        boolean local = test && "http".equals(uri.getScheme()) && "127.0.0.1".equals(uri.getHost());
        String path = uri.getRawPath();
        if (!local && !"https".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null || uri.getUserInfo() != null ||
                uri.getRawQuery() != null || uri.getFragment() != null || uri.getPort() == 0 || uri.getPort() > 65535 ||
                uri.getRawAuthority().endsWith(":") || path == null ||
                !path.matches("(?:/[a-zA-Z0-9_~-][a-zA-Z0-9._~-]*)*/?"))
            throw new IllegalArgumentException("Enter the server’s HTTPS address");
        return (local ? "http://" : "https://") + uri.getHost().toLowerCase(Locale.ROOT) +
                (uri.getPort() == -1 || uri.getPort() == 443 ? "" : ":" + uri.getPort()) + path.replaceFirst("/$", "");
    }

    GymClient(String base, String token) {
        this.base = address(base);
        if (token != null && !token.matches("hgc_[A-Za-z0-9_-]{43}"))
            throw new IllegalArgumentException("Pair the bike again");
        this.token = token;
    }

    Map<?, ?> pair(String code, String deviceId) throws IOException {
        Map<String, Object> info = new HashMap<>();
        info.put("code", code);
        info.put("deviceId", deviceId);
        return request("POST", "/v1/bike/pair", info);
    }

    GymDirectory directory() throws IOException { return new GymDirectory(request("GET", "/v1/bike", null)); }

    void upload(List<?> items, List<?> deleted, List<?> preferences) throws IOException {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("items", items);
        body.put("deleted", deleted);
        body.put("preferences", preferences);
        Map<?, ?> reply = request("PUT", "/v1/bike/rides", body);
        if (!Long.valueOf(items.size() + deleted.size()).equals(reply.get("accepted")) ||
                !Long.valueOf(preferences.size()).equals(reply.get("preferences")))
            throw new IOException("Unconfirmed upload");
    }

    private Map<?, ?> request(String method, String path, Map<?, ?> body) throws IOException {
        HttpURLConnection c = (HttpURLConnection)new URL(base + path).openConnection();
        try {
            c.setInstanceFollowRedirects(false);
            c.setUseCaches(false);
            c.setRequestMethod(method);
            c.setConnectTimeout(7000);
            c.setReadTimeout(15000);
            c.setRequestProperty("Accept", "application/json");
            if (token != null) c.setRequestProperty("Authorization", "Bearer " + token);
            if (body != null) {
                byte[] payload = Json.stringify(body).getBytes(StandardCharsets.UTF_8);
                c.setRequestProperty("Content-Type", "application/json");
                c.setDoOutput(true);
                c.setFixedLengthStreamingMode(payload.length);
                try (OutputStream out = c.getOutputStream()) { out.write(payload); }
            }
            int status = c.getResponseCode();
            if (status != 200 && status != 201) throw new Rejected(status);
            ByteArrayOutputStream json = new ByteArrayOutputStream();
            try (InputStream in = c.getInputStream()) {
                byte[] buf = new byte[8192];
                for (int n; (n = in.read(buf)) != -1;) {
                    if (json.size() + n > 256000) throw new IOException("The server’s reply is too large");
                    json.write(buf, 0, n);
                }
            }
            Object reply = Json.parse(json.toString("UTF-8"));
            if (!(reply instanceof Map)) throw new IOException("Check the server address");
            return (Map<?, ?>)reply;
        } finally {
            c.disconnect();
        }
    }
}
