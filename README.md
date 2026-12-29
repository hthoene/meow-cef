# meow-cef

Builds of the [Chromium Embedded Framework](https://github.com/chromiumembedded/cef) (CEF) for the
[Meow](https://github.com/hthoene/meow) browser, with the decoders for H.264 and AAC that most MP4
videos need. The [official builds](https://cef-builds.spotifycdn.com/index.html)
[leave them out](https://github.com/chromiumembedded/cef/issues/3559).

CEF and Chromium are not modified. There are no patches here, only other flags for the build. This
project is not affiliated with CEF or Chromium.

## Releases

A version like `156.0.35+gee5e2fa+chromium-156.0.8078.149+meow.1` is the one of CEF with `+meow.` and a
number. That number grows when the same CEF is built with other flags. For each platform, a release has

- `cef_binary_<version>_<platform>_minimal.tar.xz`, with the same layout as the official minimal build
- its SHA-256 checksum, `….tar.xz.sha256`
- all arguments of the build, `….args.gn`

A platform is added as soon as it is built. The release stays a pre-release until all of `platforms.json`
are there. An archive never changes once it is published.

## Flags

| Flag                                                | Reason                                                  |
| --------------------------------------------------- | ------------------------------------------------------- |
| `proprietary_codecs=true` `ffmpeg_branding=Chrome`  | **The difference:** adds H.264, AAC and what belongs to them |
| `symbol_level=0`                                    | No debug symbols, which are not part of a minimal build |
| `treat_warnings_as_errors=false`                    | A warning does not end a build of many hours            |
| `is_official_build=true`                            | As in the official builds                               |
| `use_sysroot=true` `is_cfi=false`                   | As in the official builds for Linux                     |
| `use_thin_lto=false` `chrome_pgo_phase=0`           | As in the official builds for Linux and Windows on ARM  |

All other platforms are optimized with ThinLTO and the profiles of Chromium, as the official builds are.
CEF adds [its own arguments](https://github.com/chromiumembedded/cef/blob/master/tools/gn_args.py).

## Start a build

The workflow **Watch** looks for a newer official build of the same branch every day, writes it into
`VERSION` and starts **Build**. To start one by hand, for example for a new branch:

1. Write the version into `VERSION`, with `+meow.1` at the end.
2. For a new branch, compare `XCODE` in `scripts/systems/macos.sh` and the Windows SDK in
   `scripts/systems/windows.sh` with the
   [requirements of CEF](https://chromiumembedded.github.io/cef/branches_and_building). The first job
   fails if one is missing.
3. Run the workflow **Build**, for example with `gh workflow run build.yml`. Without inputs it builds
   `VERSION` for all platforms.

A build takes between 8 and 35 hours, depending on the platform, on the free runners of GitHub. A job may
only run for six, so each platform is a chain of jobs that hand over everything as an artifact. If a job
fails by chance, **Re-run failed jobs** continues there. If something here has to be corrected first, a
new run with `resume_run` and `resume_job` continues with what the old one has left, for five days.

## Licences and patents

The content of this repository is under the [Apache License 2.0](LICENSE). The scripts and workflows are
adapted from [BoCEFwPC](https://github.com/KodeinKoders/BoCEFwPC) under the [MIT License](scripts/LICENSE).

The builds are under the licences of CEF, Chromium and the projects that these contain. Each archive has
them in `LICENSE.txt` and `CREDITS.html`.

H.264 and AAC are covered by patents.
