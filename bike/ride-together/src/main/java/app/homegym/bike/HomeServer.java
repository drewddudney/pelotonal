package app.homegym.bike;

import android.content.Context;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.IOException;
import java.time.LocalDate;
import java.util.*;
import java.util.concurrent.*;
import java.util.function.Consumer;
import java.util.function.Function;

/**
 * The bike's line to the home's own server. Finished rides, their charts, deletions, goals and savings go there. The home's people with
 * their names, colors, pictures and Watches, the race, the workouts on the other machines and the rides of another bike come from there.
 * It never changes a ride this bike recorded, and rests while somebody rides. What it decides is in HomeAnswer, HomeRiders,
 * HomeSettings, HomeFeed, HomeLifts, HomeOutbox, HomeLink, HomeTrust and PhotoRecords.
 */
final class HomeServer implements SharedPreferences.OnSharedPreferenceChangeListener {
    /** Where a test build looks for a server: on the computer its emulator runs on. */
    private static final String TEST = "https://10.0.2.2:8822";
    private static final String BASE = "base", HOME = "home", TOKEN = "token", ENDED = "ended", SEEN = "seen", ANSWER = "answer",
            ETAG = "etag", LIFTS = "lifts", GIVEN = "given:", KEPT = "kept:", ODD = "odd:", TOLD = "told:", FUND = "fund:",
            FEED = "feed", FED = "fed-people", READ = "fed-at", SENT = "sent", CHARTS = "charts", MOVED = "gym-moved";
    /** The server takes pictures of up to this many bytes. The iPhones' are half as large. */
    private static final int PICTURE = 184_320;
    /** So often in a row the bike's token can't be opened before it counts as lost: Android's key store may only be starting. */
    private static final int LOST = 3;
    /** Charts of one visit: they take the longest, and the rides of the next minute matter more. */
    private static final int CHARTS_AT_ONCE = 12, CHART = 180_000;
    private static final long DAY = 24 * 3_600_000L;
    private static HomeServer instance;

    static synchronized HomeServer get(Context c) {
        if (instance == null) instance = new HomeServer(c.getApplicationContext());
        return instance;
    }

    /** Whether the gym's server keeps this person's name, picture and color (then the bike shows them and doesn't change them). */
    static boolean holds(String rider) {
        HomeServer s = instance;
        return s != null && s.line != null && s.here.containsKey(rider);
    }

    /** Monday to Sunday: the days on which this rider trained on another machine of the gym. */
    static boolean[] lifts(Context c, String rider, LocalDate monday) { return get(c).lifts.week(rider, monday); }

    /** One connection. What still comes back for an older one is thrown away. */
    private static final class Line {
        final String base, home, sealed;
        Line(String base, String home, String sealed) { this.base = base; this.home = home; this.sealed = sealed; }
    }

    private final Context app;
    private final SharedPreferences kept, sent, trust, household;
    private final Household house;
    private final String version;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newSingleThreadExecutor(r -> new Thread(r, "HomeServer"));
    private final Runnable start = this::begin;
    private final Set<Runnable> observers = new LinkedHashSet<>();
    private volatile Line line;
    private volatile Map<String, HomeAnswer.Person> here = Collections.emptyMap();
    private volatile boolean waits; // not everything got there, though the server answers
    private volatile int lone;      // so many rides it doesn't take
    private volatile boolean held;  // rides, deletions or goals it doesn't take
    private volatile boolean fewer; // another bike went from the gym: it may take them now
    private volatile String offered = ""; // the certificate somebody shows there, whom the bike doesn't trust yet
    private HomeAnswer answer;
    private HomeLifts lifts;
    private HomeOutbox box; // the worker's, as is the next
    private boolean settled;
    private int weeks, rules, failures;
    private boolean running, queued, heard, away, older, untrusted;

    private HomeServer(Context app) {
        this.app = app;
        household = app.getSharedPreferences("household", Context.MODE_PRIVATE);
        kept = app.getSharedPreferences("home_server", Context.MODE_PRIVATE);
        sent = app.getSharedPreferences("home_server_sent", Context.MODE_PRIVATE);
        trust = app.getSharedPreferences("home_server_trust", Context.MODE_PRIVATE);
        house = new Household(household);
        String name = "";
        try { name = app.getPackageManager().getPackageInfo(app.getPackageName(), 0).versionName; } catch (PackageManager.NameNotFoundException never) { }
        version = name == null ? "" : name;
        lifts = HomeLifts.decode(kept.getString(LIFTS, ""));
        try { meet(HomeAnswer.read(kept.getString(ANSWER, ""))); }
        catch (IllegalArgumentException none) { kept.edit().remove(ETAG).apply(); } // "Still the same" would be of no use
        if (kept.contains(TOKEN)) line = new Line(address(), kept.getString(HOME, ""), kept.getString(TOKEN, ""));
        else if (household.contains("gym-credential") && !kept.getBoolean(MOVED, false)) worker.execute(this::adopt);
        household.registerOnSharedPreferenceChangeListener(this);
    }

