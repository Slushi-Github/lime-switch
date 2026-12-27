package internal.build;

import sys.io.File;
import sys.FileSystem;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;

using StringTools;

/**
 * Stages the static Mesa/NVK Vulkan runtime that `-Dlime_vulkan` builds link.

 * Everything happens here, in Haxe, so it works the same on Linux, macOS and
 * Windows (the previous `tools/build-mesa.sh` needed a Unix shell). Sources
 * are tried in this order:

 * 1. An already staged `project/build/vulkan/lib/libvulkan.a`.
 * 2. `MESA_SWITCH_PREBUILT`: a prefix with `lib/libvulkan.a` (or a lone
 *    `libvulkan.a`) and `include/vulkan/`.
 * 3. An existing `mesa-switch/builddir-switch` build tree.
 * 4. The prebuilt `nvk-switch-25.0.7.tar.xz` from jhuz0/nvk-switch releases,
 *    downloaded with `curl` and unpacked with `tar` (both ship with Windows
 *    10+ and every Unix).
 * 5. A from-source Mesa build inside Docker, when `docker` is on PATH. The
 *    steps inside the container are the ones from mesa-switch's
 *    `build-switch.sh`, written to a temporary script on the mounted volume
 *    and run with `bash -c` *inside* the Linux container, so the host never
 *    needs a shell.

 * Set `LIME_SWITCH_VULKAN_FORCE=1` to restage even when a copy already
 * exists. A project that sets `MESA_SWITCH_PREBUILT` itself wins over the
 * download.
 */
class VulkanRuntime
{
	/** Prebuilt archive (jhuz0/nvk-switch release nvk-switch-mesa-25.0.7-r1). */
	static final PREBUILT_URL:String = "https://github.com/jhuz0/nvk-switch/releases/download/nvk-switch-mesa-25.0.7-r1/nvk-switch-25.0.7.tar.xz";

	/**
	 * Makes sure `project/build/vulkan/lib/libvulkan.a` exists, staging it
	 * from the best available source (see the class doc).
	 *
	 * @param limeSwitchPath Path to the lime-switch checkout
	 * @return True when a staged `libvulkan.a` is in place afterwards
	 */
	public static function ensureStaged(limeSwitchPath:String):Bool
	{
		final outDir = Path.combine(limeSwitchPath, "project/build/vulkan");
		final outLib = Path.combine(outDir, "lib");
		final outInc = Path.combine(outDir, "include");
		final stagedLib = Path.combine(outLib, "libvulkan.a");
		final force = forceRequested();

		if (!force && FileSystem.exists(stagedLib))
			return true;

		final mesaDir = Path.combine(limeSwitchPath, "project/switchLibs/mesa-switch");

		ensureDirectory(outLib);
		ensureDirectory(outInc);

		// 2. Explicit prebuilt prefix.
		final prebuilt = prebuiltPrefix();

		if (prebuilt != null)
		{
			Log.info('lime-switch: Staging Vulkan runtime from MESA_SWITCH_PREBUILT ($prebuilt)');

			if (stageFromPrefix(prebuilt, outLib, outInc))
				return finishStaging(limeSwitchPath, outDir, outLib, outInc);
		}

		// 3. A finished build tree in the submodule.
		final builtLib = Path.combine(mesaDir, "builddir-switch/src/nouveau/vulkan/libvulkan.a");

		if (FileSystem.exists(builtLib))
		{
			Log.info('lime-switch: Staging Vulkan runtime from $builtLib');

			if (stageFromPrefix(mesaDir, outLib, outInc, builtLib))
				return finishStaging(limeSwitchPath, outDir, outLib, outInc);
		}

		// 4. Download the prebuilt release.
		if (downloadPrebuilt(outLib, outInc))
			return finishStaging(limeSwitchPath, outDir, outLib, outInc);

		// 5. Build from source in Docker, when available.
		if (commandAvailable("docker"))
		{
			Log.info('lime-switch: Building Mesa/NVK in Docker (this takes a while)...');

			if (buildInDocker(mesaDir) && FileSystem.exists(builtLib)
				&& stageFromPrefix(mesaDir, outLib, outInc, builtLib))
				return finishStaging(limeSwitchPath, outDir, outLib, outInc);
		}

		Log.error('lime-switch: No Vulkan runtime available. Install Docker, set MESA_SWITCH_PREBUILT '
			+ 'to a prefix containing lib/libvulkan.a and include/vulkan/, or check that '
			+ '"curl" and "tar" are on PATH so the prebuilt nvk-switch release can be downloaded.');

		return false;
	}

