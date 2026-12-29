# shellcheck shell=bash disable=SC2034 # build.sh reads the variables.
# macOS, on a runner with Apple silicon for both processors.

TARGETS=(cefclient)
WORK="$HOME/cef"
# The one with the SDK that Chromium names in build/config/mac/mac_sdk.gni (mac_sdk_official_version). A
# new branch may need another one.
XCODE=26.5
# Commands of the build contain this path.
XCODE_PATH=/Applications/Xcode-cef.app

prepare() {
  local app keep tool
  # Spotlight would index everything that is built.
  sudo mdutil -a -i off > /dev/null || true
  [[ -d "/Applications/Xcode_$XCODE.app" ]] || fail "This runner has no Xcode $XCODE."
  keep="$(cd "/Applications/Xcode_$XCODE.app" && pwd -P)"
  for app in /Applications/Xcode*.app; do
    if [[ "$app" != "$keep" ]]; then sudo rm -rf "$app"; fi
  done
  sudo mv "$keep" "$XCODE_PATH"
  sudo xcode-select --switch "$XCODE_PATH"
  xcodebuild -version

  xcrun simctl delete all > /dev/null 2>&1 || true
  sudo xcrun simctl runtime delete all > /dev/null 2>&1 || true
  sudo rm -rf "${ANDROID_HOME:-$HOME/Library/Android/sdk}" "$HOME/.dotnet"
  for tool in "$RUNNER_TOOL_CACHE"/*; do
    if [[ "$(basename "$tool")" != Python ]]; then sudo rm -rf "$tool"; fi
  done
  if ! command -v gtar > /dev/null || ! command -v zstd > /dev/null; then brew install gnu-tar zstd; fi
  df -h || true
}
