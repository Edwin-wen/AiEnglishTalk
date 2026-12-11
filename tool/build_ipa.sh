#!/usr/bin/env bash
# Build a sideload-ready iOS .ipa.
#
# Two modes:
#
#   (default) unsigned  — no signing identity, no provisioning profile. This is
#                         what sideloading tools (Sideloadly / AltStore / Scarlet
#                         …) expect: they re-sign with *your* Apple ID on the
#                         way in. Safe to publish.
#
#   --signed            — sign with the DEVELOPMENT_TEAM already in the Xcode
#                         project, for installing on your own registered device.
#                         The resulting .ipa embeds your personal certificate and
#                         a provisioning profile listing your device UDIDs.
#                         NEVER publish this one.
#
# Usage:
#   tool/build_ipa.sh                        # unsigned, into dist/
#   tool/build_ipa.sh --out /tmp/out
#   tool/build_ipa.sh --no-clean             # reuse build/ios (faster, see below)
#   tool/build_ipa.sh --signed               # personal-use signed ipa
#
# Why the default is a *clean* build: an incremental `--no-codesign` build can
# pick up leftovers from an earlier signed build in DerivedData. That leaked a
# previous team's certificate into libswift_Concurrency.dylib, which must not
# happen in an artifact we hand out. `flutter clean` is the cheap fix.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

out_dir="$repo_root/dist"
do_clean=1
signed=0

while [ $# -gt 0 ]; do
  case "$1" in
    --out) out_dir="${2:?--out needs a directory}"; shift 2 ;;
    --no-clean) do_clean=0; shift ;;
    --signed) signed=1; shift ;;
    -h|--help) sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

# Flutter must be on PATH. Prefer the project's toolchain switcher when present
# so the same Flutter version is used locally and in CI.
if ! command -v flutter >/dev/null 2>&1; then
  # env.sh points at this machine's SDKs; on CI (or any other machine) there is
  # nothing to switch, and the expected flutter is already on PATH.
  if [ -f "$repo_root/tool/env.sh" ] && [ -d "${HOME}/ENV/flutter-sdk/flutter_official" ]; then
    # shellcheck source=/dev/null
    source "$repo_root/tool/env.sh"
    use_official >/dev/null
  fi
fi
command -v flutter >/dev/null 2>&1 || { echo "error: flutter not found on PATH" >&2; exit 1; }

version="$(awk '/^version:/ {print $2; exit}' pubspec.yaml)"
base_version="${version%%+*}"
mkdir -p "$out_dir"
# zip runs inside the staging directory, so a relative --out would resolve
# against that temp dir instead of the repo. Pin it to an absolute path.
out_dir="$(cd "$out_dir" && pwd)"
ipa_path="$out_dir/AiEnglishTalk-${base_version}-$( [ "$signed" -eq 1 ] && echo signed || echo unsigned ).ipa"

echo "== flutter: $(flutter --version 2>/dev/null | head -1)"
echo "== version: $base_version"

if [ "$do_clean" -eq 1 ]; then
  echo "== flutter clean"
  flutter clean >/dev/null
  flutter pub get >/dev/null
fi

if [ "$signed" -eq 1 ]; then
  echo "== building signed ipa (development export)"
  rm -rf build/ios/ipa
  flutter build ipa --release --export-method development
  built="$(find build/ios/ipa -name '*.ipa' -maxdepth 1 | head -1)"
  [ -n "$built" ] || { echo "error: no .ipa produced by flutter build ipa" >&2; exit 1; }
  cp "$built" "$ipa_path"
else
  echo "== building unsigned app"
  rm -rf build/ios/iphoneos/Runner.app
  flutter build ios --release --no-codesign

  app="build/ios/iphoneos/Runner.app"
  [ -d "$app" ] || { echo "error: $app missing" >&2; exit 1; }

  stage="$(mktemp -d)"
  trap 'rm -rf "$stage"' EXIT
  mkdir -p "$stage/Payload"
  # ditto keeps the bundle's symlinks and extended attributes intact.
  ditto "$app" "$stage/Payload/Runner.app"

  # Strip anything that identifies a signer. `--no-codesign` still leaves the
  # profile and signature index behind when they were produced by an earlier
  # signed build, and shipping either would leak the account.
  rm -rf "$stage/Payload/Runner.app/_CodeSignature" \
         "$stage/Payload/Runner.app/SC_Info"
  rm -f  "$stage/Payload/Runner.app/embedded.mobileprovision" \
         "$stage/Payload/Runner.app"/*.xcent

  # `codesign -dv` exits non-zero for an unsigned object, and `set -o pipefail`
  # turns that into a failing pipeline, so capture the output first.
  sign_report="$(codesign -dv "$stage/Payload/Runner.app" 2>&1 || true)"
  if ! printf '%s' "$sign_report" | grep -q "not signed at all"; then
    echo "error: app is still signed; refusing to publish an unsigned ipa" >&2
    printf '%s\n' "$sign_report" | head -5 >&2
    exit 1
  fi

  team="$(grep -oE 'DEVELOPMENT_TEAM = [A-Z0-9]+' ios/Runner.xcodeproj/project.pbxproj \
            | awk '{print $3}' | sort -u | head -1 || true)"
  if [ -n "${team:-}" ] && grep -raq "$team" "$stage/Payload" 2>/dev/null; then
    echo "error: team id $team leaked into the payload (stale signed build?)." >&2
    echo "       re-run without --no-clean." >&2
    exit 1
  fi

  echo "== packaging"
  rm -f "$ipa_path"
  ( cd "$stage" && zip -qry "$ipa_path" Payload )
fi

echo
echo "== result"
ls -lh "$ipa_path" | awk '{print $5, $NF}'
shasum -a 256 "$ipa_path"

if [ "$signed" -eq 1 ]; then
  cat <<'EOF'

⚠️  这是已签名包，内嵌你的证书与描述文件（含设备 UDID），只用于自己的设备。
   不要把 dist/*-signed.ipa 上传到公开仓库。
EOF
else
  cat <<'EOF'

这个包未签名，可直接交给 Sideloadly / AltStore 等工具，由它们用你的 Apple ID 重签。
个人（免费）账号签出来的描述文件 7 天过期，到期需重新侧载一次。
EOF
fi
