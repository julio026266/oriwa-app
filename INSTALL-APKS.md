# Getting installable Oriwa APKs

Three apps ship as separate Android apps:

| App | Package id | Who uses it |
|-----|------------|-------------|
| **Oriwa Rides**   | `app.oriwa.oriwa_rides`   | passengers |
| **Oriwa Captain** | `app.oriwa.oriwa_captain` | drivers |
| **Oriwa Host**    | `app.oriwa.oriwa_host`    | admin / operations |

APKs are **built**, not shipped pre-compiled — a Flutter app has to be compiled
against the Android SDK. Pick whichever path is easiest for you.

> First decide the **backend URL** the apps will talk to. For real phones that is
> **not** `10.0.2.2` (that only works in the Android emulator). Use your computer's
> LAN IP with the phone on the same Wi-Fi (e.g. `http://192.168.1.50:4000`), or a
> deployed Oriwa Host (e.g. `https://api.oriwa.example`). Start the backend first:
> `cd oriwa-host && npm install && npm run seed && npm start`.

## Option A — GitHub Actions (no tools to install) ✅ recommended

1. Push this `oriwa/` folder to a GitHub repo (it must be the repo root, so
   `.github/workflows/build-apks.yml` sits at the top).
2. On GitHub: **Actions → Build Oriwa APKs → Run workflow**, enter your
   `host_url`, and run it.
3. When it finishes, open the run and download the three artifacts:
   `oriwa_rides-apk`, `oriwa_captain-apk`, `oriwa_host-apk`.
   (Pushing a tag like `v0.1.0` also builds them and attaches them to a Release.)

## Option B — build locally (needs Flutter + Android SDK)

Install Flutter (<https://docs.flutter.dev/get-started/install>) and an Android
SDK, then:

```bash
cd oriwa-mobile
./build_apks.sh http://192.168.1.50:4000     # your backend URL
# APKs appear in oriwa-mobile/apks/
```

To build just one:

```bash
cd oriwa-mobile/apps/oriwa_rides
flutter create --org app.oriwa --platforms=android --project-name oriwa_rides .
flutter pub get
flutter build apk --release --dart-define=ORIWA_HOST=http://192.168.1.50:4000
# build/app/outputs/flutter-apk/app-release.apk
```

## Install the APK on a phone (sideload)

1. Copy the `.apk` to the phone (USB, Google Drive, or a direct download link).
2. Open it. Android will ask to allow installing from this source — enable
   **Settings → Apps → Special access → Install unknown apps** for your file
   manager/browser, then tap the APK again.
3. Open the app. It connects to the `ORIWA_HOST` URL it was built with.

Notes
- These builds enable cleartext HTTP so they can reach a dev server over `http://`.
  For production, deploy the Host over **https** and rebuild (you can drop cleartext).
- Release APKs here are signed with Flutter's debug key — fine for sideloading and
  testing. For the Play Store, add a real release keystore (`key.properties` +
  `signingConfigs`) before publishing.
