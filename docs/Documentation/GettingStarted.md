# Getting started

## Requirements

### Host

- Haxe 4.3.x (tested with 4.3.7).
- Neko, used by `run.n`, `haxelib run` and hxcpp's build tool.
- `haxelib`.
- `git` and `make`.
- [Lime](https://github.com/openfl/lime) 8.4.0 or newer, either from haxelib (`haxelib install lime`) or a source checkout. lime-switch provides the `switch` handler.
- [libhxcpp](https://github.com/openfl/libhxcpp), **not** stock hxcpp.
- [HxNXRuntime](https://github.com/Slushi-Github/HxNXRuntime).
- Lime's command-line dependencies: `format`, `hxp` and `crossbyte`.
- Optional: [hx_libnx](https://github.com/Slushi-Github/hx_libnx) if the project uses libnx bindings directly from Haxe.

On Windows, run the `haxelib`/`lime` commands from the devkitPro MSYS2 shell. The final NRO step needs GNU `make` and `sh`, which come from it, you can also add the DevKitPro things to your PATH.

Before any Haxe or native work, lime-switch checks `DEVKITPRO`, libnx, the devkitA64 tools, the Switch portlibs, `haxe`, `make`/`sh` and the required haxelibs. Every missing piece is listed at once and the build stops before the Haxe pass and before `make`, instead of failing later with a compilation or linker error.

### DevKitPro

[Install devkitPro](https://devkitpro.org/wiki/Getting_Started) with the `switch-dev` group and set `DEVKITPRO`. The target uses these packages:

| Package | Used for |
|---|---|
| `switch-dev` | devkitA64, libnx, `switch_rules`, `switch-tools` (`nxlink`), `switch-pkg-config` |
| `switch-mesa` | EGL and `glapi` (Mesa on the console; pulls `switch-libdrm_nouveau`) |
| `switch-openal-soft` | OpenAL Soft output |
| `switch-libvorbis` | Vorbis decoding (`vorbis`, `vorbisfile`, pulls `switch-libogg`) |
| `switch-libjpeg-turbo` | JPEG images |
| `switch-ffmpeg` | Video backend (`avformat`, `avcodec`, `swscale`, `swresample`, `avutil`; pulls `switch-dav1d`, `switch-bzip2`, `switch-libass`, `switch-libfribidi`, `switch-freetype`) |
| `switch-harfbuzz` | Text shaping (pulls `switch-freetype`) |
| `switch-curl` | `lime.net` HTTP requests over curl (libcurl with the libnx TLS backend; pulls `switch-zlib`) |
| `switch-sdl2` | SDL2 headers for Lime's SDL backend sources. Pulled by `switch-openal-soft`; its `libSDL2.a` is **not** used, because SDL2 is compiled from the source submodule into `liblime.a` |

Not everything comes from portlibs. Lime compiles its own bundled Cairo, pixman, FreeType, libpng, zlib and LZMA, so `switch-libpng` and `switch-freetype` are not required directly. bzip2, dav1d, libass, libfribidi and the portlib freetype used by HarfBuzz/FFmpeg also arrive transitively with `switch-ffmpeg` and `switch-harfbuzz`; only `avformat`, `avcodec`, `avutil`, `swscale` and `swresample` are linked from FFmpeg, so the extra packages are installed as dependencies but not passed as their own `-l` flags.

```bash
pacman -S --needed switch-dev switch-mesa switch-openal-soft \
  switch-libvorbis switch-libjpeg-turbo switch-ffmpeg switch-harfbuzz switch-curl
```

On Linux and macOS, prefix the command with `dkp-` and use `sudo` if your devkitPro installation requires it.

Compared with the `lime-nx` list, this drops the SDL2 addons (`sdl2_image`, `sdl2_mixer`, `sdl2_net`, `sdl2_ttf`, `sdl2_gfx`), `opus`, `flac`, `modplug`, `mpg123`, `webp`, `glad`, `glm`, `cmake` and `libvorbisidec`: lime-switch uses SDL's OpenGL headers, its own bundled decoders and a plain `switch_rules` Makefile. `curl` **is** required: the build links portlibs' `libcurl.a` (7.69) and compiles with `-DCURL_STATICLIB`, mirroring `curl-config --cflags/--libs` from `/opt/devkitpro/portlibs/switch/bin`. The packages that `lime-nx` lists explicitly but are only needed here as dependencies (`switch-bzip2`, `switch-freetype`, `switch-libogg`, `switch-libdrm_nouveau`, `switch-zlib`, `switch-pkg-config`, `switch-tools`) are pulled in automatically.

## Installation

```bash
# Lime itself (haxelib release)
haxelib install lime
# or, if you prefer a source checkout:
# haxelib git lime https://github.com/openfl/lime

haxelib install format
haxelib install hxp
haxelib install native-desktop 1.2.2
haxelib install native-ipc 1.0.0
haxelib install StageWebView 1.1.2
haxelib install wsproto 1.2.0
haxelib install crossbyte 1.0.1

# libhxcpp + HxNXRuntime
haxelib git libhxcpp https://github.com/openfl/libhxcpp
haxelib run libhxcpp setup
haxelib git hx-nx-runtime https://github.com/Slushi-Github/HxNXRuntime

# lime-switch
haxelib git lime-switch https://github.com/Slushi-Github/lime-switch

# Optional, only for projects using libnx from Haxe
haxelib git hx_libnx https://github.com/Slushi-Github/hx_libnx
```

From a clone of the repository:

```bash
git clone --recursive https://github.com/Slushi-Github/lime-switch
# or, in an existing clone:
git submodule update --init --recursive

haxelib dev lime-switch /path/to/lime-switch
```

If your Lime is a source checkout, build its tools first:

```bash
haxelib run lime rebuild tools
```

Then build the Lime library for the Switch:

```bash
haxelib run lime rebuild switch
```

This produces `lime-switch/project/build/liblime.a`. Run it again after updating Lime or the SDL submodule.

Lime's haxelib release ships the Haxe library and prebuilt ndlls, but not the native `project/` sources (the C/C++ sources and bundled libraries that `liblime.a` is built from). When the active Lime does not provide a complete source tree, `haxelib run lime rebuild switch` downloads only the needed native directories of the matching release tag from GitHub, including the submodules used by `project/Build.xml`, once into `lime-switch/project/limeSource/<version>` and reuses that cache. The app still compiles against the Lime installed from haxelib; you do not have to switch to a Git checkout. A `haxelib git lime` checkout whose submodules were not initialized is handled the same way.

To use a specific Lime source tree instead (offline, a local mirror, or a modified checkout), point `LIME_SWITCH_LIME_SOURCE` at it. The tree must contain `project/` with its submodules populated:

```bash
export LIME_SWITCH_LIME_SOURCE=/path/to/lime
# or in project.xml:
# <haxedef name="LIME_SWITCH_LIME_SOURCE" value="/path/to/lime" />
```

Use `-clean` to force a full native rebuild:

```bash
haxelib run lime rebuild switch -clean
```

`-clean` removes the compiled objects and build output but keeps the downloaded source cache. Delete `lime-switch/project/limeSource` to force a fresh download.

To rebuild lime-switch's own handler (`run.n`) after changing `src/` or `tools/`:

```bash
haxelib run lime rebuild switch --tools
```

This only regenerates `run.n`: it does not touch Lime and does not need devkitPro, just Haxe and the haxelibs. Lime's single-dash target-flag spelling (`-tools`) works too.

## Usage

A minimal `project.xml`:

```xml
<?xml version="1.0" encoding="utf-8"?>
<project>
	<meta title="My Switch App" package="com.example.myswitchapp" version="1.0.0" company="Example" />
	<app main="Main" path="Export" file="MySwitchApp" />

	<haxelib name="lime" />

	<!-- Optional: console IP for `haxelib run lime run switch` -->
	<config:switch ip="192.168.1.140" />
</project>
```

```bash
# Only uild the NRO
haxelib run lime build switch

# Build, and then send over nxlink and stream the console log
haxelib run lime test switch

# Only send the NRO
haxelib run lime run switch

# Override the IP from project.xml (the `=` is required: --ip=1.1.1.1)
haxelib run lime run switch --ip=192.168.1.140

# Package the NRO (and the SD assets, when the project needs them) into
# Export/switch/deploys (does not upload to the console)
haxelib run lime deploy switch
```

`haxelib run lime run switch` blocks while `nxlink -s` streams the log; wrap it in `timeout` on Linux and macOS for scripts, or press Ctrl+C to stop it. The console must be in hbmenu with NetLoader opened. The application closes the nxlink socket on every exit path, including `lime.system.System.exit()`, so `nxlink` stops streaming as soon as the app quits.

### Output

| Path | Contents |
|---|---|
| `Export/switch/haxe/` | Generated HXML used by the Haxe pass |
| `Export/switch/obj/` | Generated `Main.cpp`, `Makefile`, hxcpp objects, `libApplicationMain.a` |
| `Export/switch/bin/<App>.nro` | Final application |
| `Export/switch/bin/SWITCH_ASSETS/icon.jpg` | Project icon as a 256x256 JPEG, embedded into the NRO (add an `<icon path="..." />` entry to `project.xml`; without one, Lime's default icon is used) |
| `Export/switch/bin/SWITCH_ASSETS/romfs/` | Staged assets; embedded into the NRO unless `LIME_SWITCH_ROOT_PATH` is set |
| `Export/switch/deploys/` | Zip packages created by `haxelib run lime deploy switch` |

### Problems?

See [Troubleshooting](./docs/Documentation/Troubleshooting.md).