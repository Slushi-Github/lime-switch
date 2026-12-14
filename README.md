<h1 align="center">Lime-Switch</h1>
<h2 align="center">A Nintendo Switch target for Lime</h2>

Patching Lime every time I need or want a new version of Lime is a lot of work... Why not add the target from outside Lime? You can already with official Lime but under a NDA... What about the homebrew community?

Well, this is lime-switch, a Nintendo Switch target for [Lime](https://github.com/openfl/lime), shipped as an external target handler **without forking Lime**.

Lime's checkout stays untouched: lime-switch provides the `switch` handler, builds Lime's native runtime as a static `liblime.a` for devkitA64/libnx, and links the final NRO with devkitPro's own rules. Lime stays clean, so it can be updated independently, and every Switch-specific change lives in this library.

> **Requires libhxcpp and HxNXRuntime.** Stock `hxcpp` is rejected by the runtime; use [libhxcpp](https://github.com/openfl/libhxcpp) with [HxNXRuntime](https://github.com/Slushi-Github/HxNXRuntime).

> **Status:** experimental, tested on real hardware with Haxe 4.3.7, libhxcpp 6.0.0, Lime 8.4.0 and current devkitPro.

> **About the future of `lime-nx` and `hxcpp-nx`:** I'm planning to keep lime-switch as a separate target handler for the moment, and to make Lime and libhxcpp more feature-complete. The current version is a proof-of-concept; this is a very different way for me of integrating the Switch support into Lime, but I think it's the future and the best way to support creating homebrew with Haxe and Lime on the Switch.

## What it does

- Registers the `switch` target through Lime's target-handler mechanism (`<target name="switch" handler="lime-switch" />`).
- Builds Lime's native runtime as `liblime.a` for `aarch64-none-elf`:
  - uses the active Lime checkout as the source tree, through a generated workspace with symlinks (`project/src`, `project/include`, `project/lib`),
  - replaces the host-specific translation units with Switch overrides (`filterout="lime-switch"`),
  - compiles Lime's bundled Cairo, pixman, FreeType, libpng, zlib and LZMA,
  - compiles **SDL2 from source** into the same archive instead of linking devkitPro's prebuilt `libSDL2.a`.
- Packs project assets into RomFS, mounts `romfs:/` at startup and redirects Lime's application directory there, without patching Lime.
- Provides a Switch audio path based on OpenAL Soft, SDL_sound is not built.
- Adds an FFmpeg-based video backend (`NXVideoBackend`) for `lime.media.VideoDecoder`.
- Defaults to OpenGL ES 3.2, but a project can opt into desktop OpenGL 4.3 (compatibility profile) or even Vulkan with a Haxe define, without rebuilding `liblime.a`.
- Refuses to start in applet mode when the project opts in (`LIME_SWITCH_NO_APPLET`), with a graphical notice and a clean return to hbmenu.
- Deploys over the network with `nxlink` (`haxelib run lime run switch`) and packages a distributable zip in `Export/switch/deploys` (`haxelib run lime deploy switch`), with the NRO, the SD assets when the project needs them and a generated instructions file.
- Supports `haxelib run lime rebuild switch -clean`, which wipes the native objects and the archive before rebuilding.

## What changes

### Compared to `lime-nx`

| Area | `lime-nx` | `lime-switch` |
|---|---|---|
| Lime | Full fork | External target handler, Lime unmodified |
| hxcpp | `hxcpp-nx` fork | `libhxcpp` + `HxNXRuntime` |
| SDL2 | devkitPro's prebuilt `libSDL2.a` | Compiled from the SDL submodule into `liblime.a` |
| Native build | Patched Lime `project/` | Generated workspace + `templates/switch/Build.xml` |
| Native libs | SDL2 and its addons from portlibs | SDL2 compiled into `liblime.a`; only FFmpeg/HarfBuzz/OpenAL/Vorbis/JPEG portlibs |
| OpenGL | GLES only | GLES by default; desktop GL 4.3 opt-in per project |
| `project.xml` workarounds | `lime-opengl`, `lime-cairo`, `LIME_CAIRO` needed | Built into `include.xml` |
| `rebuild -clean` | Not honored by Lime | Wipes `project/obj` and `project/build` |
| Dependencies | Large `lime-nx` package list | Smaller list, no SDL2 addons/curl/opus extras |

### Compared to stock Lime

- Adds the `switch` target and its `SwitchPlatform` implementation.
- Changes the native build output from a desktop shared library to a static `liblime.a`.
- Forces OpenGL only (`lime-opengl`) and OpenAL Soft (`lime-openalsoft`, `lime-openal`).
- Enables `HXCPP_HX_NX_SYS_EXTRA` so Lime can change the process directory to `romfs:/`.
- Removes `lime-curl` (curl is not compiled for this target).
- Removes `lime_sdl_sound` from the Haxe build, because SDL_sound is not part of the Switch runtime.
- Overrides `SDLWindow`, `WindowAppearance`, `System` and `OpenGLBindings` to drop X11/GLX/dlopen paths.

## Requirements

### Host

- Haxe 4.3.x (tested with 4.3.7).
- Neko, used by `run.n`, `haxelib run` and hxcpp's build tool.
- `haxelib`.
- `git` and `make`.
- [Lime](https://github.com/openfl/lime) 8.4.0 `develop` (The 8.4.0 version it's not on Haxelib yet), Or a checkout or release that already registers the `switch` handler.
- [libhxcpp](https://github.com/openfl/libhxcpp), **not** stock hxcpp.
- [HxNXRuntime](https://github.com/Slushi-Github/HxNXRuntime).
- Lime's command-line dependencies: `format`, `hxp` and `crossbyte`.
- Optional: [hx_libnx](https://github.com/Slushi-Github/hx_libnx) if the project uses libnx bindings directly from Haxe.

On Windows, run the `haxelib`/`lime` commands from the devkitPro MSYS2 shell. The final NRO step needs GNU `make` and `sh`, which come from it, you can also add the DevKitPro things to your PATH.

Before any Haxe or native work, lime-switch checks `DEVKITPRO`, libnx, the devkitA64 tools, the Switch portlibs, `haxe`, `make`/`sh` and the required haxelibs. Every missing piece is listed at once and the build stops before the Haxe pass and before `make`, instead of failing later with a linker error.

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
| `switch-sdl2` | SDL2 headers for Lime's SDL backend sources. Pulled by `switch-openal-soft`; its `libSDL2.a` is **not** used, because SDL2 is compiled from the source submodule into `liblime.a` |

Not everything comes from portlibs. Lime compiles its own bundled Cairo, pixman, FreeType, libpng, zlib and LZMA, so `switch-libpng` and `switch-freetype` are not required directly. bzip2, dav1d, libass, libfribidi and the portlib freetype used by HarfBuzz/FFmpeg also arrive transitively with `switch-ffmpeg` and `switch-harfbuzz`; only `avformat`, `avcodec`, `avutil`, `swscale` and `swresample` are linked from FFmpeg, so the extra packages are installed as dependencies but not passed as their own `-l` flags.

```bash
pacman -S --needed switch-dev switch-mesa switch-openal-soft \
  switch-libvorbis switch-libjpeg-turbo switch-ffmpeg switch-harfbuzz
```

On Linux and macOS, prefix the command with `dkp-` and use `sudo` if your devkitPro installation requires it.

Compared with the `lime-nx` list, this drops the SDL2 addons (`sdl2_image`, `sdl2_mixer`, `sdl2_net`, `sdl2_ttf`, `sdl2_gfx`), `curl`, `opus`, `flac`, `modplug`, `mpg123`, `webp`, `glad`, `glm`, `cmake` and `libvorbisidec`: lime-switch uses SDL's OpenGL headers, its own bundled decoders and a plain `switch_rules` Makefile. The packages that `lime-nx` lists explicitly but are only needed here as dependencies (`switch-bzip2`, `switch-freetype`, `switch-libogg`, `switch-libdrm_nouveau`, `switch-zlib`, `switch-pkg-config`, `switch-tools`) are pulled in automatically.

## Installation

```bash
# Lime tools (skip the ones your Lime install already provides)
haxelib install format
haxelib install hxp
haxelib install crossbyte

# Lime itself, either a release or a checkout
haxelib git lime https://github.com/openfl/lime
# or:
haxelib dev lime /path/to/lime

# libhxcpp + HxNXRuntime
haxelib git libhxcpp https://github.com/openfl/libhxcpp
haxelib run libhxcpp setup
haxelib git hx-nx-runtime https://github.com/Slushi-Github/HxNXRuntime

# lime-switch
haxelib git lime-switch https://github.com/Slushi-Github/lime-switch

# Optional, only for projects using libnx from Haxe
haxelib git hx_libnx https://github.com/Slushi-Github/hx_libnx
```

Using `haxelib install lime` won't work until Lime 8.4.0 is officially released.

From a clone of the repository:

```bash
git clone --recursive https://github.com/Slushi-Github/lime-switch
# or, in an existing clone:
git submodule update --init --recursive

haxelib dev lime-switch /path/to/lime-switch
```

Build the native runtime once per Lime checkout:

```bash
haxelib run lime rebuild switch
```

This produces `lime-switch/project/build/liblime.a`. Run it again after updating Lime or the SDL submodule. Use `-clean` to force a full rebuild:

```bash
haxelib run lime rebuild switch -clean
```

To rebuild lime-switch's own handler (`run.n`) after changing `tools/` or `src/switchlib/`:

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
# Build the NRO
haxelib run lime build switch

# Build, send over nxlink and stream the console log
haxelib run lime run switch

# Override the IP from project.xml (the `=` is required: --ip=1.1.1.1)
haxelib run lime run switch --ip=192.168.1.140

# Package the NRO (and the SD assets, when the project needs them) into
# Export/switch/deploys (does not upload to the console)
haxelib run lime deploy switch

# Remove Export/switch
haxelib run lime clean switch
```

`haxelib run lime run switch` blocks while `nxlink -s` streams the log; wrap it in `timeout` on Linux and macOS for scripts, or press Ctrl+C to stop it. Stopping `nxlink` with Ctrl+C is treated as a normal end, not as an error; the connection error is only reported when `nxlink` cannot reach the console. The console must be in hbmenu with NetLoader opened. The application closes the nxlink socket on every exit path, including `lime.system.System.exit()`, so `nxlink` stops streaming as soon as the app quits.

### Output

| Path | Contents |
|---|---|
| `Export/switch/haxe/` | Generated HXML used by the Haxe pass |
| `Export/switch/obj/` | Generated `Main.cpp`, `Makefile`, hxcpp objects, `libApplicationMain.a` |
| `Export/switch/bin/<App>.nro` | Final application |
| `Export/switch/bin/SWITCH_ASSETS/romfs/` | Staged assets; embedded into the NRO unless `LIME_SWITCH_ROOT_PATH` is set |
| `Export/switch/deploys/` | Zip packages created by `haxelib run lime deploy switch` |

### Default window settings (opt-out)

By default lime-switch applies Switch-friendly window settings: landscape, fullscreen, resizable and the console's native resolution (`0x0`). To define your own `<window>` in the project instead:

```xml
<haxedef name="LIME_SWITCH_NO_DEFAULT_WINDOW_SETTINGS" />
```

The define only removes lime-switch's `<window>` block; every other Switch define and the `hx-nx-runtime` dependency stay active. Use it when the project sets its own orientation, size or fullscreen mode.

### Desktop OpenGL (opt-in)

By default the app gets an OpenGL ES 3.2 context on Switch. To request OpenGL 4.3 desktop compatibility profile, you can define:

```xml
<haxedef name="LIME_SWITCH_DESKTOP_GL" />
```
SDL reads the define when it creates the context, so no native rebuild is needed.

Compatibility profile is used on purpose: Lime/OpenFL shaders are GLSL 1.10/1.20, which a core profile rejects.

### Vulkan (opt-in)

#### Submodules

Vulkan needs the submodules initialized: `project/switchLibs/sdl` (the [Slushi-Github/SDL](https://github.com/Slushi-Github/SDL) fork, which carries the Switch Vulkan backend) and `project/switchLibs/mesa-switch` (pinned Mesa checkout, used for the headers and an optional from-source build):

```bash
git submodule update --init --recursive
```

Everything else from the [Installation](#installation) and [Requirements](#requirements) sections above applies unchanged. The only extra host tools are `curl` and `tar` on PATH (both ship with Windows 10+ and every Unix), used to fetch the prebuilt Vulkan runtime when it is not staged yet; Docker is optional and only needed to build Mesa from source.

#### Enable Vulkan in a project

`liblime.a` is built once with **OpenGL and Vulkan in the same archive** (SDL's Switch Vulkan backend plus Lime's `VKRenderer`). Enabling Vulkan never requires rebuilding the native library; only the app changes. Two defines are needed in the app's `project.xml`:

```xml
<define name="vulkan" />
<haxedef name="lime_vulkan" />
```

* `lime_vulkan`: the Haxe side compiles Lime's Vulkan classes (`VulkanRenderContext`, `VKSurface`, ...), and the final NRO link adds `project/build/vulkan/lib/libvulkan.a` plus its dependencies (`expat`, `zstd`).
* `vulkan`: makes windows that do not name a context type default to Vulkan instead of OpenGL. Without it you still get an OpenGL window, even with `lime_vulkan`.

Apps without the defines never link `libvulkan.a`, and SDL falls back to OpenGL.

#### Runtime staging (first build only)

The static runtime (loaderless NVK built from `mesa-switch`, with `VK_NN_vi_surface`) is staged automatically on the first `-Dlime_vulkan` build, from Haxe (`src/switchlib/VulkanRuntime.hx`, same on Windows and Unix). Sources are tried in this order: an already staged copy, `MESA_SWITCH_PREBUILT`, an existing Mesa build tree, the prebuilt nvk-switch release downloaded with `curl`/`tar`, or a Docker build when `docker` is on PATH. Set `LIME_SWITCH_VULKAN_FORCE=1` to force a restage, and `MESA_SWITCH_PREBUILT=/path/to/prefix` to stage from a local prefix containing `lib/libvulkan.a` and `include/vulkan/` instead of downloading.

```bash
haxelib run lime build switch   # stages the Vulkan runtime on first build
haxelib run lime run switch     # build, send over nxlink and run
```

It writes `project/build/vulkan/lib/libvulkan.a` and `include/vulkan/` (git-ignored). Presentations go through `vkCreateViSurfaceNN` on libnx's default `NWindow`.

NVK treats the Switch's integrated Maxwell GPU as non-conformant, so this is an experimental driver.

### Applet-mode guard (opt-in)

Applet mode (the one the Album uses) gives the process less memory than a full application. Large applications can run out of memory there and take the console down. To refuse to start in applet mode define the following:

```xml
<haxedef name="LIME_SWITCH_NO_APPLET" />
```

A normal application continues as usual, while a library applet gets a graphical notice, then exits cleanly.

### External asset root

By default assets are packed into the NRO's RomFS, mounted at `romfs:/`, and the process directory is switched there at startup.

To keep assets outside the NRO:

```xml
<haxedef name="LIME_SWITCH_ROOT_PATH" value="sdmc:/switch/MySwitchApp" />
```

Assets are then still staged in `Export/switch/bin/SWITCH_ASSETS/romfs` but are **not embedded**; copy that folder to the SD card yourself, or let `haxelib run lime deploy switch` put it in the package (see below). `LIME_SWITCH_ROOT_PATH` can also come from the environment.

The same root holds writable data, so saves and other writable files land on the SD card too. Assets are read from `<root>/APP_CONTENT/`, and `applicationStorageDirectory` is set to `<root>/LimeSwitchData/<company>/<app>/`, the Switch equivalent of the desktop `<shared>/<company>/<app>/`; So something like Flixel's `FlxSave` climbs three levels from there, and saves end up in `<root>/LimeSwitchData/<company>/<app>/`. `Application.meta` is not available when the root is set, so the folder starts as `<root>/LimeSwitchData/<nro name>/` and is refined when the first window is created. A missing `APP_CONTENT` is reported with `window.alert` in application mode and through the crash handler in applet mode. Without the define, the writable root is the folder that contains the NRO (read from `Sys.programPath()`), while assets stay in RomFS.

```text
sdmc:/switch/MySwitchApp/
├── APP_CONTENT/        assets (read by the app)
└── LimeSwitchData/     saves and other writable data
```

### Downloading missing assets

When `LIME_SWITCH_ROOT_PATH` is set and `<root>/APP_CONTENT/` does not exist, the app can fetch it instead of failing. The NRO then starts with a small download screen and begins the normal startup only after the archive has been extracted and validated:

```xml
<haxedef name="LIME_SWITCH_DOWNLOAD_ASSETS_URL" value="https://example.com/MySwitchApp-assets.zip" />
```

Only the URL is required. Every define starts with `LIME_SWITCH_DOWNLOAD_ASSETS_`:

| Define | Required | Meaning |
| --- | --- | --- |
| `LIME_SWITCH_DOWNLOAD_ASSETS_URL` | yes | URL of the ZIP archive. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_TITLE` | no | Screen title. Defaults to `Downloading assets`. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_MESSAGE` | no | Extra line under the title, for credits or instructions. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_LOGO` | no | Image path **relative to the project root**. PNG/JPEG work; a broken image is ignored. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_SHA256` | no | Fixed SHA-256 of the archive (lowercase hex). Used when no signature URL is configured. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_BAR_COLORS` | no | Progress bar gradient, comma separated hex (`0x35D0F0,#4C9BE8,...`). At least two colours; anything else falls back to the default cyan -> violet. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_URL` | no | URL of the small text file listing the archive SHA-256 per app version. Enables the update check (see below). |
| `LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_FILE` | no | Name of that file **inside `APP_CONTENT`**. Defaults to `assets.sha256`. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_OPTIONAL` | no | Lets the user skip an available update. Without it, updates are mandatory. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_RESTART` | no | After installing assets, shows a short notice and exits back to the homebrew menu. The user relaunches the app to finish with the new files. |
| `LIME_SWITCH_DOWNLOAD_ASSETS_BACKGROUND` | no | Screen background colour (hex). Defaults to `0x101018` (dark blue-grey). |
| `LIME_SWITCH_DOWNLOAD_ASSETS_TEXT_COLOR` | no | Global text colour for title, message, status, hint (hex). Defaults to `0xFFFFFF` (white). |
| `LIME_SWITCH_DOWNLOAD_ASSETS_ERROR_COLOR` | no | Error/prompt text colour (hex). Defaults to `0xFF6B6B` (soft red). |

The archive contains the contents of `APP_CONTENT`, either flat or inside a single top-level folder (that folder is stripped). Entries are extracted one by one, checking size and CRC-32 of each; a failure deletes the partial extraction. The extraction goes to `APP_CONTENT.tmp` and is renamed to `APP_CONTENT` only when every entry passed, so an interrupted download never leaves a half-written folder behind. The ZIP is deleted afterwards and startup continues with the normal preloader.

With `LIME_SWITCH_DOWNLOAD_ASSETS_RESTART` defined, startup does **not** continue after installing the assets. The screen shows `Assets installed. Restart the app to finish.` for a moment and then the app exits, returning to the homebrew menu; launching it again starts normally with the new files. It only applies when something was actually installed, so an app whose assets are already up to date starts normally. This is useful when the game reads or caches files during startup that would otherwise stay stale until the next launch.

The screen shows the download progress and then the extraction progress. If something fails it shows the error and stays there.

Because the download screen is an OpenFL UI, this define only works in OpenFL builds. Building a bare Lime project with it stops the compilation with an error saying that build mode is not supported. In applet mode the screen is never shown; the missing `APP_CONTENT` is still reported through the crash handler.

#### Checking for updates

With `LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_URL` set, the app checks on every boot whether the installed assets belong to its own version. The remote file maps each app version to an assets id and to the SHA-256 of its archive:

```
# app version   assets id     sha256 of the archive
1.2.0           2026-11-26    75dfb5bfad817f104c7087d72227ca664035e4bbe4d16c7e08fd6018c84e88bc
1.3.0           2026-12-04    9c1e2b8f...
```

The third column is optional: without it the download is not verified, but the update check still works.

A file with the same name (`LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_FILE`) must also be inside `APP_CONTENT`, so it travels inside the ZIP. That **local** copy holds just the assets id, one value:

```
2026-11-26
```

On boot the app reads the line for **its own** `Application.meta.version` and:

- the ids match -> nothing happens, the app starts;
- they differ, or the local file is missing -> the update prompt appears;
- the table has no line for that version -> nothing happens. A release for a newer app version is ignored, so an NRO that is still on the store never downloads assets it cannot use.

The prompt always asks before touching anything:

You can press **B** to skip it, only when `LIME_SWITCH_DOWNLOAD_ASSETS_OPTIONAL` is defined. The choice is remembered until the signature changes. Without that define the update is mandatory and B exits the app.

The check gives up after 8 seconds; if the server cannot be reached, the installed assets are used and the app starts normally instead of blocking on the network.

#### Generating the files

`haxelib run lime deploy switch -args --assets-only` prepares everything without touching or requiring the NRO:

- writes the signature file into the staged assets (`romfs/assets.sha256`), so it also travels inside the ZIP;
- packs `deploys/<App>-assets.zip`;
- updates `deploys/assets-table.txt` (only needed for `_SIGNATURE_URL`);
- prints the exact line to paste into `Project.xml`:

```
Paste this into Project.xml so the app can detect old assets:
  <haxedef name="LIME_SWITCH_DOWNLOAD_ASSETS_SHA256" value="c1f0…" />
```

That value is a fingerprint of the assets content, not of the ZIP.

Typical cycle:

```bash
haxelib run lime build switch          # stages the current assets
haxelib run lime deploy switch -args --assets-only
# paste the printed define (only when it changed)
haxelib run lime build switch          # bakes the signature into the NRO
```

When `_SIGNATURE_URL` is not set, the check is local: the signature baked into the NRO is compared with `<APP_CONTENT>/assets.sha256`, with no network involved.

#### Updates keep user files

An update is a **merge**, not a replacement. Only the files present in the archive are overwritten, so anything else the user added inside `APP_CONTENT` survives. New files are added; files that were removed from the archive are not deleted...

#### Text and font

The download screen draws its text with a bitmap font baked into the library, so the NRO needs no font file and no FreeType at runtime. The font is **DejaVu Sans Mono (Book)**, rasterised at 24 px into 15×30 px cells and stored as a base64 PNG atlas in `assets/ATLAS_PNG.txt`. It covers ASCII and Latin-1 (which includes accents and `ñ`). Characters outside that set are drawn as `?`.

The atlas is only a rendering of the font, but the font licence still applies; the full text is in [Font license](#font-license).

### Packaging for distribution

`haxelib run lime deploy switch` packs the built NRO into `Export/switch/deploys`, ready to hand to someone else. It does not build and it does not upload anything, so run `haxelib run lime build switch` first.

```
MySwitchApp_0.0.1_2026-11-25_12-41-12.zip
├── MySwitchApp.nro
├── INSTRUCTIONS.txt
└── COPY_CONTENT_TO_SD/
    └── switch/MySwitchApp/APP_CONTENT/…  (assets, only when LIME_SWITCH_ROOT_PATH is set)
```

The file name is `<app>_<version>_<date>_<time>.zip`: the `app` file name, the project version and the moment the package was created. Characters that are not safe in a file name become `_`.

`COPY_CONTENT_TO_SD` only appears when the assets are not embedded in the NRO, that is, when `LIME_SWITCH_ROOT_PATH` is set and the staged RomFS contains files. Its contents mirror the path relative to the SD root, so the whole folder can be copied to the card in one go. Without `LIME_SWITCH_ROOT_PATH` the assets live inside the NRO and the folder is omitted.

`INSTRUCTIONS.txt` is generated from the project, so it only mentions the steps that build actually needs:

- where to copy the NRO (`sdmc:/switch/<App>.nro`),
- whether the SD assets must be copied, and the exact path they create,
- that the app has to be started in application mode, when `LIME_SWITCH_NO_APPLET` is defined,
- where the crash report goes: `<LIME_SWITCH_ROOT_PATH>/nativeCrashes` when the root is set (written as soon as the crash happens), or the runtime default saved with MINUS otherwise.

On Linux and macOS the zip is created with the `zip` program, which must be installed. On Windows the archive is written by hxp itself, so there is nothing extra to install.

### Extra native libraries

Add libraries to the NRO link process with:

```xml
<config:switch libs="curl,z" />
```

Each entry becomes `-lcurl`, `-lz`, and so on. Make sure the library is available in devkitPro's portlibs.

Before compiling, lime-switch checks that every requested library resolves to a `lib<name>.a` in the linker's search paths (`$DEVKITPRO/portlibs/switch/lib`, `$DEVKITPRO/libnx/lib`, `lime-switch/project/build` and the toolchain's own directories). A missing library stops the build before Haxe and `make`, naming the library instead of failing later with undefined symbols.

## What it does in detail

lime-switch is an external target handler: Lime serializes the parsed `HXProject`, then runs the handler declared for `switch` (`lime-switch`) (So, no, if a Lime lib (Like a fork) not has a handler for `switch`, this won't work, you will have to do something like lime-nx). `run.n` starts `switchlib.SwitchPlatform`, which performs one of the command paths below. The native build is driven by `templates/switch/Build.xml`, and the final NRO by `templates/switch/MakefileNRO`.

### Target handler flow

- `update`: creates `Export/switch/{haxe,obj,bin}`, generates the icon (256×256 JPEG), copies templates, stages assets into RomFS and generates `Main.cpp`.
- `build`: strips `-D no-compilation` from Lime's HXML into a build copy, runs Haxe with `-D static_link` to produce `libApplicationMain.a`, then runs the generated Makefile.
- `rebuild`: prepares the native workspace, writes `project/Build.xml`, installs HxNXRuntime's toolchain and runs hxcpp to produce `liblime.a`.
- `run`: invokes `nxlink` with the NRO and `-s` so logs return over the network.
- `deploy`: packages the NRO, the SD assets (when `LIME_SWITCH_ROOT_PATH` is set) and a generated `INSTRUCTIONS.txt` into `Export/switch/deploys`.
- `clean`: deletes `Export/switch`.

### Native overrides

`project/native/switch-files.xml` reopens Lime's `lime` file group and replaces:

| File | Replaces | Why |
|---|---|---|
| `NXSDLWindow.cpp` | `backend/sdl/SDLWindow.cpp` | Drops X11/GLX/software-GL, routes message boxes to a libnx error applet, logs the GL context |
| `NXWindowAppearance.cpp` | `ui/WindowAppearance.cpp` | No X11 appearance code |
| `NXSystem.cpp` | `system/System.cpp` | Removes the glibc `__fdelt_chk` shim newlib does not provide |
| `NXOpenGLBindings.cpp` | `graphics/opengl/OpenGLBindings.cpp` | Resolves extensions with `SDL_GL_GetProcAddress` instead of `dlopen("libGL.so.1")` |
| `NXVideoBackend.cpp` | (new) | FFmpeg demux/decode backend for `VideoDecoder`; decodes on NVDEC through `nvtegra` and falls back to software |
| `SDLSoundStubs.cpp` | (new) | No-op `lime_sdl_sound_*` primes, since SDL_sound is not built |

The pixman group also drops the ARM64 NEON assembly: devkitA64's assembler cannot parse the headers force-included by the NX toolchain. pixman falls back to portable C.

### SDL2 compiled from source

DevkitPro's prebuilt SDL2 is **not** linked. `project/switchLibs/sdl-files.xml` compiles a modified copy of SDL 2.28.5 from the submodule into `liblime.a`, using `project/switchLibs/sdl-config/SDL_config.h`.

Compiling SDL inside the archive is what makes the runtime GL selection possible: the SDL Switch video driver reads the `LIME_SWITCH_GL` hint when it creates the context, and fixes a issue with the audio driver on Switch.

### Audio and video

- Output: OpenAL Soft from devkitPro.
- Ogg Vorbis: Lime's own `VorbisBindings`/`VorbisFile`.
- WAV: Lime's PCM decoder.
- SDL_sound is neither built nor linked; `SDLSoundStubs.cpp` satisfies the unconditional CFFI primes.

OpenAL Soft on devkitPro is built with its SDL2 backend, and Lime opens the device from `AudioManager.init()` before its own SDL video init. `Main.cpp` starts `SDL_INIT_AUDIO` as early as possible so the first `alcOpenDevice()` succeeds.

Video decoding uses FFmpeg's `nvtegra` hwaccel, which drives the Switch NVDEC engine for the codecs it implements (H.264, HEVC, VP8, VP9, MPEG-2, VC-1, MJPEG). Decoded frames are copied out of the hardware surface with the VIC engine; 8-bit output is already NV12, so neither the decode nor the copy runs on the CPU, while 10-bit surfaces are converted to NV12 with swscale after the copy. Streams the hardware does not offer, such as an unsupported profile or an AV1 file (which uses dav1d), fall back to software decoding; `VideoDecoder.hardwareDecoding` turns the attempt off entirely.

## Project layout

| Path | Purpose |
|---|---|
| `haxelib.json` | Haxelib metadata and dependencies (`lime`, `hx-nx-runtime`) |
| `LICENSE.md` | MIT license |
| `include.xml` | Target defines, OpenAL selection and the automatic `hx-nx-runtime` dependency |
| `extraParams.hxml` | `ApplicationMacro` injection |
| `run.n` | Precompiled handler entry point, versioned like Lime's own `run.n` |
| `src/switchlib/SwitchPlatform.hx` | Target handler: `update`, `build`, `rebuild`, `run`, `deploy`, `clean` |
| `src/switchlib/SwitchLinker.hx` | Generates the devkitPro Makefile and links the NRO |
| `src/switchlib/SwitchRootsLibrary.hx` | Moves the asset root to `romfs:/` or `LIME_SWITCH_ROOT_PATH` |
| `src/switchlib/macros/` | Injects `SwitchRootsLibrary.init()` into `Application`/`ManifestResources` |
| `templates/cpp/static/Main.cpp` | NRO entry point: nxlink, RomFS, SDL audio, GL hint, applet guard |
| `templates/switch/Build.xml` | Static `liblime.a` build for devkitA64 |
| `templates/switch/MakefileNRO` | libnx Makefile template used to link the final NRO |
| `project/native/` | Switch native overrides |
| `project/switchLibs/sdl/` | SDL submodule (`switch-sdl-2.28`) |
| `project/switchLibs/sdl-config/SDL_config.h` | Autotools-style SDL configuration for Switch |
| `project/switchLibs/sdl-files.xml` | SDL source list and flags |
| `project/build/liblime.a` | Generated archive (ignored by git) |

The rest of `project/` (`src`, `include`, `lib`, `obj`, `toolchain`, `Build.xml`) is generated on every `haxelib run lime rebuild switch` and is not versioned.

## Troubleshooting

### `"switch" is an unknown target`

Your Lime it's not built with the `switch` handler, this lib cannot be used with that Lime lib, sorry.

### `Could not find haxelib "lime-switch", does it need to be installed?`

Make sure `lime-switch` is installed:

```bash
haxelib dev lime-switch /path/to/lime-switch
# or:
haxelib git lime-switch https://github.com/Slushi-Github/lime-switch
```

### `HxNXRuntime only works with libhxcpp`

`-lib hxcpp` is resolving to stock hxcpp and not libhxcpp, install libhxcpp:

```bash
haxelib install libhxcpp
# or:
haxelib git libhxcpp https://github.com/openfl/libhxcpp
haxelib run libhxcpp setup
```

### `liblime.a was not produced`

Check that `DEVKITPRO` is set, that the SDL submodule is initialized, and that hxcpp resolves to libhxcpp:

```bash
git submodule update --init --recursive
haxelib run lime rebuild switch -clean
```

### `lime rebuild switch` cannot create the project symlinks on Windows

`project/src`, `project/include` and `project/lib` are directory symlinks created with `mklink /D`, which needs Administrator rights or Windows 10+ Developer Mode. Without either, lime-switch falls back to copying the folders, so the rebuild still works but duplicates the Lime checkout on disk.

If the Lime checkout was moved and those links point nowhere, delete `project/src`, `project/include` and `project/lib` (only the generated links, not the rest of `project/`) and rebuild.

### The app still uses an old Lime build

hxcpp compares timestamps. After switching Lime checkouts, force a full native rebuild:

```bash
haxelib run lime rebuild switch -clean
```

### `nxlink` fails or is not found

Install `switch-tools` (part of `switch-dev`), verify `DEVKITPRO`, and confirm the console is in hbmenu with NetLoader running. The default port is `28280`.

### HTTPS fails with `X509 - Certificate verification failed`

`sys.ssl.Socket` uses the console's trusted root store first, loaded by HxNXRuntime. On some boots/firmwares libnx `sslGetCertificates` fails (`[HxNXRuntime/ssl] ... 0x6159`); rebooting the console usually restores it. When the store cannot be read, HxNXRuntime falls back to a bundled Mozilla CA set so downloads and update checks keep working without disabling verification. The `[HxNXRuntime/ssl]` lines on `nxlink` are printed only when loading the store fails.

### `deploy` does not create a package

- `lime-switch: NRO not found` means there is nothing to package yet: run `haxelib run lime build switch` first.
- On Linux and macOS the zip is written with the `zip` program. If it is missing, install it with your package manager (`apt install zip`, `pacman -S zip`, `brew install zip`). On Windows no extra program is needed.

### `native library "..." not found`

`<config:switch libs="..." />` (or `LIME_SWITCH_LIBS`) names a library that is not installed. lime-switch checks this before compiling, so nothing is built:

```
lime-switch: native library not found: lua5.1
  expected: liblua5.1.a
  searched in: ...
```

Install the devkitPro package that provides it (`dkp-pacman -Ss lua5.1` lists candidates), or remove the entry. For Lua 5.1 the package is `switch-liblua51`.

### `Primitive not found: lime_sdl_sound_*`

This isn't an critical errors, a program with this errors can still run. The no-op stubs were not compiled. Rebuild `liblime.a`.

### `Could not initialize OpenGL / GLES library`

The SDL inside `liblime.a` was built without `-DSDL_VIDEO_STATIC_ANGLE`, or the archive is stale. Rebuild with `haxelib run lime rebuild switch -clean`.

### Blank screen or shader compile errors with `LIME_SWITCH_DESKTOP_GL`

Desktop GL uses GLSL 1.10/1.20. Some OpenFL shaders emit `precision mediump float;` under `#if !desktop`, which is invalid in desktop GLSL. Fix the shader in the project, or keep the default OpenGL ES context.

### Assets are missing or the app reads them from the wrong place

- Default mode expects assets inside RomFS (`romfs:/`). Check that `romfsInit()` succeeded in the log.
- With `LIME_SWITCH_ROOT_PATH`, assets are **not** embedded; copy `Export/switch/bin/SWITCH_ASSETS/romfs` to the console and point the define at that folder, there is a error applet indicating the issue on the console.

### The applet-mode notice appears instead of the actual app

That is `LIME_SWITCH_NO_APPLET` doing its job. Start the homebrew menu from a game's title (full application mode) and launch the app from there, or remove the define if the project does not need the extra memory.

----

# Credits

### General:

* [libnx](https://github.com/switchbrew/libnx) and [devkitPro](https://devkitpro.org/): The base of the entire Switch homebrew.

### Vulkan:

The use of Vulkan on Lime-Switch is thanks to:

* [danfromtico/mesa-switch](https://github.com/danfromtico/mesa-switch): loaderless Mesa/NVK for Horizon and its `VK_NN_vi_surface` WSI.
* [Mesa / NVK](https://www.mesa3d.org/): the NVK Vulkan driver and the `nv50_ir` Maxwell backend needed by the Switch's GM20B.
* [PalindromicBreadLoaf/nxvk](https://github.com/PalindromicBreadLoaf/nxvk): the Horizon port of NVK these builds derive from.
* [nvk-switch](https://github.com/jhuz0/nvk-switch): the prebuilt `libvulkan.a` that `VulkanRuntime` stages when the runtime is missing. Its loader shim enables NVK on the Switch GPU (`NVK_I_WANT_A_BROKEN_VULKAN_DRIVER`) and provides the loader-style entry points Lime needs.

# License(s)

lime-switch is released under the [MIT License](LICENSE.md).

Nintendo Switch is a trademark of Nintendo. This project is not affiliated with or endorsed by Nintendo.

## Font license

The embedded bitmap atlas is a rendering of **DejaVu Sans Mono**, © Bitstream, Inc., under the **Bitstream Vera Font License**; DejaVu changes are in the public domain, and glyphs imported from Arev are © Tavmjong Bah.

- Full license: [DejaVu Fonts - License](https://dejavu-fonts.github.io/License.html)
- SPDX identifier: [`Bitstream-Vera`](https://spdx.org/licenses/Bitstream-Vera.html)
