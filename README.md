# SE-NAV V1 — Android Walking & Driving Navigation

**ระบบนำทางบนโทรศัพท์ Android สำหรับการเดินและการขับรถ**

SE-NAV V1 เป็นมินิโปรเจกต์ Flutter ที่รวมการค้นหาจุดหมาย การดูเส้นทาง
และการนำทางสองรูปแบบไว้ในแอปเดียว โหมด WALK แสดงกล้องพร้อมลูกศร 2D
และ Mini Map ส่วนโหมด DRIVE ใช้แผนที่เต็มหน้าจอพร้อมคำแนะนำเลี้ยวและเสียงภาษาไทย

SE-NAV V1 is a Flutter Android navigation prototype. Search for a destination,
preview a walking or driving route, follow live guidance, reroute when off-route,
and finish navigation after arrival. This is an audited source snapshot; local
credentials, private recordings and academic reports are excluded.

## Screenshots / ภาพหน้าจอ

<p>
  <img src="screenshots/01-home.jpg" width="250" alt="หน้าแรก">
  <img src="screenshots/02-search-map.jpg" width="250" alt="ค้นหาสถานที่">
  <img src="screenshots/03-turn-by-turn-a.jpg" width="250" alt="นำทางทีละเลี้ยว">
</p>

แผนที่ถูกปิดไว้เพื่อความเป็นส่วนตัว

## My role / บทบาทของฉัน (ทีม 2 คน)

- ออกแบบโหมดนำทางเดินและขับรถ การคำนวณเส้นทางใหม่ ลูกศรซ้อนบนภาพกล้อง และเสียงนำทางภาษาไทย
- ออกแบบ Backend API ที่มีการป้องกัน
- ทดสอบแอปและแก้ส่วนที่ทดสอบไม่ผ่าน


## Objectives / วัตถุประสงค์

- รวมการค้นหาจุดหมายและการนำทาง WALK/DRIVE ในหน้าจอที่ใช้งานต่อเนื่องกัน
- ใช้ตำแหน่งและเส้นทางจริงเพื่อแสดงความคืบหน้า ระยะคงเหลือและคำแนะนำจุดเลี้ยว
- แสดงกล้องร่วมกับลูกศร 2D สำหรับการเดิน และแผนที่พร้อม TTS สำหรับการขับรถ
- แยกการเรียก Google Routes ไว้ใน backend โดยตรวจ Firebase App Check ก่อนเรียก API

## Features / ความสามารถ

| Area | Current V1 behavior |
| --- | --- |
| Search & preview | Native Places SDK (New), destination selection, WALK/DRIVE mode, distance and estimated duration |
| WALK | Flutter Camera, live 2D directional overlay, Google Maps Mini Map; no world-anchored 3D claim |
| DRIVE | Full-screen map, vehicle-follow camera and smoothed heading, explore/recenter, maneuver banner, draggable details sheet |
| Session | Projection onto route geometry, progress/remaining distance, near-arrival and confirmed arrival |
| Reroute | Mode-preserving requests and route replacement without reopening, cooldown/in-flight guards, retry/error state |
| DRIVE voice | On-device Thai TTS at maneuver stages, stale-speech cancellation, near-arrival/arrival and stop on End |
| Security | Firebase Core + Android debug App Check, HTTPS proxy, sanitized errors, backend verification and ADC |

V1 opens Home directly. Login, Indoor/QR navigation and Unity integration are not
part of the current app. Existing `campus_*` filenames remain to avoid a broad
rename; the UI supports general navigation.

## Architecture / สถาปัตยกรรม

```mermaid
flowchart LR
  Sensors[Android location + heading] --> Session[Flutter navigation session]
  Places[Native Places SDK New] --> Preview[Search and route preview]
  Preview --> Session
  AppCheck[Firebase App Check] --> Transport[Flutter Routes transport]
  Preview --> Transport
  Session -->|reroute| Transport
  Transport -->|HTTPS + X-Firebase-AppCheck| Proxy[Flask Routes proxy]
  Proxy -->|verified request + ADC| Routes[Google Routes API]
  Routes --> Proxy
  Proxy --> Transport
  Transport --> Session
  Session --> Walk[WALK camera + 2D + Mini Map]
  Session --> Drive[DRIVE map + maneuver UI]
  Drive --> Voice[On-device Thai TTS]
```

Google Routes returns geometry, distance and duration. Maneuver detection uses
polyline geometry and session progress locally; V1 does not request Google's
route-step instructions or promise street-name guidance. App Check attests an
installation; it is not user authentication and does not replace Cloud Run IAM
or deployment abuse controls.

## Technology stack / เทคโนโลยี

| Component | Snapshot configuration |
| --- | --- |
| Flutter / Dart | Dart constraint `^3.12.2`; use compatible Flutter stable and committed `pubspec.lock` |
| Maps / location | google_maps_flutter 2.18.0, geolocator 14.0.3, flutter_compass 0.8.1 |
| Camera / voice | camera 0.12.1, flutter_tts 4.2.5 |
| App / transport | go_router 17.4.0, http 1.6.0, shared_preferences 2.5.5, path_provider 2.1.6 |
| Firebase | firebase_core 4.14.0, firebase_app_check 0.4.7; no Firebase Auth flow |
| Native Places | Places SDK for Android (New) 5.3.0 |
| Android | minSdk 29, compileSdk/targetSdk 36, Java/Kotlin target 17 |
| Build | AGP 9.0.1, Gradle 9.1.0, Kotlin plugin 2.3.20, NDK 27.2.12479018 |
| Config plugins | Secrets Gradle Plugin 2.0.1, Google Services plugin 4.5.0 |
| Backend | Python 3.12, Flask 3.1.3, google-maps-routing 0.11.1, firebase-admin 7.5.0, Gunicorn 26.2.0 |

Flutter package versions are pinned by `pubspec.lock`. Do not upgrade toolchains
just to suppress warnings. ARCore SDK 1.45.0 is retained as dormant development
code, independent of the removed Unity system.

## Installation & configuration / การติดตั้ง

1. Install Flutter stable with Dart satisfying `^3.12.2`, Android SDK/API 36,
   Android platform/build tools, the configured NDK and JDK 17. Check `flutter doctor -v`.
2. Clone and install packages:

   ```powershell
   git clone https://github.com/Nattasith0/SE-NAV.git
   cd SE-NAV
   flutter pub get
   ```

3. Register **your own** Firebase Android app for package `com.senav.se_nav_ar`.
   Download `google-services.json` to `android/app/google-services.json`.
   It is intentionally ignored and not supplied in the repository.
4. Copy `android/local.properties.example` to `android/local.properties` and set
   Android/Flutter SDK paths, `MAPS_API_KEY` and `PLACES_API_KEY` locally. Enable
   Maps SDK for Android and Places API (New) with billing in your Google project.
   Restrict keys to the Android package, signing certificate and required APIs.
   Do not copy keys into Dart, Gradle source or the manifest.
5. Copy `config/debug.example.json` to `config/debug.local.json`. Replace
   `SE_NAV_ROUTES_PROXY_URL` with your deployed HTTPS proxy **origin**, without
   endpoint paths, queries or credentials. The client adds `/v1/routes/walk` or
   `/v1/routes/drive` according to mode.
6. Register the debug installation's App Check secret privately in your Firebase
   Console. See [configuration details](docs/configuration.md).

ไม่มี Routes API key หรือ App Check token ให้กรอกใน Dart defines แอปขอ token
จาก SDK และส่ง header `X-Firebase-AppCheck` ส่วน backend เรียก Routes ผ่าน ADC
อย่าใส่ App Check debug secret ลงไฟล์ config หรือส่งให้ผู้อื่น

Templates contain no usable credentials. A plain `flutter run` does not read
the local define file automatically. Without a configured proxy URL, route
requests are intentionally unavailable. Backend IAM/App Check must also be
configured; knowing the URL alone does not grant access.

## Run, test & build / คำสั่งใช้งาน

Connect an Android phone with USB debugging enabled (Android 10/API 29 or later).
Grant foreground location permission; WALK also needs camera permission.

```powershell
flutter run --debug --dart-define-from-file=config/debug.local.json
flutter analyze
flutter test --concurrency=1
flutter build apk --debug --dart-define-from-file=config/debug.local.json
```

In VS Code, select **SE-NAV Android Debug (local config)** and press F5 after
one-time setup. Stop and rerun after changing compile-time defines. The APK is
generated at `build/app/outputs/flutter-apk/app-debug.apk`; do not commit or
publicly distribute an APK containing another project's configuration.

