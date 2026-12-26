#!/bin/bash
# The Android version. Usage: scripts/android.sh export | test | build | install | bundle | shot <file.png>
#   export   writes courses, models and reference races from the Swift app (do this after changing any of them)
#   test     checks the C++ simulation against those races, on this Mac
#   build    makes an optimised app signed with the debug key; install also puts it on the connected phone
#   bundle   makes the signed bundle for Google Play (needs ~/.android/snowbelly-signing.properties)
set -euo pipefail
cd "$(dirname "$0")/.."
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}" ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
adb="$ANDROID_HOME/platform-tools/adb"; cpp=android/app/src/main/cpp; assets=android/app/src/main/assets
case "${1:-}" in
  export) scripts/build.sh mac; build/dd-mac/Build/Products/Debug/Snowbelly.app/Contents/MacOS/Snowbelly --export "$PWD/$assets" "$PWD/android/reference" ;;
  test) mkdir -p android/build; clang++ -std=c++20 -O2 -Wall -Wextra -ffp-contract=off android/tests/parity.cpp $cpp/course.cpp $cpp/racer.cpp -o android/build/parity; android/build/parity $assets android/reference ;;
  build|install)
    [ -f $assets/courses.bin ] || "$0" export
    (cd android && ./gradlew assembleTrial -q); ls -lh android/app/build/outputs/apk/trial/app-trial.apk
    if [ "$1" = install ]; then "$adb" ${SERIAL:+-s "$SERIAL"} install -r android/app/build/outputs/apk/trial/app-trial.apk; fi ;;
  bundle) [ -f ~/.android/snowbelly-signing.properties ] || { echo "~/.android/snowbelly-signing.properties is missing"; exit 1; }
    # The build number is the date and time (year, day of the year, hour, minute; UTC, so that travel and clock changes cannot lower it).
    # It grows by 10 million a year. Google Play never takes a number above 2,100,000,000, and a number once used cannot be lowered,
    # so anything past what this scheme can reach (993,662,359) is a mistake.
    code="${BUILD_NUMBER:-$(date -u +%y%j%H%M)}"
    [[ "$code" =~ ^[1-9][0-9]{0,8}$ ]] || { echo "Build number $code is not a whole number below 1,000,000,000"; exit 1; }
    "$0" export; "$0" test
    (cd android && ./gradlew bundleRelease -q -PversionCode="$code"); aab=android/app/build/outputs/bundle/release/app-release.aab
    "$JAVA_HOME/bin/jarsigner" -verify $aab | grep -q "jar verified" || { echo "The bundle is not signed"; exit 1; }; ls -lh $aab ;;
  shot) "$adb" ${SERIAL:+-s "$SERIAL"} exec-out screencap -p > "$2"; sips -Z 1400 "$2" >/dev/null ;;
  *) sed -n '2,7p' "$0"; exit 1 ;;
esac
