package internal.build.support;

import sys.FileSystem;
import hxp.Haxelib;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;
import internal.build.VulkanRuntime;

using StringTools;

/**
	Checks that lime-switch can actually build for the Switch before any Haxe
	or native work starts, and validates optional native libraries.
**/
@:noCompletion
final class SwitchPreflight
{
	/**
	 * Checks, before any Haxe or native work, that lime-switch can actually
	 * build for the Switch. All problems are collected and reported in one
	 * go, because Log.error() exits.
	 *
	 * `forBuild` adds the pieces only the final application needs (Haxe,
	 * make/sh and liblime.a); `update` and `rebuild` do not require them.
	**/
	public static function check(context:SwitchContext, forBuild:Bool):Bool
	{
		final problems:Array<String> = [];
		final devkitPro = Sys.getEnv("DEVKITPRO");
		final executable = System.hostPlatform == HostPlatform.WINDOWS ? ".exe" : "";

		final project = context.project;
		final haxelibName = SwitchContext.HAXELIB_NAME;

		if (devkitPro == null || devkitPro == "")
		{
			problems.push("DEVKITPRO is not set");
		}
		else
		{
			final libnx = Path.combine(devkitPro, "libnx");

			requireFile(problems, Path.combine(libnx, "include/switch.h"), "libnx headers");
			requireFile(problems, Path.combine(libnx, "lib/libnx.a"), "libnx library");
			requireFile(problems, Path.combine(libnx, "switch_rules"), "libnx make rules");
			requireDirectory(problems, Path.combine(devkitPro, "portlibs/switch/lib"), "Switch portlibs");
			requireFile(problems, Path.combine(devkitPro, "portlibs/switch/lib/libcurl.a"), "switch-curl (libcurl)");

			final bin = Path.combine(devkitPro, "devkitA64/bin");

			for (tool in ["aarch64-none-elf-g++", "aarch64-none-elf-as", "aarch64-none-elf-ar", "aarch64-none-elf-ranlib", "aarch64-none-elf-strip"])
			{
				requireFile(problems, Path.combine(bin, tool + executable), "devkitA64 toolchain");
			}
		}

		requireHaxelib(problems, "lime", "Lime");
		final limePath = Haxelib.getPath(new Haxelib("lime"));

		if (limePath != null && limePath != "")
		{
			final limeVersionProblem = SwitchProcess.getLimeVersionProblem(limePath);

			if (limeVersionProblem != null)
			{
				problems.push(limeVersionProblem);
			}
		}

		requireHaxelib(problems, "hxcpp", "libhxcpp");
		requireHaxelib(problems, haxelibName, "lime-switch");
		requireHaxelib(problems, "hx-nx-runtime", "HxNXRuntime");

		if (forBuild)
		{
			requireCommand(problems, "haxe");
			requireCommand(problems, "make");

			if (System.hostPlatform == HostPlatform.WINDOWS)
			{
				requireCommand(problems, "sh");
			}

			if (devkitPro != null && devkitPro != "")
			{
				final tools = Path.combine(devkitPro, "tools/bin");

				// The NRO rules run these at the end of the build. bin2s is
				// only used when the assets are packed into RomFS.
				for (tool in ["nacptool", "npdmtool", "elf2nso"])
				{
					requireFile(problems, Path.combine(tools, tool + executable), "devkitPro tools");
				}

				if (context.getExternalRoot() == null)
				{
					requireFile(problems, Path.combine(tools, "bin2s" + executable), "devkitPro tools");
				}
			}

			final limeLib = context.getLimeLibraryPath();

			if (limeLib == null || !FileSystem.exists(limeLib))
			{
				problems.push('liblime.a not found at $limeLib (run "lime rebuild switch" first)');
			}

			if (context.isVulkanEnabled())
			{
				if (!VulkanRuntime.ensureStaged(context.getLimeSwitchPath()))
				{
					problems.push('Vulkan runtime not staged at ${VulkanRuntime.stagedLibPath(context.getLimeSwitchPath())}');
				}
			}
		}

		if (problems.length == 0)
		{
			return true;
		}

		Log.error("lime-switch: cannot compile for Nintendo Switch:\n  - " + problems.join("\n  - ")
			+ "\nInstall devkitPro with the Switch development packages (switch-dev, switch-tools, switch-mesa, switch-openal-soft, ...) and set DEVKITPRO.");

		return false;
	}

