package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import java.util.*;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;
import java.util.function.BiConsumer;

/** One worker per bike. Nothing on the pedal, sensor or Bluetooth paths schedules network activity. */
final class GymSync implements SharedPreferences.OnSharedPreferenceChangeListener {
    static final String HOME = "gym-household", SEAL = "gym-credential", PREFERENCES = "gym-preferences";
    static final String DOLLARS = "gym-prize", START = "gym-start", ZONE = "gym-zone";
    private static final String BASE = "gym-address", LAST = "gym-last-sync";
    private static final int REFRESH = 5 * 60_000;
    private static GymSync instance;

    static synchronized GymSync get(Context c) {
        if (instance == null) instance = new GymSync(c.getApplicationContext());
        return instance;
    }

    static final class Pending {
        final GymDirectory directory;
        final String base, seal;
        Pending(GymDirectory directory, String base, String seal) {
            this.directory = directory; this.base = base; this.seal = seal;
        }
    }

    private final SharedPreferences prefs;
    private final Household house;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Runnable start = this::begin;
    private final Set<Runnable> observers = new HashSet<>();
    private boolean running, queued;
    private int retry = 15_000;
    private String notice = "";

    private GymSync(Context app) {
        prefs = app.getSharedPreferences("household", Context.MODE_PRIVATE);
        house = new Household(prefs);
        prefs.registerOnSharedPreferenceChangeListener(this);
    }

    String address() { return prefs.getString(BASE, ""); }
    boolean paired() { return prefs.contains(SEAL); }
    void listen(Runnable r) { observers.add(r); }
    void stopListening(Runnable r) { observers.remove(r); }
    private void notifyRoster() { for (Runnable r : new ArrayList<>(observers)) r.run(); }
    String status() {
        if (running) return "Syncing rides…";
        if (!notice.isEmpty()) return notice;
        long when = prefs.getLong(LAST, 0);
        return when > 0 ? "Last synced " + Ui.ago(when) : "Ready to sync";
    }

    @Override public void onSharedPreferenceChanged(SharedPreferences p, String key) {
        if (key != null && ("history".equals(key) || key.startsWith("weekly-goal:") ||
                key.startsWith("fund-name:") || key.startsWith("fund-target:"))) request();
    }

    static boolean unfinished() {
        RideService ride = RideService.running;
        return ride != null && (ride.engine.active || ride.engine.durationMs > 0);
    }

    void pair(String raw, String code, BiConsumer<Pending, String> done) {
        worker.execute(() -> {
            try {
                GymClient client = new GymClient(raw, null);
                String key = "gym-device:" + client.base;
                String device = prefs.getString(key, "");
                if (device.isEmpty()) {
                    device = UUID.randomUUID().toString().replace("-", "");
                    if (!prefs.edit().putString(key, device).commit()) throw new java.io.IOException();
                }
                Map<?, ?> reply = client.pair(code, device);
                GymDirectory directory = new GymDirectory(reply);
                String token = (String)reply.get("token");
                if (token == null || !token.matches("hgc_[A-Za-z0-9_-]{43}")) throw new IllegalArgumentException();
                Pending pending = new Pending(directory, client.base, BikeCredential.seal(client.base, directory.home, token));
                main.post(() -> done.accept(pending, null));
            } catch (Exception e) {
                String error = e instanceof GymClient.Rejected && ((GymClient.Rejected)e).status == 401 ?
                        "Code expired or incorrect. Get a new code on the server." :
                        "Couldn’t pair. Check the server address, its HTTPS certificate and the network.";
                main.post(() -> done.accept(null, error));
            }
        });
    }

    void accept(Pending pending, Map<String, String> approved) {
        if (paired() || unfinished()) throw new IllegalArgumentException("Finish the current ride or connection first");
        RiderProfiles next = pending.directory.merge(Household.profiles(), approved);
        SharedPreferences.Editor edit = prefs.edit().putString(BASE, pending.base)
                .putString(SEAL, pending.seal).putString(HOME, pending.directory.home)
                .remove(GymUpload.ACK).remove(PREFERENCES).remove(LAST);
        install(pending.directory, next, edit);
        notice = "";
        request();
    }

    void disconnect() {
        if (unfinished()) throw new IllegalArgumentException("Finish this ride before disconnecting");
        main.removeCallbacks(start);
        SharedPreferences.Editor edit = prefs.edit().remove(SEAL).remove(HOME).remove(BASE)
                .remove(GymUpload.ACK).remove(LAST).remove(PREFERENCES).remove(DOLLARS).remove(START).remove(ZONE);
        install(null, GymDirectory.detach(Household.profiles()), edit);
        notice = "";
    }

