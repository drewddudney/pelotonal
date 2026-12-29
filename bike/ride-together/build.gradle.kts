plugins {
    alias(libs.plugins.android.library)
}

fun property(name: String): String? = providers.gradleProperty(name).orNull

/** For the emulator: made-up readings, a test clip, no private files. */
val rideQa = property("rideQa") == "true"
/**
 * What only this home's build brings along (Extras): games, its class library, pictures without a licence for others. The app
 * works without the folder.
 */
val extras = property("rideExtras") != "false" && file("src/household/java").isDirectory
/** This home's own files, never in git: src/private/assets (its people and race, household.json) and its class library's authority. */
val private = property("ridePrivate") != "false"
val libraryAuthority = extras && private && file("src/household/net/raw/ride_library_ca.pem").isFile
/** A household.json for this build instead of the private one: household.example.json, for a look with made-up people. */
val seed = property("rideSeed")

// Another host than the engine's keeps its own build folder.
property("rideBuildDir")?.let { layout.buildDirectory = file(it) }

val generatedFlags = layout.buildDirectory.dir("generated/ride-flags")
val generateRideFlags = tasks.register("generateRideFlags") {
    val lines = listOf(
        "boolean QA = $rideQa",
        "int PREVIEW_RESOURCE = " + if (rideQa) "R.raw.player_check" else "0",
        "int LIBRARY_CERT = " + if (libraryAuthority) "R.raw.ride_library_ca" else "0",
        "Extras EXTRAS = " + if (extras) "new HouseholdExtras()" else "Extras.NONE",
    )
    inputs.property("lines", lines)
    val output = generatedFlags.map { it.file("app/homegym/bike/BuildFlags.java") }
    outputs.dir(generatedFlags)
    doLast {
        val file = output.get().asFile
        file.parentFile.mkdirs()
        file.writeText("package app.homegym.bike; final class BuildFlags { " + lines.joinToString(" ") { "static final $it;" } + " }\n")
    }
}
val seedAssets = layout.buildDirectory.dir("generated/seed-assets")
val seedFile = tasks.register<Sync>("rideSeed") {
    if (seed != null) from(rootProject.file(seed)) { rename { "household.json" } }
    into(seedAssets)
}

extensions.configure<com.android.build.api.dsl.LibraryExtension> {
    namespace = "app.homegym.bike"
    compileSdk = 37
    compileSdkMinor = 2 // GeckoView 158 compiles against Android 37.2
    defaultConfig {
        minSdk = 29
        consumerProguardFiles("consumer-rules.pro")
        if (extras) consumerProguardFiles("src/household/consumer-rules.pro")
    }
    testOptions { unitTests.isReturnDefaultValues = true } // a logged warning is no failure
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets.getByName("main") {
        java.srcDir(generatedFlags.get().asFile)
        if (rideQa) res.srcDir("src/qa/res")
        if (seed != null) assets.srcDir(seedAssets.get().asFile)
        else if (private && !rideQa) assets.srcDir("src/private/assets")
    }
    // Over the app's own files, not beside them: where both have a file, the household's wins.
    if (extras) for (build in listOf("debug", "release")) sourceSets.getByName(build) {
        manifest.srcFile("src/household/AndroidManifest.xml")
        java.srcDir("src/household/java")
        res.srcDir("src/household/res")
        assets.srcDir("src/household/assets")
        if (libraryAuthority) res.srcDir("src/household/net")
    }
    if (extras) sourceSets.getByName("test") {
        java.srcDir("src/household/test/java")
        resources.srcDir("src/household/test/resources")
    }
}

tasks.named("preBuild").configure {
    dependsOn(generateRideFlags)
    if (seed != null) dependsOn(seedFile)
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    if (extras) implementation(fileTree("src/household/libs") { include("*.jar") })
    // Already in GeckoView's runtime. Use the same versions for its opt-in and the QA receivers.
    implementation("androidx.annotation:annotation-experimental:1.6.0")
    implementation("androidx.core:core:1.19.0")
    // Firefox's engine (arm64 only: the bike), so Watch, Scenic, Music and Well never depend on Peloton's WebView.
    implementation("org.mozilla.geckoview:geckoview-arm64-v8a:158.0.20261019185856")
}
