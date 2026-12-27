package internal.build.commands;

import haxe.io.Bytes;
import sys.io.File;
import sys.io.Process;
import sys.FileSystem;
import hxp.Haxelib;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;
import lime.tools.AssetHelper;
import lime.tools.AssetType;
import lime.tools.Icon;
import lime.tools.ProjectHelper;
import internal.build.SwitchLinker;
import internal.build.support.SwitchContext;
import internal.build.support.SwitchPreflight;
import internal.build.support.SwitchProcess;

using StringTools;

/**
	Handles the application-side `update` and `build` commands: templates, icon,
	Main.cpp, asset staging, the Haxe pass and the final link handoff.
**/
@:noCompletion
final class SwitchBuilder
{
	public static function update(ctx:SwitchContext):Void
	{
		// `lime build` runs update first, so this is the earliest point where
		// the toolchain can be checked before any asset or Haxe work.
		if (!SwitchPreflight.check(ctx, false))
		{
			return;
		}

		final project = ctx.project;

		AssetHelper.processLibraries(project, ctx.targetDirectory);

		final templateContext = generateContext(ctx);

		System.mkdir(ctx.targetDirectory);
		System.mkdir(ctx.targetDirectory + "/obj");
		System.mkdir(ctx.targetDirectory + "/haxe");
		System.mkdir(ctx.applicationDirectory);
		System.mkdir(ctx.switchAssetsDirectory);

		final romfsDirectory = Path.combine(ctx.switchAssetsDirectory, "romfs");
		System.mkdir(romfsDirectory);

		createIcon(ctx, templateContext);

		ProjectHelper.recursiveSmartCopyTemplate(project, "haxe", ctx.targetDirectory + "/haxe", templateContext);
		ProjectHelper.recursiveSmartCopyTemplate(project, ctx.targetType + "/hxml", ctx.targetDirectory + "/haxe", templateContext);
		ProjectHelper.recursiveSmartCopyTemplate(project, ctx.targetType + "/static", ctx.targetDirectory + "/obj", templateContext);

		// The template path order is not guaranteed, so install our own
		// Main.cpp explicitly (nxlink + romfs lifecycle).
		final mainTemplate = Path.combine(ctx.getLimeSwitchPath(), "templates/cpp/static/Main.cpp");

		if (FileSystem.exists(mainTemplate))
		{
			System.copyFile(mainTemplate, ctx.targetDirectory + "/obj/Main.cpp", templateContext);
		}
		else
		{
			Log.error("lime-switch: Main.cpp template not found at " + mainTemplate);
		}

		final externalRoot = ctx.getExternalRoot();

		if (externalRoot != null)
		{
			Log.warn('lime-switch: LIME_SWITCH_ROOT_PATH is set to "$externalRoot"; assets are staged in $romfsDirectory and will NOT be embedded in the NRO file. Copy its contents into $externalRoot/APP_CONTENT.');
		}

		for (asset in project.assets)
		{
			var path = Path.combine(romfsDirectory, asset.targetPath);

			if (asset.embed != true)
			{
				System.mkdir(Path.directory(path));

				if (asset.type != AssetType.TEMPLATE)
				{
					AssetHelper.copyAssetIfNewer(asset, path);
				}
				else
				{
					AssetHelper.copyAsset(asset, path, templateContext);
				}
			}
		}
	}

