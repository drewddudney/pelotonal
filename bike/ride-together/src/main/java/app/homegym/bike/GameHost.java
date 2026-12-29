package app.homegym.bike;

/** What the ride service needs to know of a game ({@link Extras}). Auto's commands stay with the service. */
interface GameHost {
    void prepare();
    void stop();
    /** A game is running that this service feeds. */
    boolean hasSession();
    /** Its track gives Auto a range to follow. */
    boolean hasTrack(long now);
    /** That range is fresh. */
    boolean resistanceReady();
}
