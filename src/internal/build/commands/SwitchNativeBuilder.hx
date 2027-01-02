package internal.build.commands;

import sys.io.File;
import sys.FileSystem;
import hxp.Haxelib;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;
import internal.build.support.LimeSource;
import internal.build.support.SwitchContext;
import internal.build.support.SwitchPreflight;
import internal.build.support.SwitchProcess;

using StringTools;

/**
	Rebuilds lime-switch's native `liblime.a` and its own `run.n` handler.
**/
@:noCompletion
final class SwitchNativeBuilder
{
	public static function rebuild(ctx:SwitchContext):Void
	{
		final project = ctx.project;

		// `lime rebuild switch -tools` only regenerates this library's handler
		// (run.n). Lime turns single-dash arguments into target flags, while
		// `--tools` goes into haxeflags; accept both so the friendlier
		// spelling works too. It needs Haxe and the haxelibs, not devkitPro,
		// so it runs before the toolchain preflight.
		if (project.targetFlags.exists("tools")
			|| (project.haxeflags != null && project.haxeflags.indexOf("--tools") != -1))
		{
			rebuildTools(ctx);
			return;
		}

		if (!SwitchPreflight.check(ctx, false))
		{
			return;
		}

		final ownPath = ctx.getLimeSwitchPath();
		final limePath = Haxelib.getPath(new Haxelib("lime"));
		final hxcppPath = Haxelib.getPath(new Haxelib("hxcpp"));
		final projectPath = Path.combine(ownPath, SwitchContext.NATIVE_PROJECT_DIRECTORY);
		final library = ctx.getLimeLibraryPath();

		Log.info("lime-switch: Preparing Lime native build for Nintendo Switch...");

		if (hxcppPath == null || hxcppPath == "")
		{
			Log.error("lime-switch: HXCPP was not found");
		}

		final limeVersion = SwitchProcess.getHaxelibField(limePath, "version");
		final limeSourcePath = LimeSource.resolve(ctx, limePath, limeVersion, ownPath);
		final sourceMarker = Path.combine(projectPath, ".limeSource");
		final previousSource = FileSystem.exists(sourceMarker) ? StringTools.trim(File.getContent(sourceMarker)) : "";
		final sourceChanged = previousSource != limeSourcePath && FileSystem.exists(Path.combine(projectPath, "obj"));

		System.mkdir(projectPath);

		// Lime only applies -clean to build/update/test, never to rebuild, so
		// honor it here: a full rebuild is needed when the active Lime source
		// changes, because hxcpp compares timestamps and would otherwise reuse
		// objects compiled against the previous Lime.
		if (project.targetFlags.exists("clean"))
		{
			SwitchProcess.removePath(Path.combine(projectPath, "obj"));
			SwitchProcess.removePath(Path.combine(projectPath, "build"));
		}
		else if (sourceChanged)
		{
			Log.info("lime-switch: Lime source changed; cleaning native objects...");
			SwitchProcess.removePath(Path.combine(projectPath, "obj"));
		}

		// Never call System.removeDirectory() on the project directory: it
		// follows symlinks and would delete Lime's own sources. `src` and
		// Build.xml belong to lime-switch and are not touched; only the
		// generated limeUpstream symlinks and toolchain are recreated. include
		// and lib are legacy link locations from older layouts.
		SwitchProcess.removePath(Path.combine(projectPath, "limeUpstream"));
		SwitchProcess.removePath(Path.combine(projectPath, "include"));
		SwitchProcess.removePath(Path.combine(projectPath, "lib"));
		SwitchProcess.removePath(Path.combine(projectPath, "toolchain"));

		System.mkdir(Path.combine(projectPath, "limeUpstream"));
		linkDirectory(Path.combine(limeSourcePath, "project/src"), Path.combine(projectPath, "limeUpstream/src"));
		linkDirectory(Path.combine(limeSourcePath, "project/include"), Path.combine(projectPath, "limeUpstream/include"));
		linkDirectory(Path.combine(limeSourcePath, "project/lib"), Path.combine(projectPath, "limeUpstream/lib"));
		File.saveContent(sourceMarker, limeSourcePath + "\n");

		System.mkdir(Path.combine(projectPath, "toolchain"));
		System.mkdir(Path.combine(ownPath, SwitchContext.NATIVE_OUTPUT_DIRECTORY));

		if (!installToolchain(projectPath))
		{
			return;
		}

		Log.info("lime-switch: Building liblime.a for Nintendo Switch...");

		var exitCode = runHxcpp(hxcppPath, projectPath, hxcppFlags(), "Build.xml");

		if (exitCode != 0)
		{
			Log.error("lime-switch: HXCPP failed with exit code " + exitCode);
			return;
		}

		if (FileSystem.exists(library))
		{
			Log.info("lime-switch: liblime.a built at " + library);
		}
		else
		{
			Log.error("lime-switch: liblime.a was not produced at " + library);
		}
	}

