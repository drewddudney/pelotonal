package app.homegym.bike;

import android.content.SharedPreferences;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.IOException;
import java.util.*;

/** Disk-backed outbox. Saved rides stay in the original local history until the user deletes them.
 * Upload only unacknowledged revisions, in bounded batches, from the single sync worker. */
final class GymUpload {
    static final String ACK = "gym-acknowledged";
    private static final String DELETES = "gym-deleted:";
    private static final int BATCH = 60;
    private final SharedPreferences prefs;
    private final GymClient client;
    private final RiderProfiles roster;
    private final String seal, pending;
    private final Set<String> acknowledged;
    private final List<Map<String, Object>> items = new ArrayList<>();
    private final List<Map<String, Object>> deletes = new ArrayList<>();
    private int rejected;

    GymUpload(Household house, GymClient client, RiderProfiles roster, String home, String seal) {
        this.prefs = house.prefs;
        this.client = client;
        this.roster = roster;
        this.seal = seal;
        pending = DELETES + home;
        acknowledged = copy(prefs, ACK);
    }

    private static Set<String> copy(SharedPreferences prefs, String key) {
        return new HashSet<>(prefs.getStringSet(key, Collections.emptySet()));
    }

    /** Persist the tombstone in the very same edit that removes the ride. An empty list never means delete. */
    static void markDeleted(SharedPreferences prefs, SharedPreferences.Editor edit, RiderProfiles.Profile p, String id) {
        if (p == null || p.gymKey == null || !id.matches("[A-Za-z0-9_-]{1,128}")) return;
        String key = DELETES + prefs.getString(GymSync.HOME, "");
        Set<String> changes = copy(prefs, key);
        changes.add(p.gymKey + ":" + id);
        edit.putStringSet(key, changes);
    }

    int run() throws IOException {
        if (!new Household(prefs).historyReadable()) throw new IOException("Check bike storage");
        // Capture the immutable history BEFORE the delete queue. A concurrent delete always wins.
        JSONArray history = Household.shared(prefs.getString("history", "[]"));
        Set<String> deleted = copy(prefs, pending);
        for (String entry : deleted) {
            String[] parts = entry.split(":", 2);
            if (parts.length != 2 || !roster.gym.containsKey(parts[0])) continue;
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("rider", parts[0]);
            row.put("id", parts[1]);
            deletes.add(row);
            if (deletes.size() == BATCH) flush();
        }
        if (!deletes.isEmpty()) flush();
        Set<String> seen = new HashSet<>();
        for (int i = history.length() - 1; i >= 0; i--) {
            JSONObject r = history.optJSONObject(i);
            if (r == null) continue;
            RiderProfiles.Profile p = roster.all.get(r.optString("rider"));
            if (p == null || p.gymKey == null) continue;
            String id = r.optString("id");
            String key = p.gymKey + ":" + id;
            if (deleted.contains(key) || !seen.add(id) ||
                    acknowledged.contains(key + ":" + Math.max(1L, r.optLong("revision", 1)))) continue;
            Map<String, Object> row = GymRide.summary(field -> {
                Object value = r.opt(field);
                if (!(value instanceof JSONArray)) return value;
                JSONArray array = (JSONArray)value;
                if (array.length() != 5) return null;
                List<Long> times = new ArrayList<>();
                for (int j = 0; j < 5; j++) times.add(array.optLong(j, -1));
                return times;
            }, p.gymKey);
            if (row == null) continue;
            items.add(row);
            if (items.size() == BATCH) flush();
        }
        if (!items.isEmpty()) flush();
        List<Map<String, Object>> settings = new ArrayList<>();
        for (Map.Entry<String, String> link : roster.gym.entrySet()) {
            String id = link.getValue();
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("rider", link.getKey());
            long minutes = prefs.getLong("weekly-goal:" + id, 0), target = prefs.getLong("fund-target:" + id, 0);
            if (minutes > 0 && minutes <= 10080) row.put("goalMinutes", minutes);
            if (target > 0 && target <= 1_000_000_000) row.put("fundTarget", target);
            if (prefs.contains("fund-name:" + id))
                row.put("fundName", GymRide.label(prefs.getString("fund-name:" + id, ""), "Savings", 40));
            settings.add(row);
        }
        String signature = Json.stringify(settings);
        if (!signature.equals(prefs.getString(GymSync.PREFERENCES, ""))) {
            current();
            client.upload(Collections.emptyList(), Collections.emptyList(), settings);
            current();
            prefs.edit().putString(GymSync.PREFERENCES, signature).apply();
        }
        return rejected;
    }

    private void current() throws IOException {
        if (!seal.equals(prefs.getString(GymSync.SEAL, ""))) throw new IOException("Home server disconnected");
    }

    private void flush() throws IOException {
        send(items, deletes);
        items.clear();
        deletes.clear();
    }

    /** Isolate a single invalid historical row so it cannot block newer rides. Only retry transport failures later. */
    private void send(List<Map<String, Object>> saved, List<Map<String, Object>> removed) throws IOException {
        current();
        try {
            client.upload(saved, removed, Collections.emptyList());
        } catch (GymClient.Rejected bad) {
            if (bad.status != 400 && bad.status != 409) throw bad;
            if (saved.size() + removed.size() == 1) { rejected++; return; }
            int a = saved.size() / 2, b = removed.size() / 2;
            send(saved.subList(0, a), removed.subList(0, b));
            send(saved.subList(a, saved.size()), removed.subList(b, removed.size()));
            return;
        }
        synchronized (Household.LOCK) {
            current();
            SharedPreferences.Editor edit = prefs.edit();
            if (!removed.isEmpty()) {
                Set<String> still = copy(prefs, pending);
                for (Map<?, ?> row : removed) {
                    String key = row.get("rider") + ":" + row.get("id");
                    still.remove(key);
                    acknowledged.removeIf(s -> s.startsWith(key + ":"));
                }
                edit.putStringSet(pending, still);
            }
            for (Map<?, ?> row : saved)
                acknowledged.add(row.get("rider") + ":" + row.get("id") + ":" + row.get("revision"));
            edit.putStringSet(ACK, new HashSet<>(acknowledged)).apply();
        }
    }
}
