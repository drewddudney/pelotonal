# Parts by other people

| Part | Where | License |
| --- | --- | --- |
| Inter and Inter Display | `trainer-app/app/src/main/assets/` | SIL Open Font License 1.1, `OFL-Inter.txt` |
| Hanken Grotesk | same folder | SIL Open Font License 1.1, `OFL-HankenGrotesk.txt` |
| League Gothic | same folder | SIL Open Font License 1.1, `OFL-LeagueGothic.txt` |
| Instrument Serif | same folder | SIL Open Font License 1.1, `OFL-InstrumentSerif.txt` |
| Barlow and Barlow Condensed | `bike-app/app/src/main/res/font/` | SIL Open Font License 1.1, `bike-app/app/src/main/assets/OFL-Barlow.txt` |
| Gradle wrapper | `gradle/wrapper/` and `gradlew` in `trainer-app/` and `bike-app/` | Apache License 2.0 |

The bike app is built with [GeckoView](https://mozilla.github.io/geckoview/) (Mozilla Public License 2.0), Firefox's engine. Gradle downloads it, together with the libraries it
needs from Google (AndroidX, Apache License 2.0, and Google Play services, under Google's own terms). They end up in the app you build and aren't part of this repository.

Used for building or testing, not included: Android Gradle plugin and SDK, JUnit 4 (EPL 1.0), Hamcrest (BSD), JSON-java (public domain).

Used by the optional music part, not included: [shairport-sync](https://github.com/mikebrady/shairport-sync),
[nqptp](https://github.com/mikebrady/nqptp). Lyrics come from [lrclib.net](https://lrclib.net) while the music plays; none are stored here.

Trademarks belong to their owners. AirPlay is a trademark of Apple Inc. Tonal is a trademark of Tonal Systems, Inc. Peloton and Bike+ are trademarks of Peloton Interactive, Inc.