	/**
		Rebuilds this library's handler (`run.n`) from `tools/` with Haxe.

		Lime's own `rebuild tools` runs a `rebuild.hxml` shipped with the
		haxelib, but the Switch target is handled by this library, so
		`lime rebuild switch --tools` is the equivalent entry point. Only Haxe
		and the haxelibs are needed; devkitPro is not.
	**/
	private static function rebuildTools(ctx:SwitchContext):Void
	{
		final ownPath = ctx.getLimeSwitchPath();
		final toolsPath = Path.combine(ownPath, "tools");
		final output = Path.combine(ownPath, "run.n");

		if (!SwitchProcess.commandAvailable("haxe"))
		{
			Log.error('lime-switch: "haxe" is not in PATH');
			return;
		}

		final limePath = Haxelib.getPath(new Haxelib("lime"));
		final hxpPath = Haxelib.getPath(new Haxelib("hxp"));

		if (limePath == null || limePath == "")
		{
			Log.error("lime-switch: Lime was not found");
			return;
		}

		final limeVersionProblem = SwitchProcess.getLimeVersionProblem(limePath);

		if (limeVersionProblem != null)
		{
			Log.error("lime-switch: " + limeVersionProblem);
			return;
		}

		if (hxpPath == null || hxpPath == "")
		{
			Log.error("lime-switch: hxp was not found");
			return;
		}

		Log.info("Rebuilding lime-switch tools (run.n)...");

		// Build with explicit classpaths instead of tools.hxml's `-lib lime` /
		// `-lib hxp`: haxe is launched from lime-switch's tools/ directory, so
		// `-lib` would resolve the global haxelib and miss Lime/hxp installed
		// only in the project's local `.haxelib/` repository (or compile
		// against a different Lime than the one the project uses).
		final limeVersion = SwitchProcess.getHaxelibField(limePath, "version");
		final args = [
			"-main", "RunSwitch",
			"-neko", output,
			"-cp", toolsPath,
			"-cp", Path.combine(ownPath, "src"),
			"-cp", SwitchProcess.getHaxelibClassPath(limePath),
			"-cp", SwitchProcess.getHaxelibClassPath(hxpPath),
			"-D", limeVersion != "" ? "lime=" + limeVersion : "lime",
			"-D", "lime-cffi",
			"-D", "tools",
			"-D", "optional-cffi"
		];

		final exitCode = SwitchProcess.runCommandExitCode("haxe", args, toolsPath);

		if (exitCode != 0)
		{
			Log.error('lime-switch: haxe failed with exit code $exitCode');
			return;
		}

		Log.info('lime-switch: tools rebuilt at $output');
	}

	/**
	 * Copies HxNXRuntime's toolchain into the native project.
	 *
	 * `${haxelib:hx-nx-runtime}` is normally resolved by executing
	 * `haxelib path` from the build directory. That fails outside the
	 * application's haxelib repository, so the path is resolved here and
	 * baked into the copied file.
	**/
	private static function installToolchain(projectPath:String):Bool
	{
		var nxRuntime = Haxelib.getPath(new Haxelib("hx-nx-runtime"));

		if (nxRuntime == null || nxRuntime == "")
		{
			Log.error("lime-switch: hx-nx-runtime was not found");
			return false;
		}

		var source = Path.combine(nxRuntime, "xml/nx-toolchain.xml");

		if (!FileSystem.exists(source))
		{
			Log.error('lime-switch: nx-toolchain.xml not found at $source');
			return false;
		}

		var content = File.getContent(source).split("${haxelib:hx-nx-runtime}").join(nxRuntime);

		File.saveContent(Path.combine(projectPath, "toolchain/nx-toolchain.xml"), content);

		return true;
	}