	public static function build(ctx:SwitchContext):Void
	{
		final project = ctx.project;

		// Fail before the Haxe pass and before make. The message names every
		// missing piece at once, instead of surfacing as a compiler or linker
		// error after minutes of compilation.
		if (!SwitchPreflight.check(ctx, true))
		{
			return;
		}

		final additionalLibs = SwitchPreflight.getAdditionalLibs(ctx);

		// Check the requested libraries before the Haxe pass and before make:
		// a missing liblua5.1.a otherwise surfaces as a linker error about
		// undefined symbols, which does not name the missing package.
		if (!SwitchPreflight.validateAdditionalLibs(ctx, additionalLibs))
		{
			return;
		}

		var hxml = ctx.targetDirectory + "/haxe/" + ctx.buildType + ".hxml";

		System.mkdir(ctx.targetDirectory);

		if (!FileSystem.exists(hxml))
		{
			Log.error('lime-switch: Missing Haxe build file at $hxml (run update first)');
		}

		// Lime always adds -D no-compilation to the generated HXML so that the
		// `haxe` pass only generates C++ and hxcpp compiles in a second run.
		// lime-switch compiles everything in the `haxe` pass instead, and Haxe
		// has no --undefine, so the define is stripped into a build copy.
		hxml = writeBuildHXML(hxml);

		final haxeArgs = [hxml, "-D", "HXCPP_ARM64", "-D", "nx", "-D", "HX_NX", "-D", "static_link"];

		final exitCode = System.runCommand("", "haxe", haxeArgs, true, false);

		if (exitCode != 0)
		{
			Log.error("lime-switch: Haxe compilation failed with exit code " + exitCode);
		}

		if (ctx.noOutput)
		{
			return;
		}

		final mainLib = Path.combine(ctx.targetDirectory, "obj/libApplicationMain" + (project.debug ? "-debug" : "") + ".a");
		final limeLib = ctx.getLimeLibraryPath();

		if (!FileSystem.exists(mainLib))
		{
			Log.error('lime-switch: Haxe did not produce $mainLib');
		}

		if (!FileSystem.exists(limeLib))
		{
			Log.error('lime-switch: liblime.a not found at $limeLib. Run "lime rebuild switch" first.');
		}

		final externalRoot = ctx.getExternalRoot();
		final romfs = externalRoot == null ? Path.tryFullPath(Path.combine(ctx.switchAssetsDirectory, "romfs")) : null;
		final cDefines = ["-DENABLE_NXLINK", "-DHX_NX"];

		if (externalRoot != null)
		{
			cDefines.push("-DLIME_SWITCH_NO_ROMFS");
		}

		// The Makefile and its build/ directory live next to the generated
		// C++ (Export/switch/obj).
		// Every path handed to the Makefile is absolute so `make` does not
		// depend on the directory it is launched from.
		SwitchLinker.finalBuild(
			{
				switchExportPath: Path.tryFullPath(Path.combine(ctx.targetDirectory, "obj")),
				projectName: project.app.file,
				projectTitle: project.meta.title,
				projectAuthor: project.meta.company,
				projectVersion: project.meta.version,
				mainLibPath: Path.tryFullPath(mainLib),
				limeLibPath: limeLib,
				hxcppPath: Haxelib.getPath(new Haxelib("hxcpp")),
				romfsPath: romfs,
				outputDir: Path.tryFullPath(ctx.applicationDirectory),
				switchAssetsDir: Path.tryFullPath(ctx.switchAssetsDirectory),
				maxJobs: 2,
				additionalLibs: additionalLibs,
				cDefines: cDefines,
				cppDefines: [],
				vulkan: ctx.isVulkanEnabled()
			}
		);
	}

	/**
	 * Writes a copy of Lime's generated HXML without `-D no-compilation`.
	**/
	private static function writeBuildHXML(hxml:String):String
	{
		final lines = File.getContent(hxml).split("\n");
		final filtered:Array<String> = [];

		for (line in lines)
		{
			final trimmed = line.trim();

			if (trimmed == "-D no-compilation" || trimmed == "-Dno-compilation")
			{
				continue;
			}

			filtered.push(line);
		}

		var buildHXML = hxml.substr(0, hxml.length - ".hxml".length) + ".build.hxml";

		File.saveContent(buildHXML, filtered.join("\n"));

		return buildHXML;
	}