	/**
	 * `libvulkan.a` search path inside the staged output.
	 *
	 * @param limeSwitchPath Path to the lime-switch checkout
	 * @return The staged library path
	 */
	public static function stagedLibPath(limeSwitchPath:String):String
	{
		return Path.combine(limeSwitchPath, "project/build/vulkan/lib/libvulkan.a");
	}

	static function forceRequested():Bool
	{
		final value = Sys.getEnv("LIME_SWITCH_VULKAN_FORCE");

		return value == "1" || value == "true";
	}

	/**
	 * Resolves `MESA_SWITCH_PREBUILT` to a prefix directory holding
	 * `lib/libvulkan.a`, or a lone `libvulkan.a` file.
	 *
	 * @return The prefix, or null when unset/invalid
	 */
	static function prebuiltPrefix():String
	{
		final env = Sys.getEnv("MESA_SWITCH_PREBUILT");

		if (env == null || env == "")
			return null;

		if (FileSystem.exists(Path.combine(env, "lib/libvulkan.a"))
			|| FileSystem.exists(Path.combine(env, "libvulkan.a")))
			return Path.tryFullPath(env);

		Log.warn('lime-switch: MESA_SWITCH_PREBUILT ($env) does not contain libvulkan.a, ignoring it');

		return null;
	}

	/**
	 * Copies the runtime out of a prefix: the archive itself plus the
	 * `include/vulkan/` headers when present.
	 *
	 * @param prefix Directory holding `lib/libvulkan.a` (or the file itself)
	 * @param outLib Staged lib directory
	 * @param outInc Staged include directory
	 * @param archive Explicit archive path, when it is not under the prefix
	 * @return True when `libvulkan.a` was staged
	 */
	static function stageFromPrefix(prefix:String, outLib:String, outInc:String, archive:String = ""):Bool
	{
		var lib = archive;

		if (lib == "")
		{
			lib = Path.combine(prefix, "lib/libvulkan.a");

			if (!FileSystem.exists(lib))
				lib = Path.combine(prefix, "libvulkan.a");
		}

		if (!FileSystem.exists(lib))
			return false;

		File.copy(lib, Path.combine(outLib, "libvulkan.a"));

		final headers = Path.combine(prefix, "include/vulkan");

		if (FileSystem.exists(headers))
			copyTree(headers, Path.combine(outInc, "vulkan"));

		return FileSystem.exists(Path.combine(outLib, "libvulkan.a"));
	}

	/**
	 * Downloads the prebuilt nvk-switch tarball and stages it. Needs `curl`
	 * (ships with Windows 10+ and every Unix) and `tar` to unpack `.tar.xz`.
	 *
	 * @param outLib Staged lib directory
	 * @param outInc Staged include directory
	 * @return True when staged
	 */
	static function downloadPrebuilt(outLib:String, outInc:String):Bool
	{
		if (!commandAvailable("curl") || !commandAvailable("tar"))
		{
			Log.warn('lime-switch: curl/tar not found, cannot download the prebuilt Vulkan runtime');

			return false;
		}

		final tmp = Path.combine(outLib, ".download");

		ensureDirectory(tmp);

		Log.info('lime-switch: Downloading prebuilt Vulkan runtime (nvk-switch 25.0.7)...');

		final archive = Path.combine(tmp, "nvk-switch-25.0.7.tar.xz");
		var ok = runCommandExitCode("curl", ["-L", "--fail", "-o", archive, PREBUILT_URL], tmp) == 0
			&& runCommandExitCode("tar", ["-xf", archive, "-C", tmp], tmp) == 0;

		if (ok)
		{
			final prefix = findPrefix(tmp);

			ok = prefix != null && stageFromPrefix(prefix, outLib, outInc);
		}

		deleteTree(tmp);

		if (!ok)
			Log.warn('lime-switch: Could not download/stage the prebuilt Vulkan runtime');

		return ok;
	}

