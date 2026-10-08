pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()

            file("local.properties")
                .inputStream()
                .use {
                    properties.load(it)
                }

            val path =
                properties.getProperty(
                    "flutter.sdk",
                )

            require(path != null) {
                "flutter.sdk not set in local.properties"
            }

            path
        }

    includeBuild(
        "$flutterSdkPath/packages/flutter_tools/gradle",
    )

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"

    id("com.android.application") version "9.0.1" apply false
    id("com.android.library") version "9.0.1" apply false

    id("org.jetbrains.kotlin.android") version "2.3.20" apply false
    id("com.google.android.libraries.mapsplatform.secrets-gradle-plugin") version "2.0.1" apply false
    id("com.google.gms.google-services") version "4.5.0" apply false
}

dependencyResolutionManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()

            file("local.properties")
                .inputStream()
                .use {
                    properties.load(it)
                }

            val path =
                properties.getProperty(
                    "flutter.sdk",
                )

            require(path != null) {
                "flutter.sdk not set in local.properties"
            }

            path
        }

    repositoriesMode.set(
        RepositoriesMode.PREFER_SETTINGS,
    )

    repositories {
        google()
        mavenCentral()

        // Flutter engine artifacts used by the app
        // and Flutter plugins.
        maven {
            url = uri(
                "$flutterSdkPath/bin/cache/artifacts/engine/android",
            )
        }

        // Flutter's official Android artifact repository.
        maven {
            url = uri(
                "https://storage.googleapis.com/download.flutter.io",
            )
        }

    }
}

include(":app")
