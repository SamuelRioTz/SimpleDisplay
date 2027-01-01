#!/usr/bin/env bash
# Point the Homebrew cask at a released DMG. Run after `make release`, against a checkout of
# SamuelRioTz/homebrew-tap. The DMG must be notarized: the Release workflow first uploads an
# ad-hoc one, whose checksum must never reach the cask. Does not commit or push.
#
#   update-cask.sh <version> <path/to/Casks/simpledisplay.rb>
set -euo pipefail

die() { echo "update-cask: $*" >&2; exit 1; }

if [ $# -ne 2 ]; then
  echo "usage: update-cask.sh <version> <path/to/Casks/simpledisplay.rb>" >&2; exit 2
fi
version="${1#v}" cask="$2"

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must be X.Y.Z or vX.Y.Z, got '$1'"
[ -f "$cask" ] || die "cask not found: $cask"
for key in version sha256; do
  count=$(grep -c "^[[:space:]]*$key \"[^\"]*\"" "$cask") || true
  [ "$count" = 1 ] || die "expected exactly one '$key \"...\"' line in $cask, found ${count:-none}"
done

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
dmg="$tmp/SimpleDisplay.dmg"
url="https://github.com/SamuelRioTz/SimpleDisplay/releases/download/v$version/SimpleDisplay.dmg"
curl -fsSL -o "$dmg" "$url" || die "download failed: $url"

verdict=$(spctl -a -vv --type open --context context:primary-signature "$dmg" 2>&1) ||
  die "Gatekeeper refused the DMG, run 'make release' first: $verdict"
grep -qx "source=Notarized Developer ID" <<<"$verdict" ||
  die "the DMG is not notarized, run 'make release' first: $verdict"

sha=$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)
sed -e "s/^\([[:space:]]*version \)\"[^\"]*\"/\1\"$version\"/" \
    -e "s/^\([[:space:]]*sha256 \)\"[^\"]*\"/\1\"$sha\"/" "$cask" >"$tmp/cask.rb"
cat "$tmp/cask.rb" >"$cask"
echo "updated $cask: version $version, sha256 $sha"