    /** A bike that was connected by an app from before My Gym stays connected: the server knows its token here too. */
    private void adopt() {
        try {
            String base = household.getString("gym-address", ""), home = household.getString("gym-household", "");
            String token = HomeToken.open(HomeToken.OLD, base, home, household.getString("gym-credential", ""));
            Line l = new Line(base, home, HomeToken.seal(base, home, token));
            onMain(() -> {
                if (line == null) {
                    line = l;
                    kept.edit().putString(BASE, base).putString(HOME, home).putString(TOKEN, l.sealed).putBoolean(MOVED, true).apply();
                    tell();
                    request();
                }
                return null;
            });
        } catch (Exception lost) { Log.w("HomeServer", "The old connection can't be opened. A new code helps."); }
    }

    private void meet(HomeAnswer read) {
        answer = read;
        here = HomeRiders.match(read, Household.profiles(), Household.seed().ids());
    }

    // ---- What the pages ask (main thread)
    /** Empty until somebody types one, in a build that doesn't know a home on a bike that never had one. */
    String address() { return kept.getString(BASE, BuildFlags.QA ? TEST : household.getString("gym-address", Household.seed().address)); }
    /** The number to compare with the one in My Gym, or "" when nobody shows a certificate the bike could ask about. */
    String check() { return offered.isEmpty() ? "" : HomeTrust.check(offered); }
    /** Somebody accepted another certificate at this address before. */
    boolean swapped() { return !print(address()).isEmpty(); }
    private String print(String base) {
        HomeSeed seed = Household.seed();
        return trust.getString(base, !seed.certificate.isEmpty() && base.equals(seed.address) ? seed.certificate : "");
    }
    /** The riders compared the number: from now on it's this certificate at this address, and no other. */
    void accept() {
        if (offered.isEmpty()) return;
        trust.edit().putString(address(), offered).apply();
        offered = "";
        untrusted = false;
        tell();
        if (line != null) request();
        else knock();
    }
    boolean connected() { return line != null; }
    HomeLink.State state() { return line != null && older ? HomeLink.State.OLDER : HomeLink.state(line != null, kept.getBoolean(ENDED, false), untrusted, away, !here.isEmpty()); }
    String words() {
        long seen = kept.getLong(SEEN, 0);
        return HomeLink.words(state(), System.currentTimeMillis() - seen < 60_000 || seen == 0 ? null : Ui.ago(seen));
    }
    String more() { return HomeLink.more(state(), waits, lone, held && answer != null && answer.alike() > 1); }
    /** What to do on the iPhone to get a code for this bike. */
    String ask() { return HomeLink.ask(state(), sent.contains(SENT) || household.contains("gym-credential")); }
    /** Nobody answers at that address: the last try failed, connected or not. */
    boolean away() { return away; }
    List<HomeAnswer.Machine> machines() { return answer == null ? Collections.emptyList() : answer.machines; }
    /** The machines' lines speak of "now" and "today": they only hold while the server answers. */
    boolean current() { return line != null && !away && !untrusted && Ui.date(kept.getLong(SEEN, 0), "yyyy-MM-dd").equals(Ui.date(System.currentTimeMillis(), "yyyy-MM-dd")); }
    /** Goes up whenever a workout on another machine came or went. */
    int weeks() { return weeks; }
    /** Goes up whenever the riders, their goals or their race are others than before. */
    int rules() { return rules; }

    void listen(Runnable r) { observers.add(r); }
    void stopListening(Runnable r) { observers.remove(r); }
    private void tell() { for (Runnable r : new ArrayList<>(observers)) r.run(); }

    @Override public void onSharedPreferenceChanged(SharedPreferences p, String key) {
        if (key != null && (key.equals("history") || key.equals("sync-tombstones") || key.startsWith("weekly-goal:"))) request();
    }

