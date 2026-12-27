# Packaging for distribution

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