	/**
	 * Get additional libraries specified for the project.
	**/
	public static function getAdditionalLibs(context:SwitchContext):Array<String>
	{
		final libs:Array<String> = [];
		final project = context.project;

		var raw = project.config.getString("switch.libs", "");

		if (project.haxedefs.exists("LIME_SWITCH_LIBS"))
		{
			raw = project.haxedefs.get("LIME_SWITCH_LIBS");
		}

		for (lib in raw.split(","))
		{
			lib = lib.trim();

			if (lib != "" && libs.indexOf(lib) == -1)
			{
				libs.push(lib);
			}
		}

		return libs;
	}

	/**
	 * Checks that every `-l<name>` from `<config:switch libs="..." />` (or
	 * `LIME_SWITCH_LIBS`) resolves to a file the linker will find.
	 *
	 * The linker only reports undefined symbols, which does not tell the
	 * user which package is missing. This runs before the Haxe pass and
	 * before make, so a typo or an uninstalled portlib fails in seconds.
	**/
	public static function validateAdditionalLibs(context:SwitchContext, libs:Array<String>):Bool
	{
		if (libs.length == 0)
		{
			return true;
		}

		final searchPaths = getLibrarySearchPaths(context);

		// Without DEVKITPRO there is nothing to check against; the Makefile
		// already stops with its own message.
		if (searchPaths.length == 0)
		{
			return true;
		}

		final missing:Array<String> = [];

		for (lib in libs)
		{
			var name = lib.trim();

			if (name.startsWith("-l"))
			{
				name = name.substr(2);
			}

			// Flags, -L paths and absolute files are passed to the linker as
			// they are (or become -l<flag>), so they cannot be checked here.
			if (name == "" || name.startsWith("-") || name.indexOf("/") != -1)
			{
				continue;
			}

			if (!libraryExists(name, searchPaths))
			{
				missing.push(name);
			}
		}

		if (missing.length == 0)
		{
			return true;
		}

		final expected = [for (name in missing) "lib" + name + ".a"].join(", ");

		Log.error('lime-switch: native library not found: ' + missing.join(", ")
			+ "\n  expected: " + expected
			+ "\n  searched in: " + searchPaths.join(", ")
			+ '\n  install the devkitPro package that provides it (try "dkp-pacman -Ss ' + missing[0] + '") or remove it from <config:switch libs="..." />');

		return false;
	}

	private static function libraryExists(name:String, searchPaths:Array<String>):Bool
	{
		for (directory in searchPaths)
		{
			for (extension in [".a", ".so"])
			{
				if (FileSystem.exists(Path.combine(directory, "lib" + name + extension)))
				{
					return true;
				}
			}
		}

		return false;
	}

	/**
	 * The directories the generated Makefile hands to the linker with `-L`,
	 * plus the toolchain's own library directories for libc/libm/libgcc.
	**/
	private static function getLibrarySearchPaths(context:SwitchContext):Array<String>
	{
		final devkitPro = Sys.getEnv("DEVKITPRO");

		if (devkitPro == null || devkitPro == "")
		{
			return [];
		}

		final paths = [
			Path.combine(devkitPro, "portlibs/switch/lib"),
			Path.combine(devkitPro, "libnx/lib"),
			Path.directory(context.getLimeLibraryPath()),
			Path.combine(devkitPro, "devkitA64/aarch64-none-elf/lib")
		];

		final gccLib = Path.combine(devkitPro, "devkitA64/lib/gcc/aarch64-none-elf");

		if (FileSystem.exists(gccLib) && FileSystem.isDirectory(gccLib))
		{
			for (entry in FileSystem.readDirectory(gccLib))
			{
				final path = Path.combine(gccLib, entry);

				if (FileSystem.isDirectory(path))
				{
					paths.push(path);
				}
			}
		}

		return paths;
	}

	private static function requireFile(problems:Array<String>, path:String, description:String):Void
	{
		if (!FileSystem.exists(path))
		{
			problems.push('$description not found at $path');
		}
	}

	private static function requireDirectory(problems:Array<String>, path:String, description:String):Void
	{
		if (!FileSystem.exists(path) || !FileSystem.isDirectory(path))
		{
			problems.push('$description not found at $path');
		}
	}

	private static function requireHaxelib(problems:Array<String>, name:String, description:String):Void
	{
		final path = Haxelib.getPath(new Haxelib(name));

		if (path == null || path == "" || !FileSystem.exists(path))
		{
			problems.push('$description is not installed (haxelib install $name)');
		}
	}

	private static function requireCommand(problems:Array<String>, name:String):Void
	{
		if (SwitchProcess.commandAvailable(name))
		{
			return;
		}

		if (System.hostPlatform == HostPlatform.WINDOWS && (name == "make" || name == "sh"))
		{
			problems.push('$name is not in PATH (run lime from the devkitPro MSYS2 shell or add it to your PATH)');
		}
		else
		{
			problems.push('$name is not in PATH');
		}
	}
}
