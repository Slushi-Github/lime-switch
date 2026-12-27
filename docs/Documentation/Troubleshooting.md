# Troubleshooting

## `"switch" is an unknown target`

There 2 cases in this problem:
 1. You'll probably need to add `<haxelib name="lime"/>` to your `Project.xml` for it to work. Sometimes, because of the way libraries are included in Lime, Lime's own `include.xml` file might not be read.
 2. Your Lime it's not built with the `switch` handler, this lib cannot be used with that Lime lib, sorry.

## `Could not find haxelib "lime-switch", does it need to be installed?`

Make sure `lime-switch` [is installed](./GettingStarted.md)

## `HxNXRuntime only works with libhxcpp`

`-lib hxcpp` is resolving to stock hxcpp and not libhxcpp, install libhxcpp:

```bash
haxelib install libhxcpp
# or:
haxelib git libhxcpp https://github.com/openfl/libhxcpp
haxelib run libhxcpp setup
```

## `liblime.a was not produced`

Check that `DEVKITPRO` is set, that the SDL submodule is initialized, and that hxcpp resolves to libhxcpp:

```bash
git submodule update --init --recursive
haxelib run lime rebuild switch -clean
```

## `Warning: could not convert icon ...` / `Failed to load library : lime.ndll`

The NRO icon (a 256x256 JPEG) is converted by a small helper (`tools/icon/IconConverter.hx`, compiled once to `tools/iconConverter.n`) instead of Lime's own tools: the haxelib build of `tools.n` is compiled with `optional-cffi`, which loads `lime.ndll` lazily by name only and fails with this error even though the haxelib release ships the ndll. The helper runs without `optional-cffi`, started inside Lime's `ndll/<platform>` directory, where `lime.ndll` resolves by name.

If the warning still appears, check that `haxe` is in `PATH` (the helper is compiled on first use) and that the active Lime has an `ndll/<platform>` directory for this host. As a last resort, delete `tools/iconConverter.n` to force a recompile on the next build.

## `Could not find include file "limeUpstream/lib/cairo-files.xml"`

This means Lime's native `project/` sources are missing. Haxelib releases do not include them, so `haxelib run lime rebuild switch` downloads only the required directories for the installed version into `lime-switch/project/limeSource/<version>` on first run. That download needs `git` in `PATH` and network access to GitHub.

If the download is blocked, install `git`, or clone Lime with its submodules and point lime-switch at it:

```bash
export LIME_SWITCH_LIME_SOURCE=/path/to/lime
# or in project.xml: <haxedef name="LIME_SWITCH_LIME_SOURCE" value="/path/to/lime" />
```

## `lime rebuild switch` cannot create the project symlinks on Windows

`project/limeUpstream/src`, `project/limeUpstream/include` and `project/limeUpstream/lib` are directory symlinks created with `mklink /D`, which needs Administrator rights or Windows 10+ Developer Mode. Without either, lime-switch falls back to copying the folders, so the rebuild still works but duplicates the Lime checkout on disk.

If the Lime checkout was moved and those links point nowhere, delete `project/limeUpstream/` (only the generated links, not the rest of `project/`) and rebuild.

## The app still uses an old Lime build

hxcpp compares timestamps and can reuse objects built from the previous Lime source. Switching the resolved Lime source path cleans `project/obj` automatically; if in doubt, force a full native rebuild:

```bash
haxelib run lime rebuild switch -clean
```

## `nxlink` fails or is not found

Install `switch-tools` (part of `switch-dev`), verify `DEVKITPRO`, and confirm the console is in hbmenu with NetLoader running. The default port is `28280`.

## HTTPS fails with `X509 - Certificate verification failed`

`sys.ssl.Socket` uses the console's trusted root store first, loaded by HxNXRuntime. On some boots/firmwares libnx `sslGetCertificates` fails (`[HxNXRuntime/ssl] ... 0x6159`); rebooting the console usually restores it. When the store cannot be read, HxNXRuntime falls back to a bundled Mozilla CA set so downloads and update checks keep working without disabling verification. The `[HxNXRuntime/ssl]` lines on `nxlink` are printed only when loading the store fails.

## `deploy` does not create a package

- `lime-switch: NRO not found` means there is nothing to package yet: run `haxelib run lime build switch` first.
- On Linux and macOS the zip is written with the `zip` program. If it is missing, install it with your package manager (`apt install zip`, `pacman -S zip`, `brew install zip`). On Windows no extra program is needed.

## `native library "..." not found`

`<config:switch libs="..." />` (or `LIME_SWITCH_LIBS`) names a library that is not installed. lime-switch checks this before compiling, so nothing is built:

```
lime-switch: Native library not found: lua5.1
  expected: liblua5.1.a
  searched in: ...
```

Install the devkitPro package that provides it (`dkp-pacman -Ss lua5.1` lists candidates), or remove the entry. For Lua 5.1 the package is `switch-liblua51`.

## `Primitive not found: ...`

This isn't an critical errors, a program with this errors can still run. However, they note that lime-switch was compiled for a version of Lime that isn't quite ready yet, so those functions should be added later as stubs.

## `Could not initialize OpenGL / GLES library`

The SDL inside `liblime.a` was built without `-DSDL_VIDEO_STATIC_ANGLE`, or the archive is stale. that shouldn't happen.. Rebuild with `haxelib run lime rebuild switch -clean`.

## Blank screen or shader compile errors with `LIME_SWITCH_DESKTOP_GL`

Desktop GL uses GLSL 1.10/1.20. Some OpenFL shaders emit `precision mediump float;` under `#if !desktop`, which is invalid in desktop GLSL. Fix the shader in the project, or keep the default OpenGL ES context.

## Assets are missing or the app reads them from the wrong place

- Default mode expects assets inside RomFS (`romfs:/`). Check that `romfsInit()` succeeded in the log.
- With `LIME_SWITCH_ROOT_PATH`, assets are **not** embedded; copy `Export/switch/bin/SWITCH_ASSETS/romfs` to the console and point the define at that folder, there is a error applet indicating the issue on the console.

## The applet-mode notice appears instead of the actual app

That is `LIME_SWITCH_NO_APPLET` doing its job. Start the homebrew menu from a game's title (full application mode) and launch the app from there, or remove the define if the project does not need the extra memory.
