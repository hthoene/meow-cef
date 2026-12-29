#!/usr/bin/env bash
# Builds CEF for one platform. A job on GitHub may only run for six hours, so a build is a chain of jobs,
# and each command is one step of such a job:
#
#   prepare    makes room on the runner and installs what it lacks (every job)
#   fetch      loads CEF and Chromium and configures the build (first job)
#   restore    unpacks what the job before has left (all other jobs)
#   build      builds until it is done or the time is up
#   save       packs everything for the next job
#   distrib    checks the result and packs it like the official builds
#
# The environment gives PLATFORM, one of platforms.json, BUILD_VERSION if it is not the one from the file VERSION, and
# JOB_START in seconds since 1970. bash 3.2 has to understand this, because macOS has no newer one.
set -euo pipefail

# shellcheck source=version.sh
source "$(dirname "${BASH_SOURCE[0]}")/version.sh"

TREE_DIR="$RUNNER_TEMP/tree"
RESULT_DIR="$RUNNER_TEMP/result"
# The rest of the six hours is for packing and uploading.
BUILD_MINUTES=300
# Only FFmpeg with the decoders for H.264 and AAC consists of these.
DECODERS="libavcodec/h264dec.c libavcodec/aac/aacdec_float.c"
# Large test data that no build of CEF needs.
UNUSED="third_party/blink/web_tests chrome/test/data content/test/data"

# What differs from the defaults of Chromium and CEF. The first two add the decoders. The official builds
# have the third as well. Symbols are not part of the result, and a warning must not end a long build.
GN_DEFINES="proprietary_codecs=true ffmpeg_branding=Chrome is_official_build=true symbol_level=0 treat_warnings_as_errors=false"
PROFILES=--with-pgo-profiles

case "${PLATFORM:?}" in
  *arm64)
    CPU=arm64
    ARCH_FLAG=--arm64-build
    ARCH_VARIABLE=CEF_ENABLE_ARM64
    ;;
  *64)
    CPU=x64
    ARCH_FLAG=--x64-build
    ARCH_VARIABLE=CEF_ENABLE_AMD64
    ;;
  *) fail "Unknown platform $PLATFORM." ;;
esac
case "$PLATFORM" in
  linuxarm64 | windowsarm64)
    # As in the official builds.
    GN_DEFINES="$GN_DEFINES use_thin_lto=false chrome_pgo_phase=0"
    PROFILES=
    ;;
esac

# What the systems may replace.
PYTHON=python3
after_checkout() { :; }
stop_compilers() { :; }
# Gets the errors of tar and the folder. Succeeds if it could repair what is missing.
repair_unpacked() { return 1; }

# Sets WORK and TARGETS and defines prepare. WORK has to be the same in all jobs of a build, because the
# build files name it.
case "$PLATFORM" in
  linux*) SYSTEM=linux ;;
  macos*) SYSTEM=macos ;;
  *) SYSTEM=windows ;;
esac
# shellcheck source=/dev/null
source "$ROOT/scripts/systems/$SYSTEM.sh"

CONFIGURATION="Release_GN_$CPU"
SRC="$WORK/chromium/src"
OUT="$SRC/out/$CONFIGURATION"
NINJA="$SRC/third_party/ninja/ninja"
export PATH="$WORK/depot_tools:$PATH"

sha256() {
  if command -v shasum > /dev/null; then shasum -a 256 "$@"; else sha256sum "$@"; fi
}

# macOS has a tar without --remove-files.
gnu_tar() {
  if command -v gtar > /dev/null; then gtar "$@"; else tar "$@"; fi
}

show_disk() {
  df -h "$(dirname "$WORK")"
}

fetch() {
  local found source
  mkdir -p "$WORK"
  curl -fsSL --retry 5 -o "$WORK/automate-git.py" \
    "https://raw.githubusercontent.com/chromiumembedded/cef/$CEF_COMMIT/tools/automate/automate-git.py"
  # It would also build, but could not continue in another job.
  "$PYTHON" "$WORK/automate-git.py" --download-dir="$WORK" --depot-tools-dir="$WORK/depot_tools" \
    --branch="$CEF_BRANCH" --checkout="$CEF_COMMIT" --no-chromium-history ${PROFILES:+"$PROFILES"} \
    "$ARCH_FLAG" --no-debug-build --no-build --no-distrib
  # Chromium has its own copy.
  rm -rf "$WORK/cef"
  found="$("$PYTHON" "$SRC/cef/tools/cef_version.py" current | tr -d '\r')"
  [[ "$found" == "$CEF_VERSION" ]] || fail "This is CEF $found instead of $CEF_VERSION."
  after_checkout

  (cd "$SRC/cef" && env GN_DEFINES="$GN_DEFINES" GN_OUT_CONFIGS="$CONFIGURATION" "$ARCH_VARIABLE=1" \
    "$PYTHON" tools/gclient_hook.py)
  cat "$OUT/args.gn"
  # Found out here, a mistake costs an hour instead of a day.
  for source in $DECODERS; do
    grep -rqsF --include='*.ninja' "third_party/ffmpeg/$source" "$OUT/obj/third_party/ffmpeg" ||
      fail "The build would not contain $source."
  done
  remove_unused
  show_disk
}