	/**
	 * Generate the template context.
	**/
	private static function generateContext(ctx:SwitchContext):Dynamic
	{
		final project = ctx.project;
		final context = project.templateContext;

		context.OUTPUT_DIR = ctx.targetDirectory;
		context.CPP_DIR = ctx.targetDirectory + "/obj/";
		context.BUILD_DIR = project.app.path + "/" + SwitchContext.OUTPUT_DIRECTORY;
		context.LIME_SWITCH_ROOT_PATH = ctx.getExternalRoot();

		// A Haxe define cannot reach the prebuilt liblime.a, so the project's
		// choice of OpenGL profile and the applet-mode guard becomes a choice in the Main.cpp template.
		context.LIME_SWITCH_DESKTOP_GL = project.haxedefs.exists("LIME_SWITCH_DESKTOP_GL")
			|| project.defines.exists("LIME_SWITCH_DESKTOP_GL");

		context.LIME_SWITCH_VULKAN = ctx.isVulkanEnabled();

		context.LIME_SWITCH_NO_APPLET = project.haxedefs.exists("LIME_SWITCH_NO_APPLET")
			|| project.defines.exists("LIME_SWITCH_NO_APPLET");

		return context;
	}

	/**
	 * Convert a project icon to a 256x256 JPEG.
	**/
	private static function createIcon(ctx:SwitchContext, templateContext:Dynamic):Void
	{
		final project = ctx.project;
		final jpgPath = Path.combine(ctx.switchAssetsDirectory, "icon.jpg");

		final icons:Array<Icon> = [];

		if (project.icons != null)
		{
			for (icon in project.icons)
			{
				icons.push(icon);
			}
		}

		final defaultIcon = System.findTemplate(project.templatePaths, "default/icon.svg");

		if (defaultIcon != null)
		{
			icons.push(new Icon(defaultIcon));
		}

		if (icons.length == 0)
		{
			Log.warn('lime-switch: no Switch icon available (add an <icon path="..." /> entry to project.xml)');
			return;
		}

		// The project icon may be too small or in a format Lime cannot convert
		// (16x16 palette PNGs are common in Flixel demos), so keep trying with
		// the remaining candidates, ending with Lime's default SVG.
		//
		// Lime lets a project icon override the ones haxelibs contribute through
		// `priority`, where a higher value wins, but these candidates are tried
		// in order and the first one that converts is kept. Flixel adds its own
		// logo with priority -10, so without sorting, that logo is tried before
		// the project's own <icon> and wins. The sort is stable: icons with the
		// same priority keep the order they were declared in.
		final order:Array<Int> = [for (i in 0...icons.length) i];

		order.sort(function(a, b)
		{
			final difference = icons[b].priority - icons[a].priority;

			if (difference != 0)
			{
				return difference;
			}

			return a - b;
		});

		for (index in order)
		{
			if (createIconFrom(ctx, icons[index], jpgPath, templateContext))
			{
				return;
			}
		}

		Log.warn("lime-switch: could not create the Switch icon (tried " + icons.length + " candidate(s))");
	}

	/**
	 * Convert a project icon to a 256x256 JPEG with the IconConverter helper.
	 * Returns true if a JPEG was created.
	 *
	 * The conversion runs in its own Neko process: the haxelib build of
	 * Lime's tools is compiled with `optional-cffi`, which loads `lime.ndll`
	 * lazily by name only, so `lime.graphics.Image` fails here with
	 * "Failed to load library : lime.ndll" even though the haxelib release
	 * ships it. The helper is compiled without `optional-cffi` and starts
	 * inside Lime's ndll platform directory, where the ndll loads by name.
	**/
	private static function createIconFrom(ctx:SwitchContext, icon:Icon, jpgPath:String, templateContext:Dynamic):Bool
	{
		try
		{
			if (runIconConverter(ctx, icon.path, jpgPath))
			{
				templateContext.HAS_ICON = true;
				return true;
			}
		}
		catch (e:Dynamic)
		{
			Log.warn('lime-switch: could not convert icon ${icon.path}: $e');
		}

		return false;
	}