    /** Keep roster, credential and settings together. A roster refresh is only applied between rides. */
    private void install(GymDirectory directory, RiderProfiles next, SharedPreferences.Editor edit) {
        RiderProfiles old = Household.profiles();
        if (directory != null) {
            edit.putInt(DOLLARS, directory.monthlyDollars);
            if (directory.prizeStart == null) edit.remove(START);
            else edit.putString(START, directory.prizeStart.toString());
            if (directory.zone == null) edit.remove(ZONE);
            else edit.putString(ZONE, directory.zone);
            for (Map.Entry<String,String> e : next.gym.entrySet()) {
                String key = e.getKey(), local = e.getValue();
                if (old.all.containsKey(local)) continue; // only seed brand-new profiles
                Object goal = directory.setting("goalMinutes", key);
                Object fund = directory.setting("fundName", key);
                Object target = directory.setting("fundTarget", key);
                if (goal instanceof Long) edit.putLong("weekly-goal:" + local, (Long)goal);
                if (fund instanceof String) edit.putString("fund-name:" + local, (String)fund);
                if (target instanceof Long) edit.putLong("fund-target:" + local, (Long)target);
            }
        }
        for (String id : next.active) if (old.slot(id) != next.slot(id)) edit.remove("watch-max-heart:" + id);
        if (!house.saveProfiles(next, edit)) throw new IllegalArgumentException("Couldn’t save. Check storage.");
        HomeTime.use(prefs.getString(ZONE, null));
        RideService ride = RideService.running;
        if (ride != null && old.slot(ride.rider) != next.slot(ride.rider)) ride.watchAssignmentChanged();
        notifyRoster();
    }

    void request() {
        if (!paired()) return;
        main.removeCallbacks(start);
        main.postDelayed(start, 250);
    }

    private void begin() {
        if (!paired()) return;
        if (running) { queued = true; return; }
        if (unfinished() || RideService.running == null) {
            main.postDelayed(start, 30_000);
            return;
        }
        running = true;
        String base = address(), home = prefs.getString(HOME, ""), seal = prefs.getString(SEAL, "");
        worker.execute(() -> {
            try {
                GymClient client = BikeCredential.client(base, home, seal);
                GymDirectory directory = client.directory();
                if (!home.equals(directory.home)) throw new IllegalArgumentException("Household changed");
                main.post(() -> refresh(client, directory, seal));
            } catch (Exception error) {
                main.post(() -> failed(seal, error));
            }
        });
    }

    private void refresh(GymClient client, GymDirectory directory, String seal) {
        if (!seal.equals(prefs.getString(SEAL, "")) || unfinished()) { finish(30_000); return; }
        try {
            RiderProfiles current = Household.profiles();
            RiderProfiles next = directory.merge(current, current.gym);
            String startMonth = directory.prizeStart == null ? "" : directory.prizeStart.toString();
            if (!current.encode().equals(next.encode()) || prefs.getInt(DOLLARS, 0) != directory.monthlyDollars ||
                    !Objects.equals(directory.zone, prefs.getString(ZONE, null)) ||
                    !startMonth.equals(prefs.getString(START, ""))) install(directory, next, prefs.edit());
            worker.execute(() -> {
                try {
                    int rejected = new GymUpload(house, client, next, directory.home, seal).run();
                    main.post(() -> {
                        if (seal.equals(prefs.getString(SEAL, ""))) {
                            prefs.edit().putLong(LAST, System.currentTimeMillis()).apply();
                            notice = rejected == 0 ? "" : rejected + " ride changes need review on the server";
                            retry = 15_000;
                        }
                        finish(REFRESH);
                    });
                } catch (Exception error) {
                    main.post(() -> failed(seal, error));
                }
            });
        } catch (RuntimeException error) {
            failed(seal, error);
        }
    }

    private void failed(String seal, Exception error) {
        if (seal.equals(prefs.getString(SEAL, ""))) {
            notice = "Couldn’t sync. Rides are saved on the bike and will retry.";
            if (error instanceof GymClient.Rejected) {
                int status = ((GymClient.Rejected)error).status;
                if ((status == 401 || status == 403) && !unfinished()) {
                    disconnect();
                    notice = "Access ended. Pair with a new code to reconnect.";
                }
            }
        }
        finish(retry);
        retry = Math.min(retry * 2, REFRESH);
    }

    private void finish(int delay) {
        running = false;
        main.removeCallbacks(start);
        if (paired()) main.postDelayed(start, queued ? 250 : delay);
        queued = false;
    }
}
