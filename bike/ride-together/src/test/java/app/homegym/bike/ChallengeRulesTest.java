package app.homegym.bike;

import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.time.*;
import java.util.*;
import java.util.regex.*;
import org.junit.After;
import org.junit.Test;
import static org.junit.Assert.*;

/** The same weeks and the same expected answers, to the word, as in the iPhone app's ChallengesTests. */
public class ChallengeRulesTest {
    @After public void home() { Homes.zone(); }

    @Test public void theSharedWeeksComeOutTheSame() throws Exception {
        Map<?, ?> file = (Map<?, ?>)Json.parse(new String(Files.readAllBytes(Paths.get("src/test/fixtures/challenges.json")), StandardCharsets.UTF_8));
        Matcher zone = Pattern.compile("weeks are ([A-Za-z_/]+)").matcher((String)file.get("about"));
        assertTrue(zone.find());
        HomeTime.use(zone.group(1));
        List<String> riders = new ArrayList<>();
        for (Object rider : (List<?>)file.get("riders")) riders.add((String)rider);
        Race race = new Race(Collections.singletonList(new Race.Rule(null, Leaderboard.Metric.POINTS, true)), riders, LocalDate.of(2026, 10, 12), false);
        List<?> cases = (List<?>)file.get("cases");
        assertTrue(cases.size() >= 10);
        for (Object item : cases) {
            Map<?, ?> one = (Map<?, ?>)item, expected = (Map<?, ?>)one.get("expect");
            Map<String, Object> got = run(one, riders, race);
            for (Object field : expected.keySet())
                assertEquals(one.get("name") + ": " + field, Json.stringify(sorted(expected.get(field))), Json.stringify(sorted(got.get(field))));
        }
    }

    private static Map<String, Object> run(Map<?, ?> one, List<String> riders, Race race) {
        List<ChallengeRules.Ride> rides = new ArrayList<>();
        for (Object item : (List<?>)one.get("rides")) {
            Map<?, ?> r = (Map<?, ?>)item;
            long[] zones = null;
            if (r.get("zoneMs") != null) zones = ((List<?>)r.get("zoneMs")).stream().mapToLong(ms -> (Long)ms).toArray();
            rides.add(new ChallengeRules.Ride((String)r.get("id"), (String)r.get("rider"), (String)r.get("mode"), (Long)r.get("durationMs"), (Long)r.get("measuredMs"),
                    ((Number)r.get("distanceMeters")).doubleValue(), Instant.parse((String)r.get("completedAt")).toEpochMilli(), zones, Boolean.TRUE.equals(r.get("qa"))));
        }
        LocalDate monday = LocalDate.parse((String)one.get("monday"));
        long now = Instant.parse((String)one.get("now")).toEpochMilli();
        boolean samples = Boolean.TRUE.equals(one.get("includeSamples"));
        String[] types = one.get("types") == null ? null : ((List<?>)one.get("types")).toArray(new String[0]);

        Map<String, Object> out = new HashMap<>();
        // A week of before the challenges has none: what asks for one goes by the race.
        ChallengeRules.Result week = race.challenges(monday) ? ChallengeRules.result(monday, rides, riders, now, samples, types) : ChallengeRules.current(rides, riders, now, race, samples);
        out.put("week", week.week.id);
        out.put("startMs", week.week.startMs);
        out.put("endMs", week.week.endMs);
        List<Object> challenges = new ArrayList<>(), progress = new ArrayList<>(), rewards = new ArrayList<>(), notes = new ArrayList<>(), weeks = new ArrayList<>();
        for (ChallengeRules.Challenge c : week.week.challenges)
            challenges.add(row("id", c.id, "slot", c.slot, "type", c.type, "kind", c.kind, "title", c.title, "detail", c.detail, "target", c.target, "targets", c.targets, "baselines", c.baselines));
        for (ChallengeRules.Progress p : week.progress)
            progress.add(row("id", p.challenge.id, "values", p.values, "relative", p.relative, "combined", p.combined, "status", p.status, "leader", p.leader,
                    "winner", p.winner, "doneAt", p.doneAt, "line", p.line, "state", p.state, "percent", (long)p.percent));
        for (ChallengeRules.Reward r : week.rewards) rewards.add(row("id", r.id, "rider", r.rider, "bonus", r.bonus, "at", r.at));
        if (race.challenges(monday)) for (ChallengeRules.Note n : ChallengeRules.notes(monday, rides, riders, now, race, samples, types))
            notes.add(row("recordName", n.recordName, "rider", n.rider, "title", n.title, "body", n.body, "at", n.at, "rideId", n.rideId));
        Map<String, Object> bonus = new HashMap<>();
        if (one.get("months") != null) for (Object month : (List<?>)one.get("months"))
            bonus.put((String)month, ChallengeRules.bonus(rides, riders, YearMonth.parse((String)month), now, race, samples));
        List<ChallengeRules.Result> past = ChallengeRules.past(rides, riders, now, 12, race, samples);
        for (ChallengeRules.Result w : past) {
            List<Object> states = new ArrayList<>();
            for (ChallengeRules.Progress p : w.progress) states.add(p.challenge.type + " " + p.status + (p.winner.isEmpty() ? "" : " " + p.winner));
            weeks.add(row("week", w.week.id, "states", states));
        }
        ChallengeRules.Record record = ChallengeRules.record(past, riders);
        Map<String, Object> wins = new HashMap<>();
        record.wins.forEach((rider, won) -> wins.put(rider, (long)won));
        out.put("challenges", challenges);
        out.put("progress", progress);
        out.put("rewards", rewards);
        out.put("notes", notes);
        out.put("bonus", bonus);
        out.put("past", weeks);
        out.put("record", row("wins", wins, "ties", (long)record.ties, "coopDone", (long)record.coopDone, "coopTotal", (long)record.coopTotal));
        return out;
    }
    private static Map<String, Object> row(Object... pairs) {
        Map<String, Object> out = new HashMap<>();
        for (int i = 0; i < pairs.length; i += 2) out.put((String)pairs[i], pairs[i + 1]);
        return out;
    }
    /** Without an order of the fields. */
    private static Object sorted(Object value) {
        if (value instanceof Map) {
            Map<String, Object> out = new TreeMap<>();
            ((Map<?, ?>)value).forEach((key, part) -> out.put((String)key, sorted(part)));
            return out;
        }
        if (!(value instanceof List)) return value;
        List<Object> out = new ArrayList<>();
        for (Object part : (List<?>)value) out.add(sorted(part));
        return out;
    }
}
