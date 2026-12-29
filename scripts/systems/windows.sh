# shellcheck shell=bash disable=SC2034 # build.sh reads the variables.
# Windows, in Git Bash on a runner with x64 for both processors.

TARGETS=(cefclient bootstrap bootstrapc)
# As in the official builds.
if [[ $CPU == arm64 ]]; then TARGETS=(cefsimple bootstrap bootstrapc); fi
# The paths in Chromium are long, so this one is short.
WORK="${CEF_WORK:-/c/cef}"
PYTHON=python
# The default is a package that only Google can load.
export DEPOT_TOOLS_WIN_TOOLCHAIN=0

INSTALLER="/c/Program Files (x86)/Microsoft Visual Studio/Installer"

prepare() {
  local tool
  # Some files are in use.
  rm -rf /c/Android "/c/Program Files (x86)/Android" /c/ghcup /c/Strawberry /c/rtools* \
    "/c/Program Files/dotnet" "/c/Program Files/MongoDB" "/c/Program Files/PostgreSQL" \
    /c/msys64 /c/Miniconda /c/tools/php* 2> /dev/null || true
  for tool in "$RUNNER_TOOL_CACHE"/*; do
    if [[ "$(basename "$tool")" != Python ]]; then rm -rf "$tool" 2> /dev/null || true; fi
  done
  choose_drive
  git config --global core.longpaths true
  if ! command -v zstd > /dev/null; then choco install zstandard -y --no-progress; fi
  prepare_visual_studio
}

# Temporary files go to the same drive, because the hooks of Chromium unpack a lot.
choose_drive() {
  local drive=c letter
  if [[ -d /d ]] && (($(free_space /d) > $(free_space /c))); then drive=d; fi
  letter="$(echo "$drive" | tr '[:lower:]' '[:upper:]')"
  WORK="/$drive/cef"
  mkdir -p "/$drive/tmp" "/$drive/vpython"
  {
    echo "CEF_WORK=$WORK"
    printf 'TEMP=%s:\\tmp\n' "$letter"
    printf 'TMP=%s:\\tmp\n' "$letter"
    printf 'VPYTHON_VIRTUALENV_ROOT=%s:\\vpython\n' "$letter"
  } >> "$GITHUB_ENV"
  df -h || true
}

free_space() {
  df -k "$1" | awk 'NR == 2 { print $4 }'
}

visual_studio() {
  "$INSTALLER/vswhere.exe" -latest -products '*' -property "$1" | tr -d '\r'
}

# CEF makes Chromium insist on the version in GYP_MSVS_VERSION.
prepare_visual_studio() {
  local path version year component
  path="$(visual_studio installationPath)"
  version="$(visual_studio installationVersion)"
  case "$version" in
    17.*) year=2022 ;;
    18.*) year=2026 ;;
    *) fail "Visual Studio $version is unknown here." ;;
  esac
  echo "Visual Studio $version in $path"
  printf 'GYP_MSVS_VERSION=%s\nvs%s_install=%s\n' "$year" "$year" "$path" >> "$GITHUB_ENV"
  if ! has_libraries "$path"; then
    for component in Microsoft.VisualStudio.Component.VC.Tools.ARM64 Microsoft.VisualStudio.Component.VC.ATL.ARM64; do
      "$INSTALLER/setup.exe" modify --installPath "$path" --add "$component" --quiet --norestart --nocache
    done
    has_libraries "$path" || fail "Visual Studio has no libraries for $CPU."
  fi
}

has_libraries() {
  local tools
  for tools in "$(cygpath -u "$1")"/VC/Tools/MSVC/*; do
    if [[ -d "$tools/lib/$CPU" && -d "$tools/atlmfc/lib/$CPU" ]]; then return 0; fi
  done
  return 1
}

# Installs the SDK that Chromium names, with its tools for debugging, whose dbghelp.dll it needs.
after_checkout() {
  local kits="/c/Program Files (x86)/Windows Kits/10" version address
  version="$(sed -n "s/^SDK_VERSION = '\(.*\)'/\1/p" "$SRC/build/vs_toolchain.py" | tr -d '\r')"
  if [[ -d "$kits/Lib/$version/um/$CPU" && -f "$kits/Debuggers/$CPU/dbghelp.dll" ]]; then return; fi
  # From https://learn.microsoft.com/windows/apps/windows-sdk/downloads
  case "$version" in
    10.0.28000.0) address="https://go.microsoft.com/fwlink/?linkid=2382519" ;;
    10.0.26100.0) address="https://go.microsoft.com/fwlink/?linkid=2382321" ;;
    *) fail "Chromium needs the Windows SDK $version, whose address is missing here." ;;
  esac
  echo "Installing the Windows SDK $version"
  curl -fsSL --retry 5 -o "$RUNNER_TEMP/winsdksetup.exe" "$address"
  "$RUNNER_TEMP/winsdksetup.exe" //features + //quiet //norestart //ceip off
  [[ -d "$kits/Lib/$version/um/$CPU" && -f "$kits/Debuggers/$CPU/dbghelp.dll" ]] ||
    fail "The Windows SDK $version is incomplete."
}

# Signals of Git Bash do not reach the programs of Windows.
stop_compilers() {
  local program
  taskkill //F //T //IM ninja.exe > /dev/null 2>&1 || true
  for program in clang-cl.exe lld-link.exe; do
    taskkill //F //IM "$program" > /dev/null 2>&1 || true
  done
}

# tar copies what a link points to, which fails if that comes later in the archive.
repair_unpacked() {
  local line link target others pattern="^tar: (.+): Cannot create symlink to '(.+)': No such file or directory$"
  others="$(grep -Ev "Cannot create symlink to|Exiting with failure status" "$1" || true)"
  [[ -z "$others" ]] || return 1
  while IFS= read -r line; do
    [[ $line =~ $pattern ]] || continue
    link="$2/${BASH_REMATCH[1]}"
    target="${BASH_REMATCH[2]}"
    rm -rf "$link"
    (
      cd "$(dirname "$link")" || exit 0
      if MSYS=winsymlinks:nativestrict ln -s "$target" "$(basename "$link")" 2> /dev/null; then exit 0; fi
      if [[ -e $target ]]; then cp -r "$target" "$(basename "$link")"; else echo "Nothing at $target for $link"; fi
    )
  done < "$1"
}
