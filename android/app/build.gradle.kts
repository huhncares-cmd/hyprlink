import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties().apply {
    val propsFile = rootProject.file("key.properties")
    if (propsFile.exists()) {
        propsFile.inputStream().use { load(it) }
    }
}

android {
    namespace = "dev.matjeschk.hyprlink"
    compileSdk = flutter.compileSdkVersion
    // Pinned, not flutter.ndkVersion: AGP strips libapp.so/libflutter.so with this NDK, so it
    // changes the APK bytes. F-Droid's reproducible-build check only matches when its recipe
    // uses the same NDK (`ndk:` there); test/release_metadata_test.dart keeps both in sync.
    ndkVersion = "28.2.13676358"

    // Exclude Google Play encrypted DependencyInfoBlock (required for F-Droid reproducible builds).
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "dev.matjeschk.hyprlink"
        minSdk = 30
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Compress libflutter.so/libapp.so in the APK: about 29 instead of 58 MB to download on every
    // update. Android unpacks them once while installing; the start time stays the same.
    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    signingConfigs {
        if (keystoreProperties.getProperty("storeFile") != null) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("release")
        }
        debug {
            // With the release key at hand (android/key.properties, never in git) a debug build gets
            // the same signature, so it and the official APKs can replace each other on a phone.
            signingConfigs.findByName("release")?.let { signingConfig = it }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Camera + QR decoding (Apache-2.0) — no Google Play Services / MLKit.
    implementation("androidx.camera:camera-camera2:1.4.1")
    implementation("androidx.camera:camera-lifecycle:1.4.1")
    implementation("androidx.camera:camera-view:1.4.1")
    implementation("com.google.zxing:core:3.5.3")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
