# `src/internal/`

Internal Haxe implementation for **lime-switch**.

Nothing in this directory is public API. Public runtime APIs live outside it, such as `lime.switchlib.CrashHandler` in `src/lime/switchlib/`. The code here is split between the Switch target handler (build-time) and small runtime helpers injected into applications.

## Layout

| Path | Runs in | Purpose |
|---|---|---|
| `SwitchRootsLibrary.hx` | Application | Moves Lime's asset root to `romfs:/` or `LIME_SWITCH_ROOT_PATH`, applies crash handling and applet-mode checks |
| `macros/` | Haxe compile time | Injects `SwitchRootsLibrary.init()` and the optional asset-download setup into generated application code |
| `download/` | Application (optional) | OpenFL asset download screen enabled with `LIME_SWITCH_DOWNLOAD_ASSETS_URL` |
| `build/` | External handler (tools) | Build-time Switch implementation used by `tools/RunSwitch.hx` / `run.n`; it is not shipped inside the NRO |

### `build/`

The entry points and helpers used by `haxelib run lime-switch <command>`:

- `SwitchPlatform.hx`: Lime target handler that receives `update`, `build`, `rebuild`, `run`, `deploy`, `clean`, `display` and `watch`.
- `SwitchLinker.hx`: generates the devkitPro Makefile, runs `make`, streams the final link/RomFS progress and reports link errors.
- `SwitchDiscovery.hx`: finds a Switch running hbmenu's NetLoader over UDP before calling `nxlink`.
- `VulkanRuntime.hx`: stages the static Vulkan runtime (`libvulkan.a` and headers) for `-Dlime_vulkan` builds.
- `commands/`: implementations of the handler commands:
  - `SwitchBuilder.hx`: `update` and `build`.
  - `SwitchNativeBuilder.hx`: `rebuild` for `liblime.a` and `run.n` (`--tools`).
  - `SwitchPackager.hx`: `deploy` packages, asset signatures/table and `INSTRUCTIONS.txt`.
  - `SwitchRunner.hx`: `run` validation, discovery and `nxlink` invocation.
- `support/`: shared build state and checks:
  - `SwitchContext.hx`: project, paths, defines and asset-layout queries.
  - `SwitchPreflight.hx`: checks for devkitPro, Haxe/haxelibs and native libraries.
  - `SwitchProcess.hx`: host command execution, symlink/removal and haxelib helpers.

## Package boundaries

- `internal.build`, `internal.build.commands` and `internal.build.support` are only used by the external handler (`run.n`). Changes here require `haxelib run lime rebuild switch --tools` so the precompiled handler is updated.
- `internal`, `internal.macros` and `internal.download` are compiled into applications when lime-switch is included. Keep build-tool-only code out of these packages.

For the full project layout and build flow, see the repository root [`README.md`](../../README.md).
