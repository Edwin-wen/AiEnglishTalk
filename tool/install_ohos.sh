#!/usr/bin/env bash
# Build the HarmonyOS HAP and install it on the connected device.
#
# Usage:
#   tool/install_ohos.sh              # build + install + launch
#   tool/install_ohos.sh --no-launch
#   tool/install_ohos.sh --release
#
# Two things this handles that are easy to get wrong by hand:
#
# 1. `flutter pub get` with the *official* SDK (what you run for Android/iOS)
#    rewrites .flutter-plugins-dependencies without an `ohos` key. Building right
#    after that fails in ArkTS with "Cannot find module 'shared_preferences_ohos'".
#    prepare_ohos.sh fixes the list; it is cheap, so always run it.
#
# 2. The HAP's versionCode comes from pubspec's build number (`version: 1.0.0+1`
#    -> 1), *not* from ohos/AppScope/app.json5. A build installed through DevEco
#    uses app.json5's 1000000, so a later `flutter build hap` looks like a
#    downgrade and `hdc install -r` fails with "install version downgrade".
#    Falling back to a data-preserving uninstall makes it installable without
#    wiping the app's saved server profile.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

launch=1
mode="--debug"
while [ $# -gt 0 ]; do
  case "$1" in
    --no-launch) launch=0; shift ;;
    --release) mode="--release"; shift ;;
    --profile) mode="--profile"; shift ;;
    -h|--help) sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

# shellcheck source=/dev/null
source tool/env.sh
use_ohos

bundle="$(python3 -c "
import json,re,sys
s=open('ohos/AppScope/app.json5').read()
print(re.search(r'\"bundleName\"\s*:\s*\"([^\"]+)\"', s).group(1))")"

if ! hdc list targets 2>/dev/null | grep -qv '^\[Empty\]$'; then
  echo "error: no HarmonyOS device. check 'hdc list targets'" >&2
  exit 1
fi
echo "== device: $(hdc list targets 2>/dev/null | head -1)"

echo "== repairing the ohos plugin list"
./tool/prepare_ohos.sh >/dev/null

echo "== building hap ($mode)"
flutter build hap "$mode"

hap="$(ls -t build/ohos/hap/*.hap 2>/dev/null | head -1)"
[ -n "$hap" ] || { echo "error: no .hap produced" >&2; exit 1; }
echo "== hap: $hap ($(du -h "$hap" | cut -f1))"

# Try an in-place upgrade first; only wipe (keeping data) if the device has a
# higher versionCode, which happens after a DevEco install.
if ! hdc install -r "$hap" 2>&1 | tee /tmp/ohos_install.log | grep -q "install bundle successfully"; then
  if grep -q "version downgrade" /tmp/ohos_install.log; then
    echo "== device has a higher versionCode; uninstalling (keeping data) and retrying"
    hdc shell "bm uninstall -n $bundle -k"
    hdc install "$hap"
  else
    echo "error: install failed, see the log above" >&2
    exit 1
  fi
fi

if [ "$launch" -eq 1 ]; then
  echo "== launching"
  hdc shell "power-shell wakeup" >/dev/null 2>&1 || true
  hdc shell "aa start -a EntryAbility -b $bundle"
fi

echo "== done"
