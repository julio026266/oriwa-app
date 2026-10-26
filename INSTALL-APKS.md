# Getting installable Oriwa APKs

| App | Package id | Who uses it |
|-----|------------|-------------|
| **Oriwa Rides**   | `app.oriwa.oriwa_rides`   | passengers |
| **Oriwa Captain** | `app.oriwa.oriwa_captain` | drivers |
| **Oriwa Host**    | `app.oriwa.oriwa_host`    | admin / operations |

The apps connect to the live Oriwa Supabase project over the internet, so they work
on any network — no server on your computer and no settings to enter.

## Option A — GitHub Actions (nothing to install) ✅ recommended

1. Push this repository to GitHub (the `oriwa/` folder is the repo root).
2. **Actions → Build Oriwa APKs → Run workflow**.
3. When it finishes, open the run and download `oriwa_rides-apk`,
   `oriwa_captain-apk` and `oriwa_host-apk`.
   Pushing a tag like `v0.2.0` also attaches them to a GitHub Release.

## Option B — build locally (needs Flutter + Android SDK)

```bash
cd oriwa-mobile
./build_apks.sh          # APKs appear in oriwa-mobile/apks/
```

## Install on a phone (sideload)

1. Copy the `.apk` to the phone (WhatsApp to yourself, Google Drive, USB…).
2. Open it. Android asks to allow installs from that app — enable
   **Settings → Apps → Special access → Install unknown apps**, then open the APK again.
3. Allow location when asked: Oriwa Rides uses it for your pickup, and Oriwa Captain
   shares your position with matched riders while you are online.

## First run

- Everyone creates an account with email and password (confirm the email if Supabase
  asks — see SUPABASE.md step 1).
- **Oriwa Host**: after creating your account, make it an admin (SUPABASE.md step 2).
- **Oriwa Captain**: register, wait for Host approval, get float, do the safety check,
  go online.
- **Oriwa Rides**: enter your name, tap the map for a drop-off, request.

Notes
- These builds are signed with Flutter's debug key: fine for sideloading and testing.
  For the Play Store, add a release keystore (`key.properties` + `signingConfigs`).
- To build against a different Supabase project, set repository variables
  `SUPABASE_URL` and `SUPABASE_ANON_KEY`.