	/**
	 * Finds the unpacked prefix root holding `lib/libvulkan.a` below a
	 * download directory (the tarball may nest everything in one folder).
	 *
	 * @param dir The directory to search
	 * @return The prefix directory, or null
	 */
	static function findPrefix(dir:String):String
	{
		if (FileSystem.exists(Path.combine(dir, "lib/libvulkan.a"))
			|| FileSystem.exists(Path.combine(dir, "libvulkan.a")))
			return dir;

		for (entry in FileSystem.readDirectory(dir))
		{
			final full = Path.combine(dir, entry);

			if (FileSystem.isDirectory(full))
			{
				final found = findPrefix(full);

				if (found != null)
					return found;
			}
		}

		return null;
	}

	/**
	 * Ports mesa-switch's `build-switch.sh`: builds the Docker image if
	 * needed, runs the container with the checkout mounted at `/project`,
	 * and executes the same steps inside it. Each in-container script is
	 * written to `.lime-switch-build/` on the volume (removed afterwards)
	 * instead of passed through the host shell, so quoting is identical on
	 * Windows and Unix.
	 *
	 * @param mesaDir The mesa-switch checkout
	 * @return True when the container build finished
	 */
	static function buildInDocker(mesaDir:String):Bool
	{
		if (!FileSystem.exists(Path.combine(mesaDir, "build-switch.sh")))
		{
			Log.error('lime-switch: $mesaDir is empty (run "git submodule update --init project/switchLibs/mesa-switch" first)');

			return false;
		}

		final image = "devkitpro-mesa-rust";
		final container = "mesa-switch-build";
		final volume = Path.tryFullPath(mesaDir).replace("\\", "/") + ":/project";
		var ok = true;

		// Build the Docker image if needed.
		if (runCommandExitCode("docker", ["image", "inspect", image]) != 0)
		{
			Log.info('lime-switch: Building Docker image $image...');

			ok = runCommandExitCode("docker", ["build", "-f", "Docker.rust", "-t", image, "."], mesaDir) == 0;
		}

		if (ok)
			runCommandExitCode("docker", ["rm", "-f", container]);

		if (ok)
		{
			ok = runCommandExitCode("docker", [
				"run", "-d", "--name", container,
				"-v", volume, "--workdir", "/project",
				image, "sleep", "infinity"
			]) == 0;
		}

		if (ok)
		{
			final stepsDir = Path.combine(mesaDir, ".lime-switch-build");

			ensureDirectory(stepsDir);

			var step = 0;

			for (script in dockerScripts())
			{
				++step;

				final name = 'step$step.sh';

				File.saveContent(Path.combine(stepsDir, name), script);

				final code = runCommandExitCode("docker", ["exec", container, "bash", "/project/.lime-switch-build/$name"]);

				if (code != 0)
				{
					ok = false;
					break;
				}
			}

			deleteTree(stepsDir);
		}

		runCommandExitCode("docker", ["stop", container]);

		return ok;
	}

