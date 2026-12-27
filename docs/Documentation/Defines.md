# Defines and configuration

lime-switch is configured through Haxe defines in `project.xml` and a few `<config:switch ... />` options. This page covers the simple switches; the asset and graphics pages cover their specialised defines in detail.

## Quick reference

| Define / option | Effect | More |
| --- | --- | --- |
| `LIME_SWITCH_NO_APPLET` | Refuses to start in applet mode, showing a notice and exiting cleanly. | [Applet-mode guard](#applet-mode-guard-opt-in) |
| `LIME_SWITCH_NO_DEFAULT_WINDOW_SETTINGS` | Removes lime-switch default `<window>` block so the project can set its own. | [Default window settings](#default-window-settings-opt-out) |
| `LIME_SWITCH_LIBS` / `<config:switch libs="..." />` | Adds extra native libraries to the NRO link step. | [Extra native libraries](#extra-native-libraries) |
| `LIME_SWITCH_LIME_SOURCE` | Lime source tree used to rebuild `liblime.a` (otherwise the matching source is cached automatically). | [Lime native source](#lime-native-source-lime_switch_lime_source) |
| `LIME_SWITCH_ROOT_PATH` | Keeps assets and writable data on the SD card instead of RomFS. | [Assets and downloads](./Assets.md) |
| `LIME_SWITCH_DOWNLOAD_ASSETS_*` | Downloads and updates missing assets on first boot. | [Assets and downloads](./Assets.md) |
| `LIME_SWITCH_DESKTOP_GL` | Requests desktop OpenGL 4.3 instead of OpenGL ES 3.2. | [Graphics APIs](./Graphics.md) |
| `lime_vulkan`, `vulkan` | Compiles and selects Lime's Vulkan renderer. | [Graphics APIs](./Graphics.md) |
| `LIME_SWITCH_VULKAN_FORCE`, `MESA_SWITCH_PREBUILT` | Force restaging or stage the Vulkan runtime from a local prefix. | [Graphics APIs](./Graphics.md) |

Most project defines use `<haxedef name="..." />` in `project.xml`. The `<config:switch ... />` settings are read by the Switch build handler.

## Default window settings (opt-out)

By default lime-switch applies Switch-friendly window settings: landscape, fullscreen, resizable and the console's native resolution (`1280x720`). To define your own `<window>` in the project instead:

```xml
<haxedef name="LIME_SWITCH_NO_DEFAULT_WINDOW_SETTINGS" />
```

## Applet-mode guard (opt-in)

Applet mode (the one the Album uses) gives the process less memory than a full application. Large applications can run out of memory there and take the console down. To refuse to start in applet mode define the following:

```xml
<haxedef name="LIME_SWITCH_NO_APPLET" />
```

A normal application continues as usual, while a library applet gets a graphical notice, then exits cleanly.

## Extra native libraries

Add libraries to the NRO link process with:

```xml
<config:switch libs="curl,z" />
```

Each entry becomes `-lcurl`, `-lz`, and so on. Make sure the library is available in devkitPro's portlibs.

Before compiling, lime-switch checks that every requested library resolves to a `lib<name>.a` in the linker's search paths (`$DEVKITPRO/portlibs/switch/lib`, `$DEVKITPRO/libnx/lib`, `lime-switch/project/build` and the toolchain's own directories). A missing library stops the build before Haxe and `make`, naming the library instead of failing later with undefined symbols.

## Lime native source (`LIME_SWITCH_LIME_SOURCE`)

`haxelib run lime rebuild switch` builds `liblime.a` from the native `project/` sources of Lime. Haxelib releases do not include them, so lime-switch downloads the needed directories of the matching release tag once into `lime-switch/project/limeSource/<version>`.

Set `LIME_SWITCH_LIME_SOURCE` (project define or environment variable) to use a local Lime source tree instead. It must contain `project/` with its submodules populated:

```xml
<haxedef name="LIME_SWITCH_LIME_SOURCE" value="/path/to/lime" />
```

When the active Lime is a source checkout with `project/` already complete, it is used directly and this define is not needed.
