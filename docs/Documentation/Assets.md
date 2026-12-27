# Assets and downloads

## External asset root

By default assets are packed into the NRO's RomFS, mounted at `romfs:/`.

To keep assets outside the NRO:

```xml
<haxedef name="LIME_SWITCH_ROOT_PATH" value="sdmc:/switch/MySwitchApp" />
```

Assets are then still staged in `Export/switch/bin/SWITCH_ASSETS/romfs` but are **not embedded**; copy that folder to the SD card yourself, or let `haxelib run lime deploy switch` put it in the package (see [Packaging for distribution](./Deploy.md)). `LIME_SWITCH_ROOT_PATH` can also come from the environment.

The same root holds writable data, so saves and other writable files land on the SD card too. Assets are read from `<root>/APP_CONTENT/`, and `applicationStorageDirectory` is set to `<root>/LimeSwitchData/<company>/<app>/`, the Switch equivalent of the desktop `<shared>/<company>/<app>/`; So something like Flixel's `FlxSave` climbs three levels from there, and saves end up in `<root>/LimeSwitchData/<company>/<app>/`. `Application.meta` is not available when the root is set, so the folder starts as `<root>/LimeSwitchData/<nro name>/` and is refined when the first window is created. A missing `APP_CONTENT` is reported with `window.alert` in application mode and through the crash handler in applet mode. Without the define, the writable root is the folder that contains the NRO (read from `Sys.programPath()`), while assets stay in RomFS.

```text
sdmc:/switch/MySwitchApp/
├── APP_CONTENT/        assets (read by the app)
└── LimeSwitchData/     saves and other writable data
```

## Downloading missing assets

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
| `LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_URL` | no | URL of the small text file listing the archive SHA-256 per app version. Enables the update check (see [Packaging for distribution](./Deploy.md)). |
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

### Checking for updates

With `LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_URL` set, the app checks on every boot whether the installed assets belong to its own version. The remote file maps each app version to an assets id and to the SHA-256 of its archive:

```
 app version   assets id     sha256 of the archive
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

### Generating the files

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
 paste the printed define (only when it changed)
haxelib run lime build switch          # bakes the signature into the NRO
```

When `_SIGNATURE_URL` is not set, the check is local: the signature baked into the NRO is compared with `<APP_CONTENT>/assets.sha256`, with no network involved.

### Updates keep user files

An update is a **merge**, not a replacement. Only the files present in the archive are overwritten, so anything else the user added inside `APP_CONTENT` survives. New files are added; files that were removed from the archive are not deleted...

### Text and font

The download screen draws its text with a bitmap font baked into the library, so the NRO needs no font file and no FreeType at runtime. The font is **DejaVu Sans Mono (Book)**, rasterised at 24 px into 15×30 px cells and stored as a base64 PNG atlas in `assets/ATLAS_PNG.txt`. It covers ASCII and Latin-1 (which includes accents and `ñ`). Characters outside that set are drawn as `?`.

The atlas is only a rendering of the font, but the font licence still applies; the full text is in [Font license](../../README.md#font-license).