	/**
	 * The in-container build steps from mesa-switch's `build-switch.sh`, in
	 * order. These scripts run *inside* the Linux container on both Windows
	 * and Unix hosts (the host only ever invokes the `docker` CLI and writes
	 * the files; there is no host shell involved). `$` is restored from the
	 * `__D__` placeholder so Haxe string interpolation cannot touch the
	 * shell syntax.
	 */
	static function dockerScripts():Array<String>
	{
		final scripts = [
			[
				"mkdir -p /usr/local/libexec",
				"cp /project/bindgen-switch-wrapper.sh /usr/local/libexec/bindgen",
				"cp /project/rustc-switch-wrapper.sh /usr/local/libexec/rustc",
				"# bindgen-switch-wrapper.sh resolves the shim as __D__SCRIPT_DIR/bindgen-atomic-shim.h,",
				"# so it has to live next to the installed wrapper.",
				"cp /project/bindgen-atomic-shim.h /usr/local/libexec/bindgen-atomic-shim.h",
				"chmod +x /usr/local/libexec/bindgen /usr/local/libexec/rustc"
			],
			[
				"MESON_BIN=\"__D__(command -v meson || true)\"",
				"if [ -z \"__D__MESON_BIN\" ]; then",
				"    echo \"ERROR: meson not found in container PATH\" >&2",
				"    exit 1",
				"fi",
				"mkdir -p /usr/local/bin",
				"if [ \"__D__MESON_BIN\" != \"/usr/local/bin/meson\" ]; then",
				"    ln -sf \"__D__MESON_BIN\" /usr/local/bin/meson",
				"fi"
			],
			[
				"cp /project/src/gallium/winsys/nouveau/drm/nouveau.h \\",
				"    /opt/devkitpro/portlibs/switch/include/",
				"cp /project/src/nouveau/headers/nv_device_info.h \\",
				"    /opt/devkitpro/portlibs/switch/include/"
			],
			[
				"if [ ! -d /usr/lib/llvm-15/lib/clang/15/include ]; then",
				"    ln -sf /usr/lib/llvm-15/lib/clang/15.0.6/include /usr/lib/llvm-15/lib/clang/15/include",
				"fi"
			],
			[
				"if [ ! -f /opt/devkitpro/portlibs/switch/lib/libdl.a ]; then",
				"    cd /tmp",
				"    echo \"void __mesa_switch_stub_lib(void) {}\" > stub_posix.c",
				"    /opt/devkitpro/devkitA64/bin/aarch64-none-elf-gcc -c stub_posix.c -o stub_posix.o",
				"    for L in dl rt util; do",
				"        /opt/devkitpro/devkitA64/bin/aarch64-none-elf-ar rcs \\",
				"            /opt/devkitpro/portlibs/switch/lib/lib__D__{L}.a stub_posix.o",
				"    done",
				"fi"
			],
			[
				"cd /project && meson setup builddir-native --wipe \\",
				"    -Dvulkan-drivers= \\",
				"    -Dgallium-drivers= \\",
				"    -Dshader-cache=true \\",
				"    -Dplatforms= \\",
				"    -Dglx=disabled \\",
				"    -Degl=disabled \\",
				"    -Dopengl=false \\",
				"    -Dgles1=disabled \\",
				"    -Dgles2=disabled \\",
				"    -Dtools=[] \\",
				"    -Dllvm=enabled \\",
				"    -Dmesa-clc=enabled \\",
				"    -Dprecomp-compiler=enabled \\",
				"    -Dinstall-mesa-clc=true"
			],
			[
				"ninja -C /project/builddir-native src/compiler/clc/mesa_clc src/compiler/spirv/vtn_bindgen2"
			],
			[
				"export PATH=\"/usr/local/libexec:/project/builddir-native/src/compiler/clc:/project/builddir-native/src/compiler/spirv:__D__PATH\"",
				"cd /project && meson setup builddir-switch --wipe \\",
				"    --cross-file switch_cross_file.txt \\",
				"    --buildtype=release \\",
				"    -Doptimization=1 \\",
				"    -Db_lto=false \\",
				"    -Db_ndebug=true \\",
				"    -Dvulkan-drivers=nouveau \\",
				"    -Dgallium-drivers=nouveau \\",
				"    -Dshader-cache=true \\",
				"    -Dgallium-rusticl=false \\",
				"    -Dplatforms=switch \\",
				"    -Dglx=disabled \\",
				"    -Degl=disabled \\",
				"    -Dopengl=false \\",
				"    -Dgles1=disabled \\",
				"    -Dgles2=disabled \\",
				"    -Dllvm=disabled \\",
				"    -Dshared-glapi=disabled \\",
				"    -Dshared-llvm=disabled \\",
				"    -Dmesa-clc=system \\",
				"    -Dprecomp-compiler=system \\",
				"    -Dcpp_rtti=false"
			],
			[
				"export PATH=\"/usr/local/libexec:/project/builddir-native/src/compiler/clc:/project/builddir-native/src/compiler/spirv:__D__PATH\"",
				"ninja -C /project/builddir-switch \\",
				"    src/nouveau/vulkan/libnvk.a \\",
				"    src/nouveau/vulkan/libvulkan.a \\",
				"    src/vulkan/util/libvulkan_util.a \\",
				"    src/compiler/nir/libnir.a \\",
				"    src/compiler/libcompiler.a \\",
				"    src/compiler/spirv/libvtn.a \\",
				"    src/util/libxmlconfig.a \\",
				"    src/nouveau/compiler/libnak.a \\",
				"    src/nouveau/compiler/libnak_rs.a \\",
				"    src/nouveau/nil/libnil.a \\",
				"    src/nouveau/nil/liblibnil_format_table.a \\",
				"    src/nouveau/mme/libnouveau_mme.a \\",
				"    src/nouveau/winsys/libnouveau_ws.a \\",
				"    src/nouveau/headers/libnvidia_headers_c.a \\",
				"    src/compiler/rust/libcompiler_c_helpers.a \\",
				"    src/util/libmesa_util.a \\",
				"    src/util/libmesa_util_simd.a \\",
				"    src/util/blake3/libblake3.a \\",
				"    src/c11/impl/libmesa_util_c11.a"
			]
		];

		return [for (lines in scripts) lines.join("\n").split("__D__").join("$")];
	}