# Everything that is removed here does not have to be packed in every job.
remove_unused() {
  local removed="$WORK/removed" folder
  for folder in $UNUSED; do
    if [[ -d "$SRC/$folder" ]] && ! grep -qF "../../$folder/" "$OUT/build.ninja.d"; then
      mkdir -p "$removed/$(dirname "$folder")"
      mv "$SRC/$folder" "$removed/$folder"
    fi
  done
  if ! "$NINJA" -C "$OUT" -n "${TARGETS[@]}" > /dev/null; then
    echo "::warning::The build needs some of its test data, so all of it stays."
    for folder in $UNUSED; do
      if [[ -d "$removed/$folder" ]]; then mv "$removed/$folder" "$SRC/$folder"; fi
    done
  fi
  rm -rf "$removed"
}

# Tells the workflow in the output "status" whether the build is "finished" or still "running".
build() {
  local seconds ninja timer result=0 stopped="$RUNNER_TEMP/stopped"
  export DEPOT_TOOLS_UPDATE=0
  rm -f "$stopped"
  seconds=$((JOB_START + BUILD_MINUTES * 60 - $(date +%s)))
  if ((seconds < 600)); then
    echo "status=running" >> "$GITHUB_OUTPUT"
    return
  fi
  echo "Building for up to $((seconds / 60)) minutes"
  NINJA_STATUS="[%p %f/%t %e] " "$NINJA" -C "$OUT" -j "$(getconf _NPROCESSORS_ONLN)" "${TARGETS[@]}" &
  ninja=$!
  # The next job only repeats the steps that did not finish.
  (
    sleep "$seconds"
    kill -0 "$ninja" || exit 0
    touch "$stopped"
    kill -TERM "$ninja"
    stop_compilers
    sleep 600
    kill -KILL "$ninja"
  ) > /dev/null 2>&1 &
  timer=$!
  wait "$ninja" || result=$?
  kill "$timer" 2> /dev/null || true
  wait "$timer" 2> /dev/null || true

  show_disk
  if [[ -f "$stopped" ]]; then
    echo "status=running" >> "$GITHUB_OUTPUT"
  elif ((result == 0)); then
    echo "status=finished" >> "$GITHUB_OUTPUT"
  else
    fail "ninja ended with $result."
  fi
}

# Deletes each file once it is packed, because there is no room for both. A pipe from zstd to split takes
# twice as long on Windows.
save() {
  local archive="$TREE_DIR/tree.tar.zst"
  rm -rf "$TREE_DIR"
  mkdir -p "$TREE_DIR"
  gnu_tar -C "$(dirname "$WORK")" --remove-files -cf - "$(basename "$WORK")" |
    zstd -q -T0 -10 --long=27 -o "$archive"
  split -b 1024m "$archive" "$archive.part-"
  rm "$archive"
  (cd "$TREE_DIR" && sha256 tree.tar.zst.part-* > SHA256SUMS)
  du -sh "$TREE_DIR"
}

restore() {
  local archive="$TREE_DIR/tree.tar.zst" part parent errors="$RUNNER_TEMP/tar-errors" result=0
  parent="$(dirname "$WORK")"
  (cd "$TREE_DIR" && sha256 -c SHA256SUMS)
  for part in "$archive".part-*; do
    cat "$part" >> "$archive"
    rm "$part"
  done
  zstd -d -q --long=27 -c "$archive" | gnu_tar -C "$parent" -xf - 2> "$errors" || result=$?
  rm "$archive"
  cat "$errors" >&2
  ((result == 0)) || repair_unpacked "$errors" "$parent" || fail "tar ended with $result."
  [[ -d "$OUT" ]] || fail "$OUT is missing."
  after_checkout
  show_disk
}

distrib() {
  local source name folder file official="$WORK/distrib"
  export DEPOT_TOOLS_UPDATE=0
  for source in $DECODERS; do
    name="$(basename "$source" .c)"
    [[ -n "$(find "$OUT/obj/third_party/ffmpeg" -name "$name.o" -o -name "$name.obj")" ]] ||
      fail "The build does not contain $source."
  done
  rm -rf "$official" "$RESULT_DIR"
  mkdir -p "$official" "$RESULT_DIR"
  (cd "$SRC/cef/tools" && "$PYTHON" make_distrib.py --output-dir="$official" --ninja-build "$ARCH_FLAG" \
    --minimal --no-symbols --no-docs --no-archive)
  name="cef_binary_${VERSION}_${PLATFORM}_minimal"
  folder="$official/$name"
  mv "$official/cef_binary_${CEF_VERSION}_${PLATFORM}_minimal" "$folder"
  for file in LICENSE.txt CREDITS.html; do
    [[ -s "$folder/$file" ]] || fail "$file is missing."
  done
  "$PYTHON" "$ROOT/scripts/pack.py" "$folder" "$RESULT_DIR/$name.tar.xz"
  cp "$OUT/args.gn" "$RESULT_DIR/$name.args.gn"
  (cd "$RESULT_DIR" && sha256 "$name.tar.xz" > "$name.tar.xz.sha256" && cat "$name.tar.xz.sha256" && ls -l)
}

case "${1:-}" in
  prepare | fetch | restore | build | save | distrib) "$1" ;;
  *) fail "Unknown command ${1:-}." ;;
esac
