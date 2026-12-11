#!/usr/bin/env bash
# Environment for this project's Flutter toolchains.
#
# Two SDKs are required and must stay on the SAME upstream version; see
# docs/adr/0002-flutter-version-strategy.md. The `+ohos` suffix is SemVer build
# metadata, so 3.44.9+ohos-1.0.0 carries Framework 3.44.9 exactly.
#
# Source this file; do not execute it:
#   source tool/env.sh
#   use_official     # Android + iOS shell
#   use_ohos         # HarmonyOS shell

export FLUTTER_SDK_ROOT="${FLUTTER_SDK_ROOT:-$HOME/ENV/flutter-sdk}"
export FLUTTER_OFFICIAL="${FLUTTER_OFFICIAL:-$FLUTTER_SDK_ROOT/flutter_official}"

# The HarmonyOS fork lives at $HOME/ENV/flutter-ohos on this machine; the
# $FLUTTER_SDK_ROOT/flutter_ohos copy is an older checkout of the same revision
# and is only used as a fallback so the script still works elsewhere.
if [ -z "${FLUTTER_OHOS:-}" ]; then
  if [ -d "$HOME/ENV/flutter-ohos" ]; then
    FLUTTER_OHOS="$HOME/ENV/flutter-ohos"
  else
    FLUTTER_OHOS="$FLUTTER_SDK_ROOT/flutter_ohos"
  fi
fi
export FLUTTER_OHOS

# The public mirror is ~20x faster than the default here; keep both mirrors
# paired so the pub solver and the artifact downloader agree.
export FLUTTER_STORAGE_BASE_URL="${FLUTTER_STORAGE_BASE_URL:-https://storage.flutter-io.cn}"
export PUB_HOSTED_URL="${PUB_HOSTED_URL:-https://pub.flutter-io.cn}"

export ANDROID_HOME="${ANDROID_HOME:-$HOME/ENV/AndroidSdk}"
export JAVA_HOME="${JAVA_HOME:-$HOME/ENV/jdk17/Contents/Home}"

# DevEco ships its own ohpm/hvigor; Flutter's HarmonyOS toolchain looks for
# both on PATH and reports them missing otherwise.
export DEVECO_HOME="${DEVECO_HOME:-/Applications/DevEco-Studio.app/Contents}"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$DEVECO_HOME/sdk}"
export PATH="$DEVECO_HOME/tools/ohpm/bin:$DEVECO_HOME/tools/hvigor/bin:$PATH"
export PATH="$DEVECO_HOME/sdk/default/openharmony/toolchains:$PATH"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

# Pin the HarmonyOS toolchain to DevEco's SDK.
#
# flutter_ohos resolves the SDK from environment variables, in this order:
#
#   OHOS_HOME, OHOS_SDK_HOME    -> an OpenHarmony SDK
#   DEVECO_SDK_HOME, HOS_SDK_HOME -> a HarmonyOS SDK
#
# The first match wins, and validity is decided by directory layout: it looks for
# `<root>/<numeric version>/{base,openharmony}/toolchains/hdc`. A standalone SDK
# unpacked by hand is usually `<root>/<something-with-dots>/{ets,js,native,...}`
# and matches nothing, so the whole build dies with
#
#   [!] No Hmos SDK found. Try setting the HOS_SDK_HOME environment variable.
#
# Because those variables are checked before DEVECO_SDK_HOME, a stale one silently
# wins and breaks a toolchain that would otherwise work. Ignore them; set
# FLUTTER_HARNESS_KEEP_SDK_ENV=1 to keep your own.
_ignore_foreign_sdk_env() {
  if [ -n "${FLUTTER_HARNESS_KEEP_SDK_ENV:-}" ]; then
    return 0
  fi
  local var
  for var in OHOS_HOME OHOS_SDK_HOME HOS_SDK_HOME; do
    if [ -n "${!var:-}" ]; then
      echo "note: ignoring $var=${!var} (pinned to $DEVECO_SDK_HOME)" >&2
      unset "$var"
    fi
  done
}
_ignore_foreign_sdk_env

# Pick the official SDK for Android/iOS builds.
use_official() {
  _use_sdk "$FLUTTER_OFFICIAL"
  echo "flutter -> official $(cat "$FLUTTER_OFFICIAL/version" 2>/dev/null || echo 3.44.9)"
}

# Pick the HarmonyOS fork for HAP builds.
#
# The toolchain needs four things that are easy to half-configure; say which one
# is missing instead of letting `flutter build hap` report "No Hmos SDK found"
# when the real problem is a missing hvigorw on PATH.
use_ohos() {
  _use_sdk "$FLUTTER_OHOS" || return 1
  _ignore_foreign_sdk_env

  local missing=()
  [ -d "$DEVECO_SDK_HOME" ] || missing+=("DEVECO_SDK_HOME=$DEVECO_SDK_HOME")
  command -v hdc >/dev/null || missing+=("hdc")
  command -v ohpm >/dev/null || missing+=("ohpm")
  command -v hvigorw >/dev/null || missing+=("hvigorw")

  if [ ${#missing[@]} -gt 0 ]; then
    echo "ohos toolchain incomplete: ${missing[*]}" >&2
    echo "  expected DevEco Studio at: $DEVECO_HOME" >&2
    echo "  if it lives elsewhere: export DEVECO_HOME=/path/to/DevEco-Studio.app/Contents" >&2
    return 1
  fi
  echo "flutter -> ohos (sdk: $DEVECO_SDK_HOME)"
  flutter --version 2>/dev/null | head -1
}

_use_sdk() {
  local sdk="$1"
  if [ ! -d "$sdk" ]; then
    echo "missing SDK: $sdk" >&2
    return 1
  fi
  # Strip any previously selected SDK, keeping our own tool dirs behind it.
  PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v "$FLUTTER_SDK_ROOT" | paste -sd: -)
  export PATH="$sdk/bin:$PATH"
}

# Report what a build would actually use, so a wrong-shell mistake is obvious.
flutter_env() {
  echo "flutter: $(command -v flutter)"
  flutter --version 2>/dev/null | head -2
  echo "hdc    : $(command -v hdc || echo MISSING)"
  echo "ohpm   : $(command -v ohpm || echo MISSING)"
  echo "hvigorw: $(command -v hvigorw || echo MISSING)"
  echo "adb    : $(command -v adb || echo MISSING)"
}