	private static function runIconConverter(ctx:SwitchContext, source:String, jpgPath:String):Bool
	{
		final limeSwitchPath = ctx.getLimeSwitchPath();
		final converterPath = Path.combine(limeSwitchPath, "tools/iconConverter.n");

		if (!FileSystem.exists(converterPath))
		{
			compileIconConverter(ctx, converterPath);
		}

		// The ndll platform directory: loading `lime.ndll` by name resolves
		// against the working directory the process starts in.
		final limePath = Haxelib.getPath(new Haxelib("lime"));
		final ndllDirectory = findLimeNDLLDirectory(limePath);

		if (ndllDirectory == null)
		{
			Log.warn("lime-switch: could not find lime.ndll for this platform, needed to convert the Switch icon");
			return false;
		}

		final previousDirectory = Sys.getCwd();

		// The converter runs with the ndll directory as its working
		// directory, so relative paths would stop resolving. The JPEG
		// target does not exist yet, so `FileSystem.fullPath` cannot be
		// used for it; resolve against the current directory instead.
		source = toAbsolutePath(source);
		jpgPath = toAbsolutePath(jpgPath);

		try
		{
			Sys.setCwd(ndllDirectory);
		}
		catch (e:Dynamic)
		{
			Log.warn('lime-switch: could not convert icon $source: $e');
			return false;
		}

		// `sys.io.Process` passes each argument as its own argv entry, so
		// paths with spaces survive (unlike `Sys.command`'s shell line).
		final process = new Process("neko", [converterPath, source, jpgPath, limePath]);
		final exitCode = process.exitCode();
		process.close();

		try
		{
			Sys.setCwd(previousDirectory);
		}
		catch (e:Dynamic) {}

		return exitCode == 0 && FileSystem.exists(jpgPath);
	}

	private static function compileIconConverter(ctx:SwitchContext, converterPath:String):Void
	{
		final limeSwitchPath = ctx.getLimeSwitchPath();
		final limePath = Haxelib.getPath(new Haxelib("lime"));
		final limeClassPath = SwitchProcess.getHaxelibClassPath(limePath);
		final iconSourceDirectory = Path.combine(limeSwitchPath, "tools/icon");

		System.mkdir(Path.directory(converterPath));

		final args = [
			"-cp", iconSourceDirectory,
			"-cp", limeClassPath,
			"-D", "lime",
			"-D", "lime-cffi",
			"-main", "IconConverter",
			"-neko", converterPath
		];

		final result = SwitchProcess.runCommandExitCode("haxe", args, Haxelib.workingDirectory);

		if (result != 0 || !FileSystem.exists(converterPath))
		{
			Log.error("lime-switch: could not compile the icon converter helper (haxe exit code " + result + ")");
		}
	}

	/**
	 * Absolute version of `path`, also when it does not exist yet.
	**/
	private static function toAbsolutePath(path:String):String
	{
		return Path.isAbsolute(path) ? path : Path.addTrailingSlash(Sys.getCwd()) + path;
	}

	/**
	 * The `ndll/<platform>` directory of the active Lime for this host.
	**/
	private static function findLimeNDLLDirectory(limePath:String):String
	{
		final platform = System.hostPlatform;
		final architecture = System.hostArchitecture;

		final directoryName = switch (platform)
		{
			case HostPlatform.WINDOWS: architecture == ARM64 ? "WindowsArm64" : (architecture == X64 ? "Windows64" : "Windows");
			case HostPlatform.MAC: architecture == ARM64 ? "MacArm64" : (architecture == X64 ? "Mac64" : "Mac");
			default: architecture == ARM64 ? "LinuxArm64" : (architecture == X64 ? "Linux64" : "Linux");
		}

		final directory = Path.combine(Path.combine(limePath, "ndll"), directoryName);

		return FileSystem.exists(directory) ? Path.addTrailingSlash(directory) : null;
	}
}
