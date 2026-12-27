<h1 align="center">Lime-Switch</h1>
<h2 align="center">A Nintendo Switch target for Lime</h2>

Patching Lime every time I need or want a new version of Lime is a lot of work... Why not add the target from outside Lime? You can already with official Lime but under a NDA... What about the homebrew community?

Well, this is lime-switch, a Nintendo Switch target for [Lime](https://github.com/openfl/lime), shipped as an external target handler **without forking Lime**.

Lime's checkout stays untouched: lime-switch provides the `switch` handler, builds Lime's native runtime as a static `liblime.a` for devkitA64/libnx, and links the final NRO with devkitPro's own rules. Lime stays clean, so it can be updated independently, and every Switch-specific change lives in this library.

> [!IMPORTANT]
> **Status:** Experimental, tested on real hardware with Haxe 4.3.7, libhxcpp 6.2.1, Lime 8.4.0 and current devkitPro.

> **About the future of `lime-nx` and `hxcpp-nx`:** I'm planning to keep lime-switch as a separate target handler for the moment, and to make Lime and libhxcpp more feature-complete. The current version is a proof-of-concept; this is a very different way for me of integrating the Switch support into Lime, but I think it's the future and the best way to support creating homebrew with Haxe and Lime on the Switch.

## What it does

- Registers the `switch` target through Lime's target-handler mechanism (`<target name="switch" handler="lime-switch" />`).
- Builds Lime's native runtime as `liblime.a` for `aarch64-none-elf`:
  - uses the active Lime source tree when it is a checkout, or downloads and caches the matching native sources once when Lime comes from haxelib, through a generated `project/limeUpstream/` workspace with symlinks (`src`, `include`, `lib`),
  - replaces the host-specific translation units with Switch overrides (`filterout="lime-switch"`),
  - compiles Lime's bundled Cairo, pixman, FreeType, libpng, zlib and LZMA,
  - compiles **SDL2 from source** into the same archive instead of linking devkitPro's prebuilt `libSDL2.a`.
- Packs project assets into RomFS, mounts `romfs:/` at startup and redirects Lime's application directory there, or you can redirect Lime's application directory o a SD card directory instead
- Provides a Switch audio path based on OpenAL Soft, SDL_sound is not built.
- Adds an FFmpeg-based video backend for `lime.media.VideoDecoder`.
- Exposes the console accelerometer, gyroscope, orientation and ambient light sensor through Lime's `Sensor` API, and controller accelerometer, gyroscope and orientation through `Gamepad` sensors.
- Defaults to OpenGL ES 3.2, but a project can opt into desktop OpenGL 4.3 (compatibility profile) or even Vulkan with a Haxe define, without rebuilding `liblime.a`.
- Refuses to start in applet mode when the project opts in (`LIME_SWITCH_NO_APPLET`), with a graphical notice and a clean return to hbmenu.
- Deploys over the network with `nxlink` (`haxelib run lime run switch`) and packages a distributable zip in `Export/switch/deploys` (`haxelib run lime deploy switch`), with the NRO, the SD assets when the project needs them and a generated instructions file.

## What changes

### Compared to `lime-nx`

| Area | `lime-nx` | `lime-switch` |
|---|---|---|
| Lime | Full fork | External target handler, Lime unmodified |
| hxcpp | `hxcpp-nx` fork | `libhxcpp` + `HxNXRuntime` |
| SDL2 | devkitPro's prebuilt `libSDL2.a` | Compiled from the SDL submodule into `liblime.a` |
| Native build | Patched Lime `project/` | `project/Build.xml` + generated `project/limeUpstream/` symlinks |
| Native libs | SDL2 and its addons from portlibs | SDL2 compiled into `liblime.a`; only FFmpeg/HarfBuzz/OpenAL/Vorbis/JPEG portlibs |
| OpenGL | GLES only | GLES by default; desktop GL 4.3 or Vulkan opt-in per project |
| `project.xml` workarounds | `lime-opengl`, `lime-cairo`, `LIME_CAIRO` needed | Built into `include.xml` |
| `rebuild -clean` | Not honored by Lime | Wipes `project/obj` and `project/build` |
| Dependencies | Large `lime-nx` package list | Smaller list, no SDL2 addons/curl/opus extras |

### Compared to stock Lime

- Adds the `switch` target and its `SwitchPlatform` implementation.
- Changes the native build output from a desktop shared library to a static `liblime.a`.
- Forces OpenGL only (`lime-opengl`) or Vulkan only (`lime-vulkan`) and OpenAL Soft (`lime-openalsoft`, `lime-openal`).
- Removes `lime-curl` (curl is not compiled for this target).
- Removes `lime_sdl_sound` from the Haxe build, because SDL_sound is not part of the Switch runtime.
- Overrides `SDLWindow`, `WindowAppearance`, `System` and `OpenGLBindings` to drop X11/GLX/dlopen paths.

## Getting started

See [Getting started](./docs/Documentation/GettingStarted.md) for requirements, installation and usage.

## Defines and configuration

See [Defines and configuration](./docs/Documentation/Defines.md) for the simple project defines and configuration options.

## Graphics APIs

See [Graphics APIs](./docs/Documentation/Graphics.md) for OpenGL ES, desktop OpenGL and Vulkan.

## Assets and downloads

See [Assets and downloads](./docs/Documentation/Assets.md) for the external asset root, the download screen and asset updates.

## Packaging for distribution

See [Packaging for distribution](./docs/Documentation/Deploy.md) for `haxelib run lime deploy switch`.

## What it does in detail

lime-switch is an external target handler: Lime serializes the parsed `HXProject`, then runs the handler declared for `switch` (`lime-switch`) (So, no, if a Lime lib (Like a fork) not has a handler for `switch`, this won't work, you will have to do something like lime-nx).

### Target handler flow

- `update`: creates `Export/switch/{haxe,obj,bin}`, generates the icon (256×256 JPEG), copies templates, stages assets into RomFS and generates `Main.cpp`.
- `build`: strips `-D no-compilation` from Lime's HXML into a build copy, runs Haxe with `-D static_link` to produce `libApplicationMain.a`, then runs the generated Makefile.
- `rebuild`: refreshes the `project/limeUpstream/` symlinks, installs HxNXRuntime's toolchain and runs hxcpp with `project/Build.xml` to produce `liblime.a`.
- `run`: invokes `nxlink` with the NRO and `-s` so logs return over the network.
- `deploy`: packages the NRO, the SD assets (when `LIME_SWITCH_ROOT_PATH` is set) and a generated `INSTRUCTIONS.txt` into `Export/switch/deploys`.

### SDL2 compiled from source

DevkitPro's prebuilt SDL2 is **not** linked. `project/switchLibs/sdl-files.xml` compiles a modified copy of SDL 2.28.5 from the submodule into `liblime.a`, using `project/switchLibs/sdl-config/SDL_config.h`.

Compiling SDL inside the archive is what makes the runtime GL and Vulkan selection possible: the SDL Switch video driver reads the `LIME_SWITCH_GL` hint when it creates the context, and fixes a issue with the audio driver on Switch.

The bundled SDL also includes Switch sensor drivers, exposes the console accelerometer, gyroscope, orientation and ambient light sensors, also reports the controller six-axis sensors (accelerometer, gyroscope and orientation) through the controller sensor API.

### Video

Video decoding uses FFmpeg's `nvtegra` hwaccel, which drives the Switch NVDEC engine for the codecs it implements (H.264, HEVC, VP8, VP9, MPEG-2, VC-1, MJPEG). Decoded frames are copied out of the hardware surface with the VIC engine; 8-bit output is already NV12, so neither the decode nor the copy runs on the CPU, while 10-bit surfaces are converted to NV12 with swscale after the copy. Streams the hardware does not offer, such as an unsupported profile or an AV1 file (which uses dav1d), fall back to software decoding; `VideoDecoder.hardwareDecoding` turns the attempt off entirely.

## Project layout and native overrides

See [Project layout and native overrides](./docs/Documentation/ProjectLayout.md).

## Troubleshooting

See [Troubleshooting](./docs/Documentation/Troubleshooting.md).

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