    // ---- Connecting
    /** Another address to connect to. Throws when it isn't one. */
    void address(String raw) {
        kept.edit().putString(BASE, HomeClient.address(raw)).apply();
        away = untrusted = false; // that was the other one
        offered = "";
        tell();
        knock();
    }

    /** Looks whether somebody answers there and can be trusted, before anybody has typed a code. */
    void knock() {
        String base = address();
        if (base.isEmpty()) return;
        worker.execute(() -> {
            Exception error = null;
            try { client(base, null).knock(); } catch (Exception e) { error = e; ask(base, e); }
            Exception e = error;
            main.post(() -> {
                if (line != null || !base.equals(address())) return;
                untrusted = HomeLink.untrusted(e);
                away = e != null;
                tell();
            });
        });
    }

    private HomeClient client(String base, String token) { return new HomeClient(base, version, token, print(base)); }

    /** Looks at the certificate that wasn't trusted, so that the riders can compare it. */
    private void ask(String base, Exception error) {
        String print = "";
        if (HomeLink.untrusted(error)) try { print = HomeTrust.seen(base, 7000); } catch (Exception gone) { }
        offered = print == null ? "" : print;
    }

    /** A home that has just taken this bike in. */
    static final class Welcome {
        private final Line line;
        private final HomeAnswer first;
        private final String text;
        /** Riders of this bike and people of the home that nothing links yet. Only they know who is who. */
        final List<RiderProfiles.Profile> strangers;
        final List<HomeAnswer.Person> newcomers;

        private Welcome(Line line, HomeAnswer first, String text) {
            this.line = line;
            this.first = first;
            this.text = text;
            strangers = HomeRiders.strangers(first, Household.profiles(), Household.seed().ids());
            newcomers = HomeRiders.newcomers(first, Household.profiles(), Household.seed().ids());
        }
        /** Whether somebody has to say first who is who. */
        boolean asks() { return first.modern() && !strangers.isEmpty() && !newcomers.isEmpty(); }
    }

    /**
     * Trades a code for a token of this bike's own. {@code done} gets null once it's connected, or what to say. {@code meet} is asked
     * instead when this bike has riders of its own: {@link #enter} then connects it.
     */
    void pair(String code, Consumer<String> done, Consumer<Welcome> meet) {
        String base = address();
        worker.execute(() -> {
            Exception error = null;
            try {
                Map<Object, Object> reply = new LinkedHashMap<>(client(base, null).pair(code));
                String token = String.valueOf(reply.remove("token"));
                client(base, token); // checks its form
                HomeAnswer first = new HomeAnswer(reply);
                if (!HomeClient.KIND.equals(first.kind)) throw new HomeClient.Refused(409); // a server that didn't look itself
                Line l = new Line(base, first.home, HomeToken.seal(base, first.home, token));
                box = HomeOutbox.decode(sent.getString(SENT, ""), l.home);
                box.again(System.currentTimeMillis());
                save();
                boolean asks = onMain(() -> {
                    Welcome w = new Welcome(l, first, Json.stringify(reply));
                    if (w.asks()) meet.accept(w); else enter(w, Collections.emptyMap());
                    return w.asks();
                });
                if (asks) return;
            } catch (Exception e) { error = e; ask(base, e); }
            Exception e = error;
            main.post(() -> {
                if (e != null && line == null) {
                    untrusted = HomeLink.untrusted(e);
                    away = e instanceof IOException && !(e instanceof HomeClient.Refused);
                    tell();
                }
                done.accept(e == null ? null : HomeLink.why(e));
            });
        });
    }

    /** Connects this bike. {@code chosen}: people of the home, by their keys, who are riders of this bike already. */
    void enter(Welcome w, Map<String, String> chosen) {
        Line l = w.line;
        if (!chosen.isEmpty()) house.saveProfiles(HomeRiders.link(Household.profiles(), chosen));
        line = l;
        away = untrusted = waits = held = false;
        offered = "";
        lone = 0;
        failures = 0;
        if (!l.home.equals(kept.getString(HOME, ""))) lifts = new HomeLifts();
        kept.edit().clear().putString(BASE, l.base).putString(HOME, l.home).putString(TOKEN, l.sealed).putString(ANSWER, w.text)
                .putLong(SEEN, System.currentTimeMillis()).putString(LIFTS, lifts.encode()).putBoolean(MOVED, true).apply();
        if (busy()) meet(w.first); // names and colors wait until the ride is over
        else if (use(w.first)) kept.edit().putString(LIFTS, lifts.encode()).apply();
        tell();
        request();
    }

    /**
     * The people, pictures and rides on this bike stay as they are, and so does the race. Which rides the server has is kept, so that a
     * later deletion still gets there.
     */
    void disconnect() {
        String base = address();
        line = null;
        older = false;
        answer = null;
        here = Collections.emptyMap();
        lifts = new HomeLifts();
        weeks++;
        away = untrusted = waits = held = false;
        offered = "";
        lone = 0;
        failures = 0;
        main.removeCallbacks(start);
        kept.edit().clear().putString(BASE, base).putBoolean(MOVED, true).apply();
        tell();
    }

    // ---- Visits: one at a time, soon after something changed here and every five minutes
    void request() {
        if (line == null) return;
        if (running) queued = true; // right after this one: it may already have read what just changed
        else next(250);
    }
    /** There's never more than one on its way. */
    private void next(long in) {
        main.removeCallbacks(start);
        main.postDelayed(start, in);
    }

    /** Somebody rides, or it isn't known yet whether an unfinished ride comes back. */
    private static boolean busy() { return RideService.running == null || riding(); }
    static boolean riding() {
        RideService ride = RideService.running;
        return ride != null && (ride.engine.active || ride.engine.durationMs > 0);
    }

    private void begin() {
        Line l = line;
        if (l == null) return;
        if (busy()) { next(HomeLink.RIDING); return; }
        running = true;
        heard = false;
        worker.execute(() -> {
            Exception error = null;
            try { visit(l); } catch (Exception e) { error = e; ask(l.base, e); }
            Exception e = error;
            main.post(() -> finished(l, e));
        });
    }

    private void visit(Line l) throws Exception {
        HomeClient client = client(l.base, HomeToken.open(l.base, l.home, l.sealed));
        if (box == null || !box.home.equals(l.home)) box = HomeOutbox.decode(sent.getString(SENT, ""), l.home);
        Set<String> owed = house.owedDeletions(l.home);
        if (!owed.isEmpty()) {
            Set<String> rides = box.owes(owed);
            save(); // before they're gone from there
            house.tookDeletions(l.home, rides);
        }
        if (!look(l, client)) return;
        // The pictures first: they may be what somebody is looking at. What fails of the two holds up nothing of the other.
        IOException failed = pictures(l, client);
        try {
            if (send(l, client) && quiet(l) && look(l, client)) { // once more: the ride that just went is in its lines now
                IOException again = pictures(l, client);
                if (failed == null) failed = again;
            }
            if (answer.modern() && quiet(l)) {
                fetch(l, client);
                charts(l, client);
            }
        } catch (IOException e) { if (failed == null) failed = e; }
        if (failed != null) throw failed;
    }

    private void finished(Line l, Exception error) {
        running = false;
        if (l == line && error == null) failures = 0;
        else if (l == line) {
            boolean refused = error instanceof HomeClient.Refused;
            Log.w("HomeServer", error.getClass().getSimpleName() + (refused ? " " + ((HomeClient.Refused)error).status : ""));
            failures++;
            if (refused && ((HomeClient.Refused)error).status == 401 || error instanceof HomeToken.Lost && failures >= LOST) {
                // The one answer that ends the connection, or nothing left to ask with. All the bike knows from there stays.
                line = null;
                kept.edit().remove(TOKEN).putBoolean(ENDED, true).apply();
            } else if (!heard) {
                away = true;
                older = HomeLink.older(error, kept.contains(SEEN));
                untrusted = HomeLink.untrusted(error);
            }
        }
        tell();
        if (line != null) next(queued ? 250 : HomeLink.rest(failures));
        queued = false;
    }

    /** Asks, and lets the main thread put the answer to use. False when this visit ends here: somebody rides, or it was disconnected. */
    private boolean look(Line l, HomeClient client) throws Exception {
        HomeClient.Look news = client.look(kept.getString(ETAG, ""));
        HomeAnswer read = news == null ? null : HomeAnswer.read(news.answer);
        if (read != null && !read.home.equals(l.home)) throw new IOException("Another home");
        return onMain(() -> {
            if (l != line) return false;
            heard = true;
            away = older = untrusted = false;
            offered = "";
            SharedPreferences.Editor edit = kept.edit().putLong(SEEN, System.currentTimeMillis());
            boolean quiet = !busy();
            if (quiet) {
                if (read != null) edit.putString(ANSWER, news.answer).putString(ETAG, news.etag == null ? "" : news.etag);
                if (read != null && answer != null && read.alike() < answer.alike()) fewer = waits = true;
                if (use(read == null ? answer : read)) edit.putString(LIFTS, lifts.encode());
            }
            edit.apply();
            tell();
            return quiet;
        });
    }

