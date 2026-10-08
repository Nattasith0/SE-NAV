plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android plugin.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.android.libraries.mapsplatform.secrets-gradle-plugin")
    id("com.google.gms.google-services")
}

secrets {
    // Keep Flutter SDK/build settings out of generated secret fields.
    ignoreList.add("flutter\\..*")
}

android {
    namespace = "com.senav.se_nav_ar"

    compileSdk = 36
    ndkVersion = "27.2.12479018"

    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.senav.se_nav_ar"

        minSdk = 29
        targetSdk = 36

        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Keep the current Flutter prototype signing configuration.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

}

kotlin {
    compilerOptions {
        jvmTarget =
            org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.google.android.libraries.places:places:5.3.0")

    implementation("com.google.android.gms:play-services-auth:21.5.0")

    // Standalone Outdoor ARCore SDK; matches the previously bundled SDK version.
    implementation("com.google.ar:core:1.45.0")
}
