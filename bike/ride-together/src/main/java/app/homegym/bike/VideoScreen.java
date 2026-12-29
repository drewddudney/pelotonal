package app.homegym.bike;

/** A screen that plays a video. */
interface VideoScreen {
    boolean videoPlaying();
    /** A class, which keeps the screen on for longer than a show does. */
    default boolean lesson(){return false;}
}
