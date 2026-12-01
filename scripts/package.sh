#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:-}"
case "$mode" in
  --preview|--unnotarized|--notarize) ;;
  *) printf 'Usage: bash scripts/package.sh --preview | --unnotarized | --notarize\n' >&2; exit 1 ;;
esac
if [ "$mode" = '--notarize' ]; then
  : "${SCREENBAR_SIGN_IDENTITY:?Set a Developer ID Application signing identity}"
  : "${SCREENBAR_NOTARY_PROFILE:?Set a notarytool keychain profile name}"
  case "$SCREENBAR_SIGN_IDENTITY" in
    'Developer ID Application:'*) ;;
    *) printf '%s\n' 'A Developer ID Application identity is required.' >&2; exit 1 ;;
  esac
else
  # Preview and explicitly unnotarized test releases use an ad-hoc signature.
  export SCREENBAR_SIGN_IDENTITY='-'
fi

output_dir="$PWD/build/distribution"
staging_dir="$output_dir/staging"
mkdir -p "$output_dir"
rm -f "$output_dir/manifest.json" "$output_dir/SHA256SUMS"
# Package a clean bundle without stale resources from earlier builds.
rm -rf "$staging_dir/Rim.app"
SCREENBAR_BUILD_DIR="$staging_dir" SCREENBAR_ARCHS='arm64 x86_64' bash scripts/build.sh
app="$staging_dir/Rim.app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9.-]+)?$ ]]; then
  printf 'Invalid version: %s\n' "$version" >&2; exit 1
fi
for architecture in arm64 x86_64; do
  xcrun lipo "$app/Contents/MacOS/Rim" -verify_arch "$architecture"
done

if [ "$mode" = '--notarize' ]; then
  # Submit a temporary archive; the final download includes the stapled ticket.
  submission="$output_dir/Rim-notary-submission.zip"
  ditto -c -k --sequesterRsrc --keepParent "$app" "$submission"
  xcrun notarytool submit "$submission" --keychain-profile "$SCREENBAR_NOTARY_PROFILE" \
    --wait --output-format json > "$output_dir/notary-result.json"
  python3 - "$output_dir/notary-result.json" <<'PY'
import json, sys
result = json.load(open(sys.argv[1]))
if result.get('status') != 'Accepted':
    raise SystemExit('Notarization was not accepted; no distribution receipt will be generated.')
PY
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=2 "$app"
fi

archive="$output_dir/Rim-$version-universal.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
python3 - "$archive" "$version" "$mode" <<'PY'
import hashlib, json, pathlib, sys
archive = pathlib.Path(sys.argv[1])
receipt = dict(version=sys.argv[2], archive=archive.name, architectures=['arm64', 'x86_64'],
               sha256=hashlib.sha256(archive.read_bytes()).hexdigest(),
               notarized=sys.argv[3] == '--notarize')
(archive.parent / 'manifest.json').write_text(json.dumps(receipt, indent=2) + '\n')
(archive.parent / 'SHA256SUMS').write_text(f"{receipt['sha256']}  {archive.name}\n")
print(archive)
PY
cask_output="$output_dir/homebrew-tap/Casks/rim.rb"
repository="${SCREENBAR_RELEASE_REPOSITORY:-sonokr/screenbar-releases}"
if [ "$mode" = '--preview' ]; then
  python3 scripts/generate-cask.py --manifest "$output_dir/manifest.json" \
    --output "$cask_output" --repository "$repository" --draft
elif [ "$mode" = '--unnotarized' ]; then
  python3 scripts/generate-cask.py --manifest "$output_dir/manifest.json" \
    --output "$cask_output" --repository "$repository" --allow-unnotarized
else
  python3 scripts/generate-cask.py --manifest "$output_dir/manifest.json" \
    --output "$cask_output" --repository "$repository"
fi