    /** The people, their settings and the week. True when the workouts elsewhere changed. */
    private boolean use(HomeAnswer read) {
        meet(read);
        RiderProfiles now = Household.profiles(), next = HomeRiders.dress(now, read, here);
        Race race = null;
        if (read.modern()) {
            if (house.setZone(read.timeZone)) rules++; // first: months and weeks begin by it
            race = HomeSettings.race(read, ids(), Household.race().challengesFrom, !Household.own().isEmpty());
            if (race.same(Household.race())) race = null;
        }
        if (next != now || race != null) install(now, next, race);
        if (read.modern()) settle(read);
        boolean learned = false;
        for (Map.Entry<String, HomeAnswer.Person> e : here.entrySet()) learned |= lifts.learn(e.getKey(), e.getValue().week);
        if (learned) weeks++;
        return learned;
    }

    /** This bike's ids by the server's keys. */
    private Map<String, String> ids() {
        Map<String, String> ids = new HashMap<>();
        here.forEach((id, person) -> ids.put(person.key, id));
        return ids;
    }

    private void install(RiderProfiles now, RiderProfiles next, Race race) {
        SharedPreferences.Editor edit = household.edit();
        // The highest heart rate came from the Watch of that place: another one sends its own.
        for (String id : now.all.keySet()) if (now.slot(id) != next.slot(id)) edit.remove("health-max-heart:" + id);
        if (!house.save(next, race, edit)) return; // the next visit tries again
        rules++;
        RideService ride = RideService.running;
        if (ride != null && now.slot(ride.rider) != next.slot(ride.rider)) ride.watchAssignmentChanged();
    }

    /** Goals, savings and Move rings, there and here. */
    private void settle(HomeAnswer read) {
        SharedPreferences.Editor told = kept.edit();
        Race race = Household.race();
        for (Map.Entry<String, HomeAnswer.Person> e : here.entrySet()) {
            String id = e.getKey(), key = e.getValue().key;
            Long goal = HomeSettings.goal(read, key), had = kept.contains(TOLD + key) ? (Long)kept.getLong(TOLD + key, 0) : null;
            long mine = house.goalMinutes(id), now = HomeSettings.settle(mine, 0L, had, goal, read.alike() > 1); // only bikes set goals
            if (now != mine) {
                if (now == 0) house.removeGoal(id); else house.setGoal(id, now);
                rules++;
            }
            if (goal != null || had != null) told.putLong(TOLD + key, goal == null ? 0 : goal);
            if (box != null && goal != null) box.knows(key, goal, null);
            else if (box != null && now > 0) box.lacks(key, true, false);
            if (!race.prizes() || !Household.racers().contains(id)) continue; // then the server says nothing about it either
            HomeOutbox.Fund fund = HomeSettings.fund(read, key), before = fund(kept.getString(TOLD + FUND + key, null)), own = saving(id);
            HomeOutbox.Fund after = HomeSettings.settle(own, HomeOutbox.Fund.NONE, before, fund, false); // an empty one takes it away, none doesn't
            if (!after.equals(own)) {
                if (after.equals(HomeOutbox.Fund.NONE)) house.removeFund(id); else house.setFund(id, after.name, after.target);
                rules++;
            }
            if (fund != null) told.putString(TOLD + FUND + key, fund.toString()); else told.remove(TOLD + FUND + key);
            if (box != null && fund != null) box.knows(key, null, fund);
            else if (box != null && !own.equals(HomeOutbox.Fund.NONE)) box.lacks(key, false, true);
        }
        told.apply();
        CalorieRace had = house.calorieRace();
        if (had == null) return;
        String rings = had.with(HomeSettings.moves(read, ids())).encode();
        if (!rings.equals(household.getString(Household.CALORIES, ""))) household.edit().putString(Household.CALORIES, rings).apply();
    }

