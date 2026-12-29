#!/usr/bin/env bash
# Publishes builds as releases of this repository. The commands:
#
#   tag        gives the commit the version as its tag
#   platform   adds the build of PLATFORM to the release
#
# A release is a pre-release until it has all platforms. An archive that is there never changes.
set -euo pipefail

# shellcheck source=version.sh
source "$(dirname "${BASH_SOURCE[0]}")/version.sh"

# GitHub refuses the tag later, once a workflow has changed on the default branch during the build.
tag() {
  if git ls-remote --exit-code "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" "refs/tags/$VERSION" > /dev/null; then
    echo "The tag $VERSION is already there"
  else
    gh api --silent "repos/$GITHUB_REPOSITORY/git/refs" -f "ref=refs/tags/$VERSION" -f "sha=$GITHUB_SHA"
  fi
}

archives() {
  gh release view "$VERSION" --json assets \
    --jq '.assets[] | select(.state == "uploaded") | .name | select(endswith(".tar.xz"))'
}

notes() {
  cat << END
CEF $CEF_VERSION, not modified, built with the decoders for H.264 and AAC. The README says how.

Each archive has the layout of the official minimal builds and contains the licences of CEF (\`LICENSE.txt\`) and of Chromium and everything in it (\`CREDITS.html\`). The other files are its SHA-256 checksum and the arguments of the build.

- Source of CEF: https://github.com/chromiumembedded/cef/tree/$CEF_COMMIT
- Source of Chromium: https://chromium.googlesource.com/chromium/src/+/refs/tags/$CHROMIUM_VERSION

H.264 and AAC are covered by patents.
END
}

platform() {
  local name="cef_binary_${VERSION}_${PLATFORM}_minimal" present all known
  cd "$RUNNER_TEMP/result"
  sha256sum --check "$name.tar.xz.sha256"
  if ! gh release view "$VERSION" > /dev/null 2>&1; then
    # Another platform may have been faster.
    gh release create "$VERSION" --verify-tag --prerelease --title "CEF $VERSION" --notes "$(notes)" ||
      gh release view "$VERSION" > /dev/null
  fi
  present="$(archives)"
  if grep -qxF "$name.tar.xz" <<< "$present"; then
    fail "$name.tar.xz is already published. Raise the number at the end of the version."
  fi
  # The archive comes last. Without it the platform counts as missing.
  gh release upload "$VERSION" "$name.args.gn" "$name.tar.xz.sha256" --clobber
  gh release upload "$VERSION" "$name.tar.xz" --clobber

  # The list may still lack what was just added.
  present="$(archives)"$'\n'"$name.tar.xz"
  all=true
  for known in $(jq -r 'keys[]' "$ROOT/platforms.json"); do
    grep -qxF "cef_binary_${VERSION}_${known}_minimal.tar.xz" <<< "$present" || all=false
  done
  if [[ $all == true ]]; then gh release edit "$VERSION" --prerelease=false --latest; fi
}

case "${1:-}" in
  tag | platform) "$1" ;;
  *) fail "Unknown command ${1:-}." ;;
esac
