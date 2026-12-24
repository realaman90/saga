#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 022
mkdir -p .build/cache dist
work=$(mktemp -d .build/bundle.XXXXXX)
app="$work/Saga.app"
assets="$app/Contents/Resources"
icons="$work/Saga.iconset"
mkdir -p "$app/Contents/MacOS" "$assets" "$icons"
cp Resources/Info.plist "$app/Contents/"
# Forks can omit the hosted opt-in with SAGA_RELEASE_EMAILS=0. Only
# the official bundle ID offers the Saga list by default.
release_emails=0
if [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == com.realaman90.saga ]]; then
  release_emails=1
fi
if [[ "${SAGA_RELEASE_EMAILS:-$release_emails}" == 1 ]]; then
  plutil -insert SagaReleaseEmails -bool YES "$app/Contents/Info.plist"
fi
# The same goes for asking heysaga.app once a day whether there is a newer Saga.
if [[ "${SAGA_NEW_VERSIONS:-$release_emails}" == 1 ]]; then
  plutil -insert SagaNewVersions -bool YES "$app/Contents/Info.plist"
fi
# Leave out thinking with a Claude or ChatGPT plan with SAGA_CLAUDE_PLAN=0 or SAGA_CHATGPT_PLAN=0.
if [[ "${SAGA_CLAUDE_PLAN:-1}" == 0 ]]; then
  plutil -insert SagaClaudePlan -bool NO "$app/Contents/Info.plist"
fi
if [[ "${SAGA_CHATGPT_PLAN:-1}" == 0 ]]; then
  plutil -insert SagaChatGPTPlan -bool NO "$app/Contents/Info.plist"
fi
# Signing in is left out until its server is live. SAGA_ACCOUNTS=local tries it with an account
# server running on this Mac, and SAGA_ACCOUNTS=live uses id.heysaga.app.
case "${SAGA_ACCOUNTS:-off}" in
  off) ;;
  live | local) plutil -insert SagaAccounts -string "$SAGA_ACCOUNTS" "$app/Contents/Info.plist" ;;
  *) echo "SAGA_ACCOUNTS is off, local or live." >&2; exit 1 ;;
esac
# Google's button stays out until Google has approved Saga. SAGA_GOOGLE=1 puts it in.
if [[ "${SAGA_GOOGLE:-0}" == 1 ]]; then
  plutil -insert SagaGoogle -bool YES "$app/Contents/Info.plist"
fi
if [[ "${SAGA_RELEASE:-0}" == 1 && "${SAGA_ACCOUNTS:-off}" == local ]]; then
  echo "A release can't use the sign-in server on this Mac." >&2
  exit 1
fi
plutil -lint "$app/Contents/Info.plist"
cp .build/policy.js Resources/LivePeer.js Resources/saga_face.json Resources/saga_doodles.json "$assets/"
# The logos of AI services are not in the public repository. Without them Settings shows plain drawings.
if [[ -d Resources/logos ]]; then
  mkdir -p "$assets/logos"
  cp Resources/logos/*.webp "$assets/logos/"
fi
cp -R Resources/*.lproj "$assets/"
plutil -lint -s "$assets"/*.lproj/*.strings
cp NOTICES.txt "$assets/"
if [[ -f LICENSE ]]; then cp LICENSE "$assets/LICENSE.txt"; fi
for points in 16 32 128 256 512; do
  for scale in 1 2; do
    size=$((points * scale))
    suffix=""
    if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
    sips -z "$size" "$size" Resources/Saga.png --out "$icons/icon_${points}x${points}${suffix}.png" >/dev/null
  done
done
iconutil -c icns "$icons" -o "$assets/Saga.icns"
for arch in arm64 x86_64; do
  echo "Compiling Saga for $arch"
  xcrun swiftc -j 2 -swift-version 5 -enable-bare-slash-regex -parse-as-library \
    -module-cache-path .build/cache -target "$arch-apple-macos14.0" -O \
    Sources/Saga/*.swift -o "$work/Saga-$arch"
done
xcrun lipo -create "$work/Saga-arm64" "$work/Saga-x86_64" -output "$app/Contents/MacOS/Saga"
# A local ad-hoc signature is the default. No credentials, notarization, or upload. Every build runs
# with the same protections as a release. Only a release asks Apple for a signed time.
timestamp=--timestamp=none
if [[ "${SAGA_RELEASE:-0}" == 1 ]]; then timestamp=--timestamp; fi
codesign --force --sign "${SAGA_SIGN_IDENTITY:--}" --options runtime \
  --entitlements Resources/Saga.entitlements "$timestamp" "$app"
codesign --verify --deep --strict --verbose=1 "$app"
architectures="$(xcrun lipo -archs "$app/Contents/MacOS/Saga")"
case " $architectures " in *" arm64 "*) ;; *) echo "Missing arm64" >&2; exit 1 ;; esac
case " $architectures " in *" x86_64 "*) ;; *) echo "Missing x86_64" >&2; exit 1 ;; esac
if [[ -e dist/Saga.app || -L dist/Saga.app ]]; then
  [[ ! -L dist/Saga.app && -d dist/Saga.app && "$(plutil -extract CFBundleIdentifier raw dist/Saga.app/Contents/Info.plist)" = com.realaman90.saga ]] || exit 1
  if pgrep -f -x "$PWD/dist/Saga.app/Contents/MacOS/Saga" >/dev/null; then
    echo "Quit this copy of Saga before rebuilding." >&2
    exit 1
  fi
  mv dist/Saga.app "$work/previous.app"
fi
mv "$app" dist/Saga.app
echo "Ready at $PWD/dist/Saga.app"