    private HomeOutbox.Fund saving(String id) {
        return household.contains("fund-name:" + id) || house.fundTarget(id) > 0 ? new HomeOutbox.Fund(house.fundName(id), house.fundTarget(id)) : HomeOutbox.Fund.NONE;
    }
    private static HomeOutbox.Fund fund(String saved) {
        int space = saved == null ? -1 : saved.indexOf(' ');
        return space < 1 ? null : new HomeOutbox.Fund(saved.substring(space + 1), Long.parseLong(saved.substring(0, space)));
    }

    /** Rides, deletions, goals and savings the server doesn't have yet. True when something went. */
    private boolean send(Line l, HomeClient client) throws Exception {
        if (!house.historyReadable()) return false; // nothing can be told from it
        // The rides before the deletions: one that is deleted at this moment is then deleted, not sent.
        JSONArray history = house.readOnlyHistory();
        Set<String> deleted = house.tombstones();
        List<Function<String, Object>> rides = new ArrayList<>();
        for (int i = history.length() - 1; i >= 0; i--) {
            JSONObject ride = history.optJSONObject(i);
            if (ride != null) rides.add(field -> plain(ride.opt(field)));
        }
        Map<String, String> people = new LinkedHashMap<>();
        Map<String, Long> goals = new HashMap<>();
        Map<String, HomeOutbox.Fund> saving = new HashMap<>();
        boolean modern = answer.modern(), prizes = modern && Household.race().prizes();
        for (Map.Entry<String, HomeAnswer.Person> e : here.entrySet()) {
            people.put(e.getKey(), e.getValue().key);
            goals.put(e.getKey(), house.goalMinutes(e.getKey()));
            HomeOutbox.Fund fund = saving(e.getKey());
            if (prizes && (!fund.equals(HomeOutbox.Fund.NONE) || kept.contains(TOLD + FUND + e.getValue().key))) saving.put(e.getKey(), fund);
        }
        long now = System.currentTimeMillis();
        if (settled) box.daily(now); // not at the first visit: right after the start somebody wants to ride
        settled = true;
        if (fewer) box.retry();
        fewer = false;
        List<HomeOutbox.Change> due = box.due(people, rides, deleted, goals, saving, modern, now);
        boolean all = due.isEmpty();
        try { if (!all) all = box.send(due, client::put, this::save, () -> quiet(l), now); }
        finally {
            lone = box.lone();
            held = box.holds();
            waits = !all || held && lone == 0;
        }
        return !due.isEmpty();
    }

    /** Rides of another bike and everything a new or reset one has missed. */
    private void fetch(Line l, HomeClient client) throws Exception {
        CloudSync cloud = CloudSync.get(app);
        if (cloud.configured() && cloud.lastSynced() == 0) return; // a home's iCloud has more of its own rides: it goes first
        long now = System.currentTimeMillis(), read = kept.getLong(READ, 0);
        Map<String, String> ids = ids();
        String people = Json.stringify(new ArrayList<Object>(new TreeSet<>(ids.keySet())));
        // Once a day from the beginning: a server put back from last night's copy counts from an earlier number again. So for new people.
        boolean whole = now < read || now - read > DAY || !people.equals(kept.getString(FED, ""));
        long after = whole ? 0 : kept.getLong(FEED, 0);
        List<Map<?, ?>> items = new ArrayList<>();
        for (boolean more = true; more;) {
            if (!quiet(l)) return;
            HomeFeed.Page page;
            try { page = new HomeFeed.Page(client.feed(after), after); }
            catch (IllegalArgumentException odd) { throw new IOException("Not a page of rides"); }
            items.addAll(page.items);
            after = page.next;
            more = page.more;
        }
        HomeFeed.Change change = learn(items, ids);
        if (change == null) return;
        change.foreign.forEach((ride, person) -> box.foreign(person, ride));
        change.gone.forEach((ride, person) -> box.gone(person, ride));
        if (!change.foreign.isEmpty() || !change.gone.isEmpty()) save();
        if (whole || !change.own.isEmpty()) {
            Set<String> given = charts();
            boolean moved = false;
            for (Map.Entry<String, Boolean> e : change.own.entrySet()) moved |= e.getValue() ? given.add(e.getKey()) : given.remove(e.getKey());
            if (moved) charts(given);
        }
        long to = after;
        remember(l, e -> {
            e.putLong(FEED, to).putString(FED, people);
            if (whole) e.putLong(READ, now);
        });
        if (change.any()) main.post(this::tell);
    }

