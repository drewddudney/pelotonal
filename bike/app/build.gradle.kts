import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.android.library) apply false
}

fun properties(path: String) = Properties().apply { file(path).takeIf { it.isFile }?.inputStream()?.use { load(it) } }

/** This build's own id and key, never in git (app.properties.example). */
val own = properties("app.properties")
val version = properties("../ride-together/version.properties")
/** Made-up readings and riders for the emulator, as an app beside the real one. */
val qa = providers.gradleProperty("rideQa").orNull == "true"
val key = own.getProperty("storeFile")?.let { file(it) }?.takeIf { it.isFile }

android {
    namespace = "app.homegym.bike.app" // the library's own name is app.homegym.bike in the published tree
    compileSdk = 37
    compileSdkMinor = 2 // GeckoView 158 compiles against Android 37.2
    defaultConfig {
        applicationId = (own.getProperty("applicationId") ?: "app.homegym.bike") + if (qa) ".qa" else ""
        minSdk = 29
        targetSdk = 29 // the bike runs Android 10
        versionCode = version.getProperty("versionCode").toInt()
        versionName = version.getProperty("versionName")
        ndk { abiFilters += "arm64-v8a" }
    }
    signingConfigs {
        if (key != null) create("release") {
            storeFile = key
            storePassword = own.getProperty("storePassword")
            keyAlias = own.getProperty("keyAlias")
            keyPassword = own.getProperty("keyPassword")
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            if (key != null) signingConfig = signingConfigs.getByName("release")
        }
    }
    dependenciesInfo { includeInApk = false }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    packaging {
        jniLibs {
            useLegacyPackaging = true
            excludes += "**/libcrashtools.so" // Firefox's crash uploader: nothing here loads it
        }
    }
    lint { disable += setOf("ExpiredTargetSdkVersion", "GradleDependency", "NewerVersionAvailable") }
}

dependencies {
    implementation(project(":ride-together"))
}
