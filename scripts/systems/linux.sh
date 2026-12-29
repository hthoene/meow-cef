# shellcheck shell=bash disable=SC2034 # build.sh reads the variables.
# Linux, on a runner with x64 for both processors, because Chromium has no compiler for others.

export CEF_INSTALL_SYSROOT=amd64
if [[ $CPU == arm64 ]]; then CEF_INSTALL_SYSROOT=amd64,arm64; fi
export DEBIAN_FRONTEND=noninteractive

# As in the official builds.
GN_DEFINES="$GN_DEFINES use_sysroot=true is_cfi=false"
# cefclient would need GTK, which the sysroot lacks.
TARGETS=(cefsimple chrome_sandbox)
WORK="${CEF_WORK:-$HOME/cef}"

prepare() {
  local tool
  sudo rm -rf /usr/share/dotnet /usr/local/lib/android /usr/local/share/boost /usr/local/share/chromium \
    /usr/local/share/powershell /usr/share/swift /opt/ghc /usr/local/.ghcup /opt/microsoft /opt/google \
    /opt/az /usr/local/julia* /usr/local/lib/node_modules
  for tool in "$RUNNER_TOOL_CACHE"/*; do
    if [[ "$(basename "$tool")" != Python ]]; then sudo rm -rf "$tool"; fi
  done
  sudo docker image prune --all --force > /dev/null || true
  choose_disk
}

# Some runners have a second, larger disk. The archive for the next job then stays on the first one.
choose_disk() {
  local first second=0
  first="$(df -k --output=avail / | tail -n 1)"
  if mountpoint -q /mnt; then second="$(df -k --output=avail /mnt | tail -n 1)"; fi
  if ((second > first)); then WORK=/mnt/cef; fi
  sudo mkdir -p "$WORK"
  sudo chown "$(id -u):$(id -g)" "$WORK"
  echo "CEF_WORK=$WORK" >> "$GITHUB_ENV"
  df -h || true
}

after_checkout() {
  sudo "$SRC/build/install-build-deps.sh" --no-prompt --no-chromeos-fonts --no-arm --no-nacl
}