	/**
	 * Finishes a successful stage: fetches `vk_video` headers when the
	 * archive shipped without them, copies the devkitPro portlibs Mesa
	 * needs, and reports the staged archive.
	 *
	 * @param limeSwitchPath Path to the lime-switch checkout
	 * @param outDir Staged output directory
	 * @param outLib Staged lib directory
	 * @param outInc Staged include directory
	 * @return True when `libvulkan.a` is staged
	 */
	static function finishStaging(limeSwitchPath:String, outDir:String, outLib:String, outInc:String):Bool
	{
		fetchVkVideoHeaders(outInc);

		final devkitPro = Sys.getEnv("DEVKITPRO");

		if (devkitPro != null && devkitPro != "")
		{
			for (lib in ["libexpat.a", "libzstd.a"])
			{
				final source = Path.combine(devkitPro, "portlibs/switch/lib/$lib");

				if (FileSystem.exists(source))
					File.copy(source, Path.combine(outLib, lib));
			}
		}

		final staged = FileSystem.exists(Path.combine(outLib, "libvulkan.a"));

		if (staged)
			Log.info('lime-switch: Vulkan runtime staged in $outDir');

		return staged;
	}

	/**
	 * Recent `vulkan_core.h` includes `vk_video/*.h` unconditionally, but
	 * some archives ship the core headers without that directory. Fetches
	 * just `vk_video` from Vulkan-Headers at the archive's header version.
	 * Failure is a warning, matching the old script: the build may still
	 * work with headers that do not need it.
	 *
	 * @param outInc Staged include directory
	 */
	static function fetchVkVideoHeaders(outInc:String):Void
	{
		final core = Path.combine(outInc, "vulkan/vulkan_core.h");

		if (!FileSystem.exists(core) || FileSystem.exists(Path.combine(outInc, "vulkan/vk_video")))
			return;

		if (!commandAvailable("curl") || !commandAvailable("tar"))
		{
			Log.warn('lime-switch: vk_video headers missing and curl/tar are unavailable to fetch them');

			return;
		}

		var version = "305";

		try
		{
			final match = new EReg("#define[ \t]+VK_HEADER_VERSION[ \t]+([0-9]+)", "");

			if (match.match(File.getContent(core)))
				version = match.matched(1);
		}
		catch (e:Dynamic) {}

		final tmp = Path.combine(outInc, ".vkdl");

		ensureDirectory(tmp);

		Log.info('lime-switch: Fetching vk_video headers (Vulkan-Headers 1.4.$version)...');

		final archive = Path.combine(tmp, "vk.tar.gz");
		final ok = runCommandExitCode("curl", ["-L", "--fail", "-o", archive,
			'https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/v1.4.$version.tar.gz'])
			== 0
			&& runCommandExitCode("tar", ["-xf", archive, "-C", tmp]) == 0;

		if (ok)
		{
			final extracted = Path.combine(tmp, 'Vulkan-Headers-1.4.$version/include/vk_video');

			if (FileSystem.exists(extracted))
			{
				copyTree(extracted, Path.combine(outInc, "vulkan/vk_video"));
				Log.info('lime-switch: Staged vk_video headers');
			}
			else
			{
				Log.warn('lime-switch: vk_video headers not found in the Vulkan-Headers archive');
			}
		}
		else
		{
			Log.warn('lime-switch: Could not fetch vk_video headers; VKRenderer.cpp may fail to compile');
		}

		deleteTree(tmp);
	}