Backend tests use mocks and require no live App Check token or Routes request:

```powershell
cd backend/routes_proxy
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m unittest discover -s tests -v
```

See [proxy documentation](backend/routes_proxy/README.md) for the contract and
container. This repository does not deploy Firebase or Cloud Run automatically.

### Snapshot validation

The publication snapshot was checked on Windows with Flutter 3.47.4 / Dart
3.13.3 and JDK 17: `flutter analyze` passed, all 243 Flutter tests passed, and
the configured debug APK build passed. The 41 mocked backend tests also passed
using Python 3.11; the container targets Python 3.12. The build reports the
existing NDK 27.2 versus plugin-required 28.2 warning; no NDK/version change was
made. These checks do not establish physical-device or field-test accuracy.

## Source map / ไฟล์สำคัญ

| Path | Purpose |
| --- | --- |
| `lib/main.dart`, `lib/app/` | Firebase startup, application/router |
| `lib/features/home/`, `lib/features/settings/` | Home and settings |
| `lib/features/campus_navigation/data/` | Location, Places, route transport/models, polyline decoding, TTS |
| `lib/features/campus_navigation/presentation/campus_navigation_screen.dart` | Search, preview and WALK/DRIVE launch |
| `campus_navigation_session_controller.dart`, `campus_reroute_controller.dart` | Progress, arrival and reroute |
| `campus_ar_navigation_screen.dart`, `campus_ar_direction_controller.dart`, `campus_camera_mini_map.dart` | Active WALK camera/2D/Mini Map |
| `drive_navigation_screen.dart`, `drive_navigation_controller.dart`, `drive_voice_guidance_controller.dart` | DRIVE map/maneuvers and speech |
| `android/app/src/main/kotlin/com/senav/se_nav_ar/` | Native Places bridge and preserved ARCore renderer |
| `backend/routes_proxy/`, `test/` | Proxy and automated tests |
| `assets/icon/` | Launcher icon source |

## Limitations & future development / ข้อจำกัด

- Academic V1 prototype, not a safety-certified product. Follow road rules and
  surroundings; configure the device before moving.
- GPS/heading can drift indoors, near buildings or while stationary. Automated
  tests do not prove field accuracy or coverage of every intersection.
- WALK is a camera-based **2D overlay**, not 3D world-anchored AR. Native
  ARCore/Geospatial and developer Floor 4/GPS experiments are retained but not
  normal V1 features. Unity exports and Indoor/QR flows are excluded.
- DRIVE uses traffic-unaware route requests. ETA is an estimate; live traffic,
  Google's maneuver steps and street-name guidance are absent.
- Thai TTS requires a working local Android engine/voice. Navigation can continue
  when speech is unavailable.
- Production/release App Check activation is **not completed**. Configure and
  validate Play Integrity and production signing before a production rollout.
  Current release signing still uses prototype debug configuration; this source
  snapshot is for debug development/demo.
- No app-ID allowlist, per-user authorization, replay protection or application
  rate limiter is implemented in the proxy. Review IAM, quotas, billing and abuse
  controls for your deployment; App Check verification is retained.
- Future work includes validated production security/signing, more field tests,
  route-step instructions, accessibility and separately developed 3D.

## Privacy & publication / ข้อมูลที่ไม่เผยแพร่

Local config/API keys, Firebase configuration, App Check secrets, signing files,
GPS recordings, videos, generated APKs/caches, academic reports and original
Git objects are excluded. Screenshots are omitted to avoid exposing destinations
or location history. The original working repository is preserved separately.

## Official documentation

- [Flutter setup](https://docs.flutter.dev/install)
- [Google Maps for Flutter](https://developers.google.com/maps/flutter-package/config)
- [Places SDK for Android](https://developers.google.com/maps/documentation/places/android-sdk/start)
- [Firebase App Check for Flutter](https://firebase.google.com/docs/app-check/flutter/default-providers)
- [App Check debug provider](https://firebase.google.com/docs/app-check/flutter/debug-provider)
- [Custom backend App Check](https://firebase.google.com/docs/app-check/custom-resource-backend)
- [Google Routes API](https://developers.google.com/maps/documentation/routes)