    /** Writes what the server told into the saved rides, all at once. Null when they can't be read or written. */
    private HomeFeed.Change learn(List<Map<?, ?>> items, Map<String, String> ids) throws Exception {
        synchronized (Household.LOCK) {
            if (!house.historyReadable()) return null;
            JSONArray history = house.readOnlyHistory();
            Map<String, JSONObject> saved = new HashMap<>();
            for (int i = 0; i < history.length(); i++) if (history.optJSONObject(i) != null) saved.put(history.optJSONObject(i).optString("id"), history.optJSONObject(i));
            Set<String> dead = house.tombstones();
            HomeFeed.Change change = HomeFeed.plan(items, ids, id -> { JSONObject ride = saved.get(id); return ride == null ? null : field -> plain(ride.opt(field)); }, dead);
            if (!change.any()) return change;
            JSONArray next = new JSONArray();
            Map<String, Map<String, Object>> put = new LinkedHashMap<>(change.put);
            for (int i = 0; i < history.length(); i++) {
                JSONObject row = history.optJSONObject(i);
                String id = row == null ? "" : row.optString("id");
                if (change.remove.contains(id)) continue;
                Map<String, Object> newer = put.remove(id);
                next.put(newer == null ? history.opt(i) : row(newer));
            }
            for (Map<String, Object> ride : put.values()) next.put(row(ride));
            dead.addAll(change.remove);
            return household.edit().putString("history", next.toString()).putString("sync-tombstones", new JSONArray(new ArrayList<>(dead)).toString()).commit() ? change : null;
        }
    }
    private static JSONObject row(Map<String, Object> ride) throws org.json.JSONException {
        JSONObject row = new JSONObject();
        for (Map.Entry<String, Object> e : ride.entrySet()) row.put(e.getKey(), e.getValue() instanceof List ? new JSONArray((List<?>)e.getValue()) : e.getValue());
        return row.put("date", Ui.date((Long)ride.get("completed_at_ms"), "MMM d, yyyy h:mm a"));
    }

    /** The charts of this bike's rides go there, those of the others come, the newest first and a few with each visit. */
    private void charts(Line l, HomeClient client) throws Exception {
        Set<String> done = charts();
        JSONArray history = house.readOnlyHistory();
        int n = 0;
        try {
            for (int i = history.length() - 1; i >= 0; i--) {
                JSONObject ride = history.optJSONObject(i);
                HomeAnswer.Person person = ride == null ? null : here.get(ride.optString("rider"));
                String id = person == null ? "" : ride.optString("id");
                if (id.isEmpty() || done.contains(id)) continue;
                java.io.File file = RideTraceKeeper.file(app, id);
                boolean foreign = ride.optBoolean(HomeRide.FROM_HOME);
                if (foreign ? !ride.optBoolean(HomeRide.CHART) || file.isFile() : !file.isFile() || file.length() > CHART || !box.has(person.key, id)) continue;
                if (n == CHARTS_AT_ONCE) { onMain(() -> queued = true); return; } // the rest follows right away
                if (!quiet(l)) return;
                n++;
                if (foreign) take(client, id, file); else give(client, id, file);
                done.add(id);
            }
        } finally { if (n > 0) charts(done); }
    }
    private static void give(HomeClient client, String id, java.io.File file) throws IOException {
        byte[] packed = java.nio.file.Files.readAllBytes(file.toPath());
        try { RideTrace.validatedPointCount(packed); } catch (RuntimeException broken) { return; }
        try { client.chart(id, packed); }
        catch (HomeClient.Refused no) { if (no.status != 400 && no.status != 404 && no.status != 413) throw no; } // this one it doesn't take
    }
    private static void take(HomeClient client, String id, java.io.File file) throws IOException {
        byte[] packed = client.chart(id);
        if (packed == null) return;
        try { RideTrace.validatedPointCount(packed); } catch (RuntimeException broken) { return; }
        if (!RideTraceKeeper.write(file, packed)) throw new IOException("Couldn’t save a chart");
    }
    /** The rides whose charts the server has, or that this bike has asked for. */
    private Set<String> charts() {
        Set<String> out = new HashSet<>();
        Object saved;
        try { saved = Json.parse(sent.getString(CHARTS, "")); } catch (IllegalArgumentException none) { return out; }
        if (saved instanceof Map && box.home.equals(((Map<?, ?>)saved).get("home")) && ((Map<?, ?>)saved).get("rides") instanceof List)
            for (Object id : (List<?>)((Map<?, ?>)saved).get("rides")) if (id instanceof String) out.add((String)id);
        return out;
    }
    private void charts(Set<String> done) {
        Map<String, Object> all = new LinkedHashMap<>();
        all.put("home", box.home);
        all.put("rides", new ArrayList<Object>(done));
        sent.edit().putString(CHARTS, Json.stringify(all)).apply();
    }