	/**
	 * Runs hxcpp without relying on HAXELIB_PATH or `haxelib run`.
	 *
	 * BuildTool treats an existing trailing directory argument as "called
	 * from haxelib": it takes the current directory as HXCPP and then changes
	 * to that trailing directory. Running hxcpp.n with the haxelib directory
	 * as cwd and the project path as the last argument therefore behaves
	 * exactly like `haxelib run hxcpp <buildFile>`, but resolves hxcpp from
	 * the path returned by Haxelib.getPath().
	**/
	private static function runHxcpp(hxcppPath:String, projectPath:String, flags:Array<String>, buildFile:String):Int
	{
		var hxcppBuild = Path.combine(hxcppPath, "hxcpp.n");

		if (!FileSystem.exists(hxcppBuild))
		{
			Log.error('lime-switch: hxcpp.n not found at $hxcppBuild');
			return 1;
		}

		var args = [hxcppBuild, buildFile].concat(flags);
		args.push(Path.tryFullPath(projectPath));

		return SwitchProcess.runCommandExitCode("neko", args, hxcppPath);
	}

	/**
	 * Returns hxcpp flags for aarch64.
	**/
	private static function hxcppFlags():Array<String>
	{
		final devkitPro = Sys.getEnv("DEVKITPRO");

		if (devkitPro == null || devkitPro == "")
		{
			Log.error("lime-switch: DEVKITPRO is not defined");
			return [];
		}

		final bin = devkitPro + "/devkitA64/bin/aarch64-none-elf-";

		final flags = [
			"-Dswitch=1",
			"-Dlime-switch=1",
			"-Dstatic_link",
			"-DHXCPP_ARM64",
			"-Dtoolchain=nx",
			"-Dnx=1",
			"-DHX_NX=1",
			"-D__SWITCH__",
			"-D__NX__",
			// Equivalent of `curl-config --cflags` from the portlibs libcurl
			// .pc file: static libcurl needs this define so its headers do
			// not try to import from a DLL.
			"-DCURL_STATICLIB",
			"-DDEVKITPRO=" + devkitPro,
			"-DCXX=" + bin + "g++",
			"-DHXCPP_AR=" + bin + "ar",
			"-DHXCPP_RANLIB=" + bin + "ranlib",
			"-DHXCPP_STRIP=" + bin + "strip"
		];

		// liblime.a is always built with Vulkan support compiled in (OpenGL
		// and Vulkan coexist), so the app define no longer affects the native
		// rebuild. It only reaches SwitchLinker.finalBuild(), which adds
		// libvulkan.a to the final NRO link.
		return flags;
	}

	/**
	 * Creates a directory symlink.
	**/
	private static function linkDirectory(source:String, target:String):Void
	{
		var exitCode = -1;

		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			final winSource = Path.tryFullPath(source).replace("/", "\\");
			final winTarget = Path.tryFullPath(target).replace("/", "\\");

			SwitchProcess.removePath(winTarget);

			exitCode = SwitchProcess.runCommandExitCode("cmd", ["/c", "mklink", "/D", winTarget, winSource]);
		}
		else
		{
			exitCode = SwitchProcess.runCommandExitCode("ln", ["-sfn", source, target]);
		}

		if (exitCode != 0)
		{
			if (System.hostPlatform == HostPlatform.WINDOWS)
			{
				Log.warn('lime-switch: mklink failed for $target (needs Administrator rights or Developer Mode); copying the folder instead');
			}
			else
			{
				Log.warn('lime-switch: ln failed for $target; copying the folder instead');
			}

			System.recursiveCopy(source, target);
		}
	}
}
