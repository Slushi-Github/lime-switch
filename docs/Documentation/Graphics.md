# Graphics APIs

lime-switch creates an OpenGL ES 3.2 context by default. A project can opt into desktop OpenGL 4.3 or Vulkan, and neither choice requires rebuilding `liblime.a`.

The SDL Switch video driver reads the `LIME_SWITCH_GL` hint when it creates the GL context; lime-switch sets it to `desktop` when `LIME_SWITCH_DESKTOP_GL` is defined, and to OpenGL ES otherwise.

## Desktop OpenGL (opt-in)

By default the app gets an OpenGL ES 3.2 context on Switch. To request OpenGL 4.3 desktop compatibility profile, you can define:

```xml
<haxedef name="LIME_SWITCH_DESKTOP_GL" />
```
SDL reads the define when it creates the context, so no native rebuild is needed.

Compatibility profile is used on purpose: Lime/OpenFL shaders are GLSL 1.10/1.20, which a core profile rejects.

## Vulkan (opt-in)

Everything from [Getting started](./GettingStarted.md) applies unchanged. The only extra host tools are `curl` and `tar` on PATH (both ship with Windows 10+ and every Unix), used to fetch the prebuilt Vulkan runtime when it is not staged yet; Docker is optional and only needed to build Mesa from source.

### Enable Vulkan in a project

`liblime.a` is built once with **OpenGL and Vulkan in the same archive** (SDL's Switch Vulkan backend plus Lime's `VKRenderer`). Enabling Vulkan never requires rebuilding the native library; only the app changes. Two defines are needed in the app's `project.xml`:

```xml
<define name="vulkan" />
<haxedef name="lime_vulkan" />
```

* `lime_vulkan`: the Haxe side compiles Lime's Vulkan classes (`VulkanRenderContext`, `VKSurface`, ...), and the final NRO link adds `project/build/vulkan/lib/libvulkan.a` plus its dependencies (`expat`, `zstd`).
* `vulkan`: makes windows that do not name a context type default to Vulkan instead of OpenGL. Without it you still get an OpenGL window, even with `lime_vulkan`.

Apps without the defines never link `libvulkan.a`, and SDL falls back to OpenGL.

### Runtime staging (first build only)

The static runtime (loaderless NVK built from `mesa-switch`, with `VK_NN_vi_surface`) is staged automatically on the first `-Dlime_vulkan` build. Sources are tried in this order: an already staged copy, `MESA_SWITCH_PREBUILT`, an existing Mesa build tree, the prebuilt nvk-switch release downloaded with `curl`/`tar`, or a Docker build when `docker` is on PATH. Set `LIME_SWITCH_VULKAN_FORCE=1` to force a restage, and `MESA_SWITCH_PREBUILT=/path/to/prefix` to stage from a local prefix containing `lib/libvulkan.a` and `include/vulkan/` instead of downloading.

```bash
haxelib run lime build switch   # stages the Vulkan runtime on first build
haxelib run lime test switch     # build, send over nxlink and run
```

It writes `project/build/vulkan/lib/libvulkan.a` and `include/vulkan/` (git-ignored). Presentations go through `vkCreateViSurfaceNN` on libnx's default `NWindow`.

NVK treats the Switch's integrated Maxwell GPU as non-conformant, so this is an experimental driver.
