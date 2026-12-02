# Minimal LGPL 2.1 FFmpeg for 64-bit Windows

This recipe builds FFmpeg 8.0.4 as shared libraries for 64-bit Windows with two
external libraries, libvpx and zlib, and nothing else. It is configured without
`--enable-gpl`, `--enable-nonfree` and `--enable-version3`, so the result is
under the GNU LGPL version 2.1 or later. It contains no network code and no
capture or playback devices.

The DLLs are `avcodec-62.dll`, `avdevice-62.dll`, `avfilter-11.dll`,
`avformat-62.dll`, `avutil-60.dll`, `swresample-6.dll` and `swscale-9.dll`.
They depend only on each other and on Windows.

## Files

| File | Purpose |
| --- | --- |
| `build-ffmpeg-lgpl.yml` | GitHub Actions workflow. In a repository of its own it goes to `.github/workflows/`. |
| `build_ffmpeg.sh` | The build: checks each source archive's SHA-256, cross-compiles zlib, libvpx and FFmpeg with MinGW-w64 on Linux, collects the license texts and writes `BUILD_INFO.txt`. |
| `check_build.py` | Checks the DLLs before they are published: exports, dependencies, configuration, no FFTW code. |
| `pyav_imports.json` | The FFmpeg symbols that the extension modules of the PyAV 16.1.0 wheel for CPython 3.12 on Windows import. The DLLs must export all of them. |

## Sources

| Archive | Origin | Verification |
| --- | --- | --- |
| `ffmpeg-8.0.4.tar.xz` | `https://ffmpeg.org/releases/` | The `.asc` signature against FFmpeg's release key `FCF986EA15E6E293A5644F10B4322F04D67658D8`, and a pinned SHA-256 |
| `libvpx-1.17.0.tar.gz` | The `v1.17.0` tag archive of `github.com/webmproject/libvpx` | A pinned SHA-256; the project publishes no checksum or signature |
| `zlib-1.3.1.tar.xz` | The `v1.3.1` release of `github.com/madler/zlib` | A pinned SHA-256 |

The pins are in `build_ffmpeg.sh`. A changed archive stops the build.

## Running it

In a repository that holds these four files (the workflow under
`.github/workflows/`, the other three at the root), start the workflow
"Build LGPL FFmpeg" by hand. It runs two jobs:

- `main` builds with the version string `yuneify-lgpl`.
- `replacement` builds the same source and configuration with the version
  string `yuneify-replacement-test`. It exists so that replacing the libraries
  can be tested with a second, distinguishable build.

Each job uploads one archive, `ffmpeg-8.0.4-lgpl21-win64-shared-<job>.zip`, and
prints its SHA-256 in the "Package" step and in the job summary. An artifact
download wraps that archive in another zip; the printed SHA-256 is that of the
inner archive.

Each archive holds `bin/` with the seven DLLs, `licenses/` with the license
texts of FFmpeg, libvpx, zlib and the toolchain runtime, `BUILD_INFO.txt` with
the exact configure lines, tool versions and DLL hashes, `ffmpeg-config.h`, and
a copy of the recipe.

Before the first run, replace the `@v4` tags of the two actions in the workflow
with the commit hashes of those releases.

## What is linked statically

The MinGW-w64 runtime, winpthreads (libvpx uses it) and GCC's libgcc are linked
into the DLLs so that no further DLL is needed. Their license files, as the
build machine's distribution ships them, are in `licenses/toolchain-*`.

## Rebuilding with changes

Change the source archive or the configure options in `build_ffmpeg.sh`, update
the pin if the archive changed, and run the workflow, or run the script on any
Linux machine with `mingw-w64`, `nasm`, `make` and `pkg-config`:

```sh
bash build_ffmpeg.sh <folder with the three archives> out my-build
python3 check_build.py out/bin pyav_imports.json
```

Keep `--enable-shared` and the library major versions, or the DLL names change.
