#!/usr/bin/env bash
# Build installable Oriwa APKs locally. Requires the Flutter SDK + Android SDK.
#   Usage:  ./build_apks.sh http://192.168.1.50:4000
# The URL is the Oriwa Host your phone can reach (your computer's LAN IP, or a
# deployed server). APKs land in ./apks/.
set -euo pipefail

HOST_URL="${1:-http://10.0.2.2:4000}"
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/apks"
mkdir -p "$OUT"

declare -A LABELS=( [oriwa_rides]="Oriwa Rides" [oriwa_captain]="Oriwa Captain" [oriwa_host]="Oriwa Host" )

for app in oriwa_rides oriwa_captain oriwa_host; do
  echo "==> Building $app  (ORIWA_HOST=$HOST_URL)"
  cd "$HERE/apps/$app"
  flutter create --org app.oriwa --platforms=android --project-name "$app" . >/dev/null
  M=android/app/src/main/AndroidManifest.xml
  sed -i 's#<application#<application android:usesCleartextTraffic="true"#' "$M"
  sed -i 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <application#' "$M"
  sed -i "s#android:label=\"[^\"]*\"#android:label=\"${LABELS[$app]}\"#" "$M"
  flutter pub get
  flutter build apk --release --dart-define=ORIWA_HOST="$HOST_URL"
  cp build/app/outputs/flutter-apk/app-release.apk "$OUT/$app.apk"
  echo "    -> $OUT/$app.apk"
done

echo "Done. Installable APKs are in $OUT/"
