package app.homegym.bike;

/** What the app's pictures show. A build may have a picture for each ({@link Extras#picture}); otherwise {@link Scenery} draws it. */
enum Scene {
    RIDE("ride"),SHOW("ride"),TRACK("cities"),TOWERS("mountains"),STUDIO("night"),ROOM("cities"),BARS("ride"),
    MOUNTAINS("mountains"),CITIES("cities"),COAST("coast"),FOREST("forest"),NIGHT("night");
    /** What {@link Scenery} draws for it. */
    final String drawn;
    Scene(String drawn){this.drawn=drawn;}
}
