# Parts by other people

| Part | Where | License |
| --- | --- | --- |
| Inter and Inter Display | `trainer-app/app/src/main/assets/` | SIL Open Font License 1.1, `OFL-Inter.txt` |
| Hanken Grotesk | same folder | SIL Open Font License 1.1, `OFL-HankenGrotesk.txt` |
| League Gothic | same folder | SIL Open Font License 1.1, `OFL-LeagueGothic.txt` |
| Instrument Serif | same folder | SIL Open Font License 1.1, `OFL-InstrumentSerif.txt` |
| Inter and Inter Display | `bike/ride-together/src/main/res/font/` | SIL Open Font License 1.1, `bike/ride-together/src/main/assets/OFL-Inter.txt` |
| Barlow and Barlow Condensed | `phone/Shared/Fonts/` | SIL Open Font License 1.1, `OFL.txt` |
| Hanken Grotesk | same folder | SIL Open Font License 1.1, `OFL-HankenGrotesk.txt` |
| League Gothic | same folder | SIL Open Font License 1.1, `OFL-LeagueGothic.txt` |
| Gradle wrapper | `gradle/wrapper/` and `gradlew` in `trainer-app/` and `bike/app/` | Apache License 2.0 |

The bike app is built with [GeckoView](https://mozilla.github.io/geckoview/) (Mozilla Public License 2.0), Firefox's engine. Gradle downloads it, together with the libraries it
needs from Google (AndroidX, Apache License 2.0, and Google Play services, under Google's own terms). They end up in the app and aren't part of this repository.

The ready-made bike app under Releases contains them, unchanged except for Firefox's crash uploader, which is left out: GeckoView 158.0
([source code](https://hg.mozilla.org/releases/mozilla-release/rev/48a735cc74a7e6d730f9bf59c3de58f750287a23)), with parts under the LGPL such as FFmpeg's decoders; AndroidX, Media3,
Guava, Kotlin, SnakeYAML and JSpecify (Apache License 2.0); and Google Play services. Firefox's own list of licenses is in the app, in `assets/omni.ja` under
`chrome/toolkit/content/global/license.html`.

The pictures of the rides and of the coach in `phone/iPhone/Assets.xcassets/` were made for this app with an image generator.

Used for building or testing, not included: Android Gradle plugin and SDK, JUnit 4 (EPL 1.0), Hamcrest (BSD), JSON-java (public domain).

Used by the optional music part, not included: [shairport-sync](https://github.com/mikebrady/shairport-sync),
[nqptp](https://github.com/mikebrady/nqptp). Lyrics come from [lrclib.net](https://lrclib.net) while the music plays; none are stored here.

The posts to friends in other homes, a part that is turned off for now, follow the format of Swocial in [swonal-ui](https://github.com/brombomb/swonal-ui) (MIT). Its code isn't included. The signatures follow
[BIP 340](https://github.com/bitcoin/bips/blob/master/bip-0340.mediawiki).

Trademarks belong to their owners. AirPlay is a trademark of Apple Inc. Tonal is a trademark of Tonal Systems, Inc. Peloton and Bike+ are trademarks of Peloton Interactive, Inc.
