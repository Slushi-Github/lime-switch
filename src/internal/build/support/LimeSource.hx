package internal.build.support;

import sys.FileSystem;
import hxp.Log;
import hxp.Path;
import hxp.System;

using StringTools;

/**
	Resolves the Lime source tree used to rebuild `liblime.a`.

	The haxelib release of Lime ships the Haxe library, tools and ndlls, but
	not the native `project/` directory (C/C++ sources and the bundled
	dependencies). When the active Lime does not provide a complete native
	source tree, lime-switch downloads the matching release source once into
	`lime-switch/project/limeSource/<version>` and reuses it.

	`LIME_SWITCH_LIME_SOURCE` can point at an existing Lime source checkout
	instead, which also works offline or with another Lime mirror.
**/
@:noCompletion
final class LimeSource
{
	/** Repository cloned when only the haxelib release of Lime is installed. */
	static final REPOSITORY_URL = "https://github.com/openfl/lime.git";

	/**
		Submodules referenced by `project/Build.xml`: the bundled native
		dependencies it compiles, plus HashLink's headers for `CFFI.h`.
	**/
	static final SUBMODULES = [
		"project/lib/cairo",
		"project/lib/freetype",
		"project/lib/hashlink",
		"project/lib/lzma",
		"project/lib/pixman",
		"project/lib/png",
		"project/lib/zlib-ng"
	];

	/** Files that prove the native sources and their submodules are complete. */
	static final REQUIRED_FILES = [
		"project/src/ExternalInterface.cpp",
		"project/lib/custom/zlib-ng/zlib.h",
		"project/lib/cairo/src/cairo.h",
		"project/lib/freetype/include/freetype/freetype.h",
		"project/lib/hashlink/src/hl.h",
		"project/lib/lzma/src/LzmaDec.c",
		"project/lib/pixman/pixman/pixman.h",
		"project/lib/png/png.h",
		"project/lib/zlib-ng/adler32.c"
	];

	/**
		Returns a Lime source tree with `project/{src,include,lib}` for the
		installed Lime version, fetching it into lime-switch's cache when the
		active Lime only has the haxelib release files.
	**/
	public static function resolve(ctx:SwitchContext, limePath:String, limeVersion:String, limeSwitchPath:String):String
	{
		final explicit = getExplicitSource(ctx);

		if (explicit != null)
		{
			final sourcePath = Path.tryFullPath(explicit);

			if (!isComplete(sourcePath))
			{
				Log.error('lime-switch: LIME_SWITCH_LIME_SOURCE points to $sourcePath, which is not a complete Lime source tree '
					+ '(missing native sources or submodules such as project/lib/cairo)');
			}

			final sourceVersion = SwitchProcess.getHaxelibField(sourcePath, "version");

			if (sourceVersion != "" && limeVersion != "" && sourceVersion != limeVersion)
			{
				Log.warn('lime-switch: LIME_SWITCH_LIME_SOURCE is Lime $sourceVersion, but the active Lime is $limeVersion');
			}

			return sourcePath;
		}

		if (isComplete(limePath))
		{
			return limePath;
		}

		final cachePath = Path.combine(limeSwitchPath, "project/limeSource/" + limeVersion);

		if (isComplete(cachePath) && sourceVersionMatches(cachePath, limeVersion))
		{
			Log.info('lime-switch: Using cached Lime $limeVersion native sources at $cachePath');
			return cachePath;
		}

		if (FileSystem.exists(cachePath))
		{
			SwitchProcess.removePath(cachePath);
		}

		return fetch(limeVersion, cachePath);
	}

	/**
		True when `path` has the native sources Build.xml needs, including
		the populated submodules. A `haxelib git lime` checkout without
		`git submodule update --init` fails this check.
	**/
	public static function isComplete(path:String):Bool
	{
		if (path == null || path == "" || !FileSystem.exists(path))
		{
			return false;
		}

		for (file in REQUIRED_FILES)
		{
			if (!FileSystem.exists(Path.combine(path, file)))
			{
				return false;
			}
		}

		return true;
	}