    private static Object plain(Object value) {
        if (value == JSONObject.NULL) return null;
        if (!(value instanceof JSONArray)) return value;
        List<Long> out = new ArrayList<>();
        for (int i = 0; i < ((JSONArray)value).length(); i++) out.add(((JSONArray)value).optLong(i, -1));
        return out;
    }

    private void save() { sent.edit().putString(SENT, box.encode()).commit(); }

    private boolean quiet(Line l) {
        try { return onMain(() -> l == line && !busy()); } catch (Exception stopped) { return false; }
    }

    /** The newest picture of everybody, in or out. One that doesn't work out holds up nobody else's: the first failure, or null. */
    private IOException pictures(Line l, HomeClient client) throws Exception {
        IOException failed = null;
        for (Map.Entry<String, HomeAnswer.Person> e : here.entrySet()) {
            if (!quiet(l)) break;
            try { picture(l, client, e.getKey(), e.getValue()); }
            catch (IOException first) { if (failed == null) failed = first; }
        }
        return failed;
    }

    private void picture(Line l, HomeClient client, String rider, HomeAnswer.Person person) throws Exception {
        PhotoRecords.Stored there = person.picture, mine = RiderPhotos.index(app).get(rider);
        switch (PhotoRecords.exchange(there, mine)) {
            case TAKE:
                if (there.changeTag.equals(kept.getString(ODD + rider, ""))) return; // it can't be drawn: no use in asking for it again
                Map<?, ?> photo = client.photo(person.key);
                byte[] jpeg;
                try { jpeg = Base64.getDecoder().decode(String.valueOf(photo.get("jpeg"))); } catch (IllegalArgumentException odd) { jpeg = new byte[0]; }
                if (!quiet(l)) return; // disconnected meanwhile, or somebody began to ride: next time
                Long at = Json.whole(photo.get("updatedAt"));
                String tag = String.valueOf(photo.get("etag"));
                if (at == null || !drawable(jpeg, tag)) { remember(l, e -> e.putString(ODD + rider, tag)); return; }
                RiderPhotos.store(app, rider, jpeg, new PhotoRecords.Photo(rider, PhotoRecords.HOME, tag, "", at, false));
                main.post(this::tell); // the rides may still take a while
                break;
            case REMOVE:
                RiderPhotos.remove(app, rider, new PhotoRecords.Photo(rider, PhotoRecords.HOME, "", "", there.updatedAt, true));
                main.post(this::tell);
                break;
            case GIVE:
                if (PhotoRecords.gave(kept.getLong(GIVEN + rider, 0), kept.getLong(KEPT + rider, 0), there, mine)) return;
                byte[] own = mine.removed ? null : RiderPhotos.jpeg(app, rider, PICTURE);
                if (own == null && !mine.removed) return; // gone this very moment, or nothing Android can make smaller
                long has;
                try { has = client.photo(person.key, own, mine.updatedAt); }
                catch (HomeClient.Refused no) {
                    if (no.status != 400 && no.status != 404 && no.status != 413) throw no; // it may take it later
                    has = there == null ? 0 : there.updatedAt;
                }
                long after = has;
                remember(l, e -> e.putLong(GIVEN + rider, mine.updatedAt).putLong(KEPT + rider, after));
                break;
            default:
        }
    }

    private void remember(Line l, Consumer<SharedPreferences.Editor> what) throws Exception {
        onMain(() -> { if (l == line) { SharedPreferences.Editor edit = kept.edit(); what.accept(edit); edit.apply(); } return null; });
    }

    /** Whether it came whole and Android can draw all of it. If not, the picture this bike has is the better one. */
    private static boolean drawable(byte[] jpeg, String tag) { return PhotoRecords.sound(jpeg, tag) && RiderPhotos.draws(jpeg); }

    /** On the main thread, which owns everything here. The worker waits for it, never the other way round. */
    private <T> T onMain(Callable<T> what) throws Exception {
        FutureTask<T> task = new FutureTask<>(what);
        main.post(task);
        try { return task.get(); }
        catch (ExecutionException e) { throw e.getCause() instanceof Exception ? (Exception)e.getCause() : e; }
    }
}
