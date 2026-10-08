# Local configuration / การตั้งค่าเฉพาะเครื่อง

Do not commit real keys, tokens, debug secrets, Firebase client configuration,
signing keys or machine-specific SDK paths. Templates are placeholders only.

## Android

Copy `android/local.properties.example` to `android/local.properties`, edit the
SDK paths and replace both key placeholders. `MAPS_API_KEY` feeds the single
manifest placeholder `com.google.android.geo.API_KEY`; `PLACES_API_KEY` feeds
`BuildConfig.PLACES_API_KEY` for native Places SDK (New) initialization.
The existing Secrets Gradle Plugin configuration is retained.

Download `google-services.json` for your Firebase Android registration with
package `com.senav.se_nav_ar` to `android/app/google-services.json`. The source
uses `Firebase.initializeApp()` with native configuration; there is no committed
`firebase_options.dart`. Use your own project configuration.

Use JDK 17 via `JAVA_HOME`/Android Studio or your local Flutter JDK configuration.
The original machine-specific `org.gradle.java.home` is intentionally omitted
from public Gradle properties. No SDK/toolchain version has been changed.

## Flutter Routes transport

Copy `config/debug.example.json` to `config/debug.local.json`, preserving an
existing local file. Fill only `SE_NAV_ROUTES_PROXY_URL` with the HTTPS origin
assigned to **your** proxy service. No paths, credentials, queries or fragments.
Google Routes credentials stay server-side; the client selects the endpoint.

| Value | Source and role |
| --- | --- |
| `MAPS_API_KEY` | Locally configured Android Maps key |
| `PLACES_API_KEY` | Separate locally configured Android Places key |
| `SE_NAV_ROUTES_PROXY_URL` | Non-secret proxy origin in ignored Dart define file |
| App Check debug secret | SDK installation secret registered privately in Firebase Console; never a Dart define |
| App Check token | Short-lived SDK result sent in `X-Firebase-AppCheck`; never manually stored |
| ADC | Backend runtime identity; do not add service-account JSON to source |

App Check does not satisfy Cloud Run IAM when an invocation identity is required.
The existing Flutter transport sends no Cloud Run bearer token. Configure your
deployment to match its mobile trust boundary without removing App Check
verification. This repository makes no cloud changes or assertions about a
particular deployment's IAM.

## Android debug App Check — one-time registration

1. Enable/register App Check for your own Firebase Android app.
2. Run `flutter run --debug --dart-define-from-file=config/debug.local.json`.
   Current Android debug startup activates `AndroidDebugProvider` only.
3. Read the SDK's `DebugAppCheckProvider` message locally in Logcat. Do not share
   that secret, capture it in public screenshots or save it to this repository.
4. Firebase Console → App Check → your Android app → Manage debug tokens.
   Register that installation secret with a device label.
5. Restart and request a route. Clearing app data/reinstalling/changing device
   may require a new registration. Do not fabricate tokens or disable checks.

`flutter run` without defines does not read VS Code launch configuration. In VS
Code, choose the local-config launch and F5. Defines need a full Stop/Run because
`String.fromEnvironment` is compile-time configuration.

## Release and dormant code

Release App Check activation and production signing remain future setup work.
Do not represent a debug build as a production release. Normal WALK passes
`force2d: true` and does not start ARCore. Developer flags `SE_NAV_OUTDOOR_3D`
and `SE_NAV_GPS_EXPERIMENT` are not required for V1 setup. Do not publish GPS
experiment recordings.
