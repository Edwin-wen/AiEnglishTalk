#!/usr/bin/env bash
# Prepare the HarmonyOS side of the project before building in DevEco Studio.
#
# Why this exists: the two Flutter SDKs share one project directory, and
# `flutter pub get` with the official SDK rewrites `.flutter-plugins-dependencies`
# without an `ohos` key. The OHOS hvigor plugin calls `plugins.ohos.filter(...)`
# unguarded, so a DevEco build right after an iOS/Android build fails with
# "TypeError: Cannot read properties of undefined (reading 'filter')".
#
# `ohos/hvigorconfig.ts` repairs an empty list so the IDE keeps working, but only
# a real OHOS `pub get` writes the *actual* plugin set. Run this after switching
# pipelines, or before opening `ohos/` in DevEco Studio.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source "$repo_root/tool/env.sh"
use_ohos >/dev/null

cd "$repo_root"

dep_file=".flutter-plugins-dependencies"
# Delete the previous list first: that way the check below proves *this* run
# produced one, instead of inspecting a file left over from an earlier build.
rm -f "$dep_file"

# The OHOS fork's `pub get` resolves dependencies and writes the plugin list, then
# exits 1 from its own HarmonyOS SDK check ("No Hmos SDK found") — a tool bug we
# cannot fix, since the SDK is a pinned external dependency. The exit code is
# therefore not the verdict; the written file is.
if ! flutter pub get; then
  echo "note: pub get reported an error after resolving dependencies." >&2
  echo "      Verifying the file it was supposed to write instead." >&2
fi

[ -f "$dep_file" ] || {
  echo "error: $dep_file was not written; the OHOS SDK is not usable" >&2
  exit 1
}

python3 - <<'PY'
import json, pathlib, sys

path = pathlib.Path('.flutter-plugins-dependencies')
doc = json.loads(path.read_text())
plugins = doc.get('plugins', {})
if 'ohos' not in plugins:
    sys.exit('error: ohos key still missing; check the OHOS SDK is selected')
print(f"ohos plugins: {len(plugins['ohos'])}")
PY
