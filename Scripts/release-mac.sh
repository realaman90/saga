#!/bin/bash
# Makes the file people download: dist/release/Saga-<version>.dmg. Without Apple's check it is called
# Saga-<version>-unchecked.dmg, so the two can never be mixed up.
#
#   Scripts/release-mac.sh            build and sign, without sending anything to Apple for checking
#   Scripts/release-mac.sh --notarize also have Apple check it, which other Macs need to open it
#
# You need a "Developer ID Application" certificate. For --notarize, save your Apple sign-in once:
#   xcrun notarytool store-credentials saga-release --apple-id <you> --team-id <team>
# It asks for an app-specific password and keeps it in your Keychain. Nothing here reads it.
set -euo pipefail
cd "$(dirname "$0")/.."
notarize=0
case "${1:-}" in
  "") ;;
  --notarize) notarize=1 ;;
  *) echo "Use: Scripts/release-mac.sh [--notarize]" >&2; exit 2 ;;
esac
profile="${SAGA_NOTARY_PROFILE:-saga-release}"

# A browser can change what it calls a private window in any update.
node Scripts/private-words.mjs

identity="${SAGA_SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  found="$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/ {print $2}')"
  if [[ "$(printf '%s' "$found" | grep -c .)" != 1 ]]; then
    echo "Choose a Developer ID Application certificate with SAGA_SIGN_IDENTITY." >&2
    exit 1
  fi
  identity="$found"
fi

# Saga's own release has sign-in. A fork has its own bundle ID and leaves it out.
if [[ "$(plutil -extract CFBundleIdentifier raw Resources/Info.plist)" == com.realaman90.saga ]]; then
  export SAGA_ACCOUNTS="${SAGA_ACCOUNTS:-live}"
fi
if [[ "$notarize" == 1 && "${SAGA_ACCOUNTS:-off}" == live ]]; then
  # Nobody should get a sign-in that leads nowhere.
  health="$(curl -fsS --max-time 15 https://id.heysaga.app/health || echo '{}')"
  says() { plutil -extract "$1" raw -expect "$2" -o - - <<<"$health" 2>/dev/null || true; }
  if [[ "$(says service string)" != saga-accounts || "$(says accepting bool)" != true ]]; then
    echo "The sign-in server isn't answering yet. Use SAGA_ACCOUNTS=off to leave sign-in out." >&2
    exit 1
  fi
  if [[ "${SAGA_GOOGLE:-0}" == 1 && "$(says google bool)" != true ]]; then
    echo "Google sign-in is off on the server." >&2
    exit 1
  fi
fi

# Never ship an engine that was left over from an earlier build.
npm run --silent check
npm run --silent engine
SAGA_RELEASE=1 SAGA_SIGN_IDENTITY="$identity" bash Scripts/build-mac.sh
# Everything below works on its own copy. Another build may replace dist/Saga.app in the meantime.
work=$(mktemp -d .build/release.XXXXXX)
app="$work/Saga.app"
ditto dist/Saga.app "$app"
codesign --verify --deep --strict "$app"
signature="$(codesign -d --verbose=4 "$app" 2>&1)"
for part in "Authority=Developer ID Application" "Timestamp=" "(runtime)"; do
  grep -qF "$part" <<<"$signature" || { echo "The signature is missing: $part" >&2; exit 1; }
done
# Exactly what we ask for, and nothing more. No answer is a no.
codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o "$work/has.json" -
plutil -convert json -o "$work/asks.json" Resources/Saga.entitlements
if ! cmp -s "$work/has.json" "$work/asks.json"; then
  echo "The app may do something other than Resources/Saga.entitlements says." >&2
  exit 1
fi

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
out=dist/release
mkdir -p "$out"
name="Saga-$version"
if [[ "$notarize" == 0 ]]; then name="$name-unchecked"; fi
image="$work/$name.dmg"

check() {
  xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json >"$work/answer.json"
  local answer
  answer="$(plutil -extract status raw "$work/answer.json")"
  if [[ "$answer" != Accepted ]]; then
    echo "Apple’s answer: $answer" >&2
    xcrun notarytool log "$(plutil -extract id raw "$work/answer.json")" --keychain-profile "$profile" >&2
    exit 1
  fi
}

# The app gets its own approval first, so it also opens on a Mac that is offline.
if [[ "$notarize" == 1 ]]; then
  ditto -c -k --keepParent "$app" "$work/Saga.zip"
  check "$work/Saga.zip"
  xcrun stapler staple "$app"
fi

mkdir "$work/image"
ditto "$app" "$work/image/Saga.app"
ln -s /Applications "$work/image/Applications"
hdiutil create -volname "Saga $version" -srcfolder "$work/image" -fs HFS+ -format UDZO -quiet "$image"
codesign --force --sign "$identity" --identifier com.realaman90.saga.download --timestamp "$image"
if [[ "$notarize" == 1 ]]; then
  check "$image"
  xcrun stapler staple "$image"
  spctl --assess --type execute "$app"
  spctl --assess --type open --context context:primary-signature "$image"
fi

mv -f "$image" "$out/"
(cd "$out" && shasum -a 256 "$name.dmg" >"$name.dmg.sha256")
# The website links to this name, so it has to be the same in every release.
if [[ "$notarize" == 1 ]]; then cp -f "$out/$name.dmg" "$out/Saga.dmg"; fi
echo "Ready at $PWD/$out/$name.dmg"
if [[ "$notarize" == 0 ]]; then echo "Apple has not checked it yet. Other Macs will refuse to open it."; fi
