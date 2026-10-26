#!/usr/bin/env bash
# Build installable Oriwa APKs locally. Requires the Flutter SDK + Android SDK.
#   Usage:  ./build_apks.sh
# The apps talk to the live Oriwa Supabase project by default. To use another
# project:  SUPABASE_URL=https://xyz.supabase.co SUPABASE_ANON_KEY=... ./build_apks.sh
# APKs land in ./apks/.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/apks"
mkdir -p "$OUT"

DEFINES=()
[ -n "${SUPABASE_URL:-}" ] && DEFINES+=("--dart-define=SUPABASE_URL=$SUPABASE_URL")
[ -n "${SUPABASE_ANON_KEY:-}" ] && DEFINES+=("--dart-define=SUPABASE_ANON_KEY=$SUPABASE_ANON_KEY")

declare -A LABELS=( [oriwa_rides]="Oriwa Rides" [oriwa_captain]="Oriwa Captain" [oriwa_host]="Oriwa Host" )

for app in oriwa_rides oriwa_captain oriwa_host; do
  echo "==> Building $app"
  cd "$HERE/apps/$app"
  flutter create --org app.oriwa --platforms=android --project-name "$app" . >/dev/null
  M=android/app/src/main/AndroidManifest.xml
  if ! grep -q ACCESS_FINE_LOCATION "$M"; then
    sed -i 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>\n    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>\n    <application#' "$M"
  fi
  sed -i "s#android:label=\"[^\"]*\"#android:label=\"${LABELS[$app]}\"#" "$M"
  flutter pub get
  flutter build apk --release ${DEFINES[@]+"${DEFINES[@]}"}
  cp build/app/outputs/flutter-apk/app-release.apk "$OUT/$app.apk"
  echo "    -> $OUT/$app.apk"
done

echo "Done. Installable APKs are in $OUT/"