	static function sourceVersionMatches(sourcePath:String, version:String):Bool
	{
		final sourceVersion = SwitchProcess.getHaxelibField(sourcePath, "version");
		return sourceVersion == "" || version == "" || sourceVersion == version;
	}

	/**
		Reads `LIME_SWITCH_LIME_SOURCE` from project defines or the environment.
	**/
	static function getExplicitSource(ctx:SwitchContext):String
	{
		var value:String = null;

		if (ctx.project.haxedefs != null && ctx.project.haxedefs.exists("LIME_SWITCH_LIME_SOURCE"))
		{
			value = ctx.project.haxedefs.get("LIME_SWITCH_LIME_SOURCE");
		}

		if ((value == null || value == "") && ctx.project.defines != null && ctx.project.defines.exists("LIME_SWITCH_LIME_SOURCE"))
		{
			final defineValue:Dynamic = ctx.project.defines.get("LIME_SWITCH_LIME_SOURCE");
			value = defineValue != null ? Std.string(defineValue) : null;
		}

		if (value == null || value == "")
		{
			value = Sys.getEnv("LIME_SWITCH_LIME_SOURCE");
		}

		if (value == null)
		{
			return null;
		}

		value = StringTools.trim(value);
		return value == "" ? null : value;
	}

	static function fetch(version:String, cachePath:String):String
	{
		if (!SwitchProcess.commandAvailable("git"))
		{
			Log.error('lime-switch: Lime $version is installed from haxelib without its native project/ sources, '
				+ 'and "git" is not in PATH to download them. Install git or set LIME_SWITCH_LIME_SOURCE '
				+ 'to a Lime source checkout that has project/ and its submodules.');
		}

		final parent = Path.directory(cachePath);
		final temporary = cachePath + ".tmp";

		System.mkdir(parent);

		Log.info('lime-switch: Lime $version from haxelib has no native sources; downloading only the required files from $REPOSITORY_URL (tag $version) once...');

		var fetched = tryClone(version, temporary, true);

		if (!fetched)
		{
			// Older git versions do not support partial clones; retry without
			// the blob filter before giving up on the tag.
			SwitchProcess.removePath(temporary);
			fetched = tryClone(version, temporary, false);
		}

		if (!fetched)
		{
			SwitchProcess.removePath(temporary);
			Log.error('lime-switch: Could not prepare the Lime $version source tree from $REPOSITORY_URL. '
				+ 'Check your network connection, or set LIME_SWITCH_LIME_SOURCE to a Lime source checkout.');
		}

		SwitchProcess.removePath(cachePath);
		FileSystem.rename(temporary, cachePath);

		Log.info('lime-switch: Lime $version native sources cached at $cachePath');
		return cachePath;
	}

	static function tryClone(version:String, target:String, useFilter:Bool):Bool
	{
		for (tag in [version, "v" + version])
		{
			if (cloneAtTag(tag, target, useFilter))
			{
				return true;
			}

			SwitchProcess.removePath(target);
		}

		return false;
	}

	static function cloneAtTag(tag:String, target:String, useFilter:Bool):Bool
	{
		final cloneArgs = ["clone", "--depth", "1", "--branch", tag, "--sparse"];

		if (useFilter)
		{
			cloneArgs.push("--filter=blob:none");
		}

		cloneArgs.push(REPOSITORY_URL);
		cloneArgs.push(target);

		if (SwitchProcess.runCommandExitCode("git", cloneArgs) != 0)
		{
			return false;
		}

		// Only the directories used by the native build; project/lib keeps
		// the *-files.xml lists and custom/ headers from the main repository.
		if (SwitchProcess.runCommandExitCode("git", ["sparse-checkout", "set", "project/src", "project/include", "project/lib"], target) != 0)
		{
			return false;
		}

		final submoduleArgs = ["submodule", "update", "--init", "--depth", "1"].concat(SUBMODULES);

		if (SwitchProcess.runCommandExitCode("git", submoduleArgs, target) != 0)
		{
			return false;
		}

		return isComplete(target);
	}
}
