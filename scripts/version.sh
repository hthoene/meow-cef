# shellcheck shell=bash
# Reads VERSION, for example 156.0.35+gee5e2fa+chromium-156.0.8078.149+meow.1. All but the end is the
# version of CEF. The number at the end grows when the same CEF is built with other flags.

fail() {
  echo "::error::$*" >&2
  exit 1
}

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${BUILD_VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
[[ $VERSION =~ ^([0-9]+\.[0-9]+\.[0-9]+\+g([0-9a-f]+)\+chromium-([0-9]+\.[0-9]+\.([0-9]+)\.[0-9]+))\+meow\.[0-9]+$ ]] ||
  fail "'$VERSION' is not a version like 156.0.35+gee5e2fa+chromium-156.0.8078.149+meow.1."
# shellcheck disable=SC2034 # For the scripts that read this file.
{
  CEF_VERSION="${BASH_REMATCH[1]}"
  CEF_COMMIT="${BASH_REMATCH[2]}"
  CHROMIUM_VERSION="${BASH_REMATCH[3]}"
  CEF_BRANCH="${BASH_REMATCH[4]}"
}