	static function ensureDirectory(path:String):Void
	{
		if (!FileSystem.exists(path))
			FileSystem.createDirectory(path);
	}

	/**
	 * Recursively copies a directory tree.
	 *
	 * @param source Source directory
	 * @param destination Destination directory
	 */
	static function copyTree(source:String, destination:String):Void
	{
		ensureDirectory(destination);

		for (entry in FileSystem.readDirectory(source))
		{
			final from = Path.combine(source, entry);
			final to = Path.combine(destination, entry);

			if (FileSystem.isDirectory(from))
				copyTree(from, to);
			else
				File.copy(from, to);
		}
	}

	/**
	 * Recursively deletes a file or directory tree, best effort.
	 *
	 * @param path The path to remove
	 */
	static function deleteTree(path:String):Void
	{
		try
		{
			if (FileSystem.isDirectory(path))
			{
				for (entry in FileSystem.readDirectory(path))
					deleteTree(Path.combine(path, entry));

				FileSystem.deleteDirectory(path);
			}
			else if (FileSystem.exists(path))
			{
				FileSystem.deleteFile(path);
			}
		}
		catch (e:Dynamic) {}
	}

	/**
	 * True when `name` resolves to an executable in PATH.
	 *
	 * @param name The command
	 */
	static function commandAvailable(name:String):Bool
	{
		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			return Sys.command('cmd /c where $name >nul 2>nul') == 0;
		}

		return Sys.command('command -v $name >/dev/null 2>&1') == 0;
	}

	/**
	 * Runs a command and returns its real exit code, in the given working
	 * directory. Output streams to the terminal. `Sys.command()` quotes the
	 * arguments on both Windows and Unix; the directory is handled here
	 * because `Sys.command()` does not change it.
	 *
	 * @param command The command
	 * @param args The arguments
	 * @param workingDirectory The working directory
	 * @return The exit code
	 */
	static function runCommandExitCode(command:String, args:Array<String>, workingDirectory:String = ""):Int
	{
		final previousDirectory = Sys.getCwd();
		var exitCode = 1;

		try
		{
			if (workingDirectory != "")
				Sys.setCwd(workingDirectory);

			exitCode = Sys.command(command, args);
		}
		catch (e:Dynamic)
		{
			exitCode = 1;
		}

		if (workingDirectory != "")
		{
			try
			{
				Sys.setCwd(previousDirectory);
			}
			catch (e:Dynamic) {}
		}

		return exitCode;
	}
}
