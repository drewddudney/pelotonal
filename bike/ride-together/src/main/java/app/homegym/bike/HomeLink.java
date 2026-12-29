package app.homegym.bike;

import java.io.IOException;
import java.security.cert.CertPathValidatorException;
import java.security.cert.CertificateException;
import javax.net.ssl.SSLPeerUnverifiedException;

/** How the bike's line to the home's server stands: its words, and when to ask again. */
final class HomeLink {
    private HomeLink() {}

    enum State {
        /** Never connected, or disconnected here. */
        NONE,
        /** The server ended it: only a new code helps. */
        ENDED,
        /** Something answers there, with a certificate that neither this bike nor its riders trust. */
        UNTRUSTED,
        /** It knows this bike, but only as the apps from before My Gym spoke. */
        OLDER,
        AWAY,
        /** It answers, but doesn't say which of its people is which rider of this bike. */
        UNMATCHED,
        HERE;

        /** Something is missing, which is said in gold. */
        boolean trouble() { return this != NONE && this != HERE; }
    }

    /** While somebody rides nothing is asked; so often the bike looks whether they're done. */
    static final long RIDING = 15_000;
    private static final long REST = 300_000;

    static State state(boolean connected, boolean ended, boolean untrusted, boolean away, boolean matched) {
        if (untrusted) return State.UNTRUSTED;
        if (!connected) return ended ? State.ENDED : State.NONE;
        return away ? State.AWAY : matched ? State.HERE : State.UNMATCHED;
    }

    /** @param ago how long ago the server answered ("2 h ago"), or null when that's no use */
    static String words(State state, String ago) {
        switch (state) {
            case NONE: return "Not connected";
            case ENDED: return "Connect again";
            case UNTRUSTED: return "Certificate not trusted";
            case OLDER: return "Needs an update";
            case AWAY: return ago == null ? "Doesn’t answer" : "Last seen " + ago;
            case UNMATCHED: return "Nobody matched";
            default: return "Connected";
        }
    }

    /**
     * What {@link #words} leave open, or "". {@code waits}: it answers, but not everything got there. {@code lone}: only so many
     * rides didn't, because it doesn't take them. {@code twice}: another bike is there, which has them. It may be this one's
     * older entry; the bike can't know.
     */
    static String more(State state, boolean waits, int lone, boolean twice) {
        if (state == State.UNMATCHED) return "My Gym doesn’t say who rides here";
        if (state == State.HERE && twice) return "Is this bike here twice? Remove the older one in My Gym.";
        if (state == State.HERE && !waits && lone > 0) return lone == 1 ? "1 ride is only on this bike" : lone + " rides are only on this bike";
        return state == State.AWAY || state == State.OLDER || state == State.UNTRUSTED || state == State.HERE && waits ? "Your rides wait on this bike" : "";
    }

    /** Where the code comes from. {@code before}: this bike was connected once and may still stand in the gym; added again, it would be there twice. */
    static String ask(State state, boolean before) {
        if (state == State.ENDED) return "This bike isn’t in My Gym any more. Get a new code there.";
        return before ? "Open this bike in My Gym on your phone, tap New Code and type it here." : "Open My Gym on your phone, add this bike and type its code here.";
    }

    /** Why a code didn't connect this bike. */
    static String why(Exception error) {
        int status = error instanceof HomeClient.Refused ? ((HomeClient.Refused)error).status : 0;
        if (status == 400 || status == 401) return "That code is wrong or has expired";
        if (status == 409) return "That code is for another machine";
        if (status == 503) return "My Gym isn’t ready yet. Try again in a minute.";
        if (status != 0) return "My Gym refused this bike (" + status + ")";
        if (error instanceof IllegalArgumentException) return "This version of Pelotonal doesn’t understand My Gym";
        if (untrusted(error)) return words(State.UNTRUSTED, null);
        return error instanceof IOException ? "My Gym doesn’t answer" : "This bike couldn’t save the connection. Try again.";
    }

    /** What a server from before My Gym says to a bike it knows. {@code answered}: it was a newer one once, and this is something else. */
    static boolean older(Throwable error, boolean answered) {
        return !answered && error instanceof HomeClient.Refused && ((HomeClient.Refused)error).status == 403;
    }

    /** Until the next time, after so many in a row that failed. */
    static long rest(int failures) { return failures == 0 ? REST : Math.min(REST, 15_000L << Math.min(failures - 1, 8)); }

    /** Whether it failed because the certificate isn't one this app trusts for that address. */
    static boolean untrusted(Throwable error) {
        for (Throwable e = error; e != null; e = e.getCause() == e ? null : e.getCause())
            if (e instanceof CertificateException || e instanceof CertPathValidatorException || e instanceof SSLPeerUnverifiedException) return true;
        return false;
    }
}
