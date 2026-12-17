#!/usr/bin/env bash
# Publishes the Android app as a GitHub release. This link always serves the
# newest one, so phones can update without a cable:
#   https://github.com/mikeylim/Nong9Live/releases/latest/download/nong9live.apk
#
#   tool/release_android.sh <x.y.z> <release-notes.md>
#
# Bumps the version (build number +1, so Android accepts it as an update),
# checks and tests, builds the arm64 APK, commits and pushes the bump, then
# creates release vX.Y.Z with nong9live.apk attached.
set -euo pipefail
cd "$(dirname "$0")/.."

ver=${1:-}; notes=${2:-}
if [[ ! $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! -f $notes ]]; then
  echo "usage: $0 <x.y.z> <release-notes.md>"; exit 2
fi
if [[ -n $(git status --porcelain) ]]; then echo "Commit or stash changes first."; exit 1; fi
if git rev-parse -q --verify "refs/tags/v$ver" >/dev/null; then echo "v$ver already exists."; exit 1; fi

build=$(( $(sed -n 's/^version: .*+\([0-9]*\)$/\1/p' pubspec.yaml) + 1 ))
sed -i '' "s/^version: .*/version: $ver+$build/" pubspec.yaml
sed -i '' -E "s/Nong9 Live · v[0-9.]+/Nong9 Live · v$ver/" lib/screens/settings/settings_screen.dart

flutter analyze
flutter test
# Always the split arm64 build: its version codes are 2000 higher than plain
# builds, so mixing the two would block updates.
flutter build apk --release --split-per-abi --target-platform android-arm64

tmp=$(mktemp -d)
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "$tmp/nong9live.apk"
git commit -qa -m "chore(release): v$ver" \
  -m "Bump the app version to $ver (Android build $build) and the version shown in Settings. The arm64 APK is published as GitHub release v$ver."
git push -q origin main
gh release create "v$ver" "$tmp/nong9live.apk" --target main --title "Nong9 Live $ver" --notes-file "$notes"
rm -rf "$tmp"
echo "Download: https://github.com/mikeylim/Nong9Live/releases/latest/download/nong9live.apk"
