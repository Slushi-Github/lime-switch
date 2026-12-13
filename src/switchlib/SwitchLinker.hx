package switchlib;

import hxp.Log;
import hxp.Path;
import hxp.System;
import sys.FileSystem;
import sys.io.File;

using StringTools;

/**
 * Build options for SwitchLinker
 */
@:noCompletion
typedef SwitchBuildOptions =
{
	switchExportPath:String,
	projectName:String,
	projectTitle:String,
	projectAuthor:String,
	projectVersion:String,
	mainLibPath:String,
	limeLibPath:String,
	hxcppPath:String,
	romfsPath:String,
	outputDir:String,
	switchAssetsDir:String,
	maxJobs:Int,
	?additionalLibs:Array<String>,
	?cDefines:Array<String>,
	?cppDefines:Array<String>,
	?vulkan:Bool
}

/**
 * Generates the devkitPro Makefile used to link the final NRO and runs make.

 * The structure follows HaxeNXCompiler's MakefileNRO flow: Main.cpp lives in
 * `<targetDirectory>/obj`, haxe's `libApplicationMain.a` is linked together
 * with lime's `liblime.a`, and devkitPro's libnx `switch_rules` build the NRO.
 */
@:noCompletion
final class SwitchLinker
{
	public static function finalBuild(options:SwitchBuildOptions):Void
	{
		final templatePath = Path.combine(getLimeSwitchPath(), "templates/switch/MakefileNRO");

		if (!FileSystem.exists(templatePath))
		{
			Log.error('lime-switch: missing Makefile template at $templatePath');
			return;
		}

		var makefile = File.getContent(templatePath);

		makefile = replaceTag(makefile, "SWITCH_PROJECT_NAME", options.projectName);
		makefile = replaceTag(makefile, "APP_TITLE", options.projectTitle);
		makefile = replaceTag(makefile, "APP_AUTHOR", options.projectAuthor);
		makefile = replaceTag(makefile, "APP_VERSION", options.projectVersion);
		makefile = replaceTag(makefile, "HAXE_MAIN_LIB", options.mainLibPath);
		makefile = replaceTag(makefile, "HXCPP_PATH", options.hxcppPath);
		makefile = replaceTag(makefile, "ROMFS", options.romfsPath == null ? "" : options.romfsPath);
		makefile = replaceTag(makefile, "ROMFS_ARG", options.romfsPath == null || options.romfsPath == ""
			? "" : "ROMFS := " + options.romfsPath);
		makefile = replaceTag(makefile, "OUT_DIR", options.outputDir);
		makefile = replaceTag(makefile, "SWITCH_ASSETS_DIR", options.switchAssetsDir);
		makefile = replaceTag(makefile, "LIME_LIB_DIR", Path.directory(options.limeLibPath));
		makefile = replaceTag(makefile, "C_DEFINES", joinDefines(options.cDefines));
		makefile = replaceTag(makefile, "CPP_DEFINES", joinDefines(options.cppDefines));
		makefile = replaceTag(makefile, "LIBS", joinLibs(options));

		final makefilePath = Path.combine(options.switchExportPath, "Makefile");
		File.saveContent(makefilePath, makefile);

		final jobs = options.maxJobs > 0 ? options.maxJobs : 1;

		Log.info("-----------------------------");

		final previousDirectory = Sys.getCwd();
		var exitCode = 1;

		try
		{
			// Sys.command() returns the real exit code and quotes the
			// arguments on both Windows and Unix. hxp's runCommand() throws
			// on a non-zero exit, and with ignoreErrors it returns 0, so an
			// old NRO could be reported as a successful build.
			Sys.setCwd(options.switchExportPath);
			exitCode = Sys.command("make", ["-j" + jobs]);
		}
		catch (e:Dynamic)
		{
			exitCode = 1;
		}

		try
		{
			Sys.setCwd(previousDirectory);
		}
		catch (e:Dynamic) {}

		Log.info("-----------------------------");

		if (exitCode != 0)
		{
			Log.error("lime-switch: make failed with exit code " + exitCode);
			return;
		}

		final nro = Path.combine(options.outputDir, options.projectName + ".nro");

		if (!FileSystem.exists(nro))
		{
			Log.error("lime-switch: expected NRO not found at " + nro);
		}
	}

	public static function getLimeSwitchPath():String
	{
		return hxp.Haxelib.getPath(new hxp.Haxelib("lime-switch"));
	}

	private static function replaceTag(content:String, tag:String, value:String):String
	{
		if (value == null)
		{
			value = "";
		}

		return content.split("[" + tag + "]").join(value);
	}

	private static function joinDefines(defines:Array<String>):String
	{
		if (defines == null)
		{
			return "";
		}

		return defines.join(" ");
	}

	private static function joinLibs(options:SwitchBuildOptions):String
	{
		var libs = [
			"-llime",
			// SDL2 is compiled from source into liblime.a (project/switchLibs),
			// so portlibs' prebuilt libSDL2.a is no longer linked here.
			"-lharfbuzz",
			"-lvorbisfile",
			"-lvorbis",
			"-logg",
			"-lopenal",
			"-lEGL",
			"-lglapi",
			"-ldrm_nouveau",
			"-ljpeg",
			"-lbz2",
			"-lavformat",
			"-lavcodec",
			"-lswresample",
			"-lswscale",
			"-lavutil",
			"-ldav1d",
			"-lpthread",
			"-lm",
			"-lstdc++"
		];

		if (options.vulkan == true)
		{
			// mesa-switch/libvulkan.a is linked statically (loaderless NVK).
			// The library is built once (with OpenGL + Vulkan support); the
			// app's -Dlime_vulkan only changes this final link, exactly like
			// the LIME_SWITCH_GL hint selects the GL profile without
			// rebuilding liblime.a.
			final vulkanLibDir = Path.combine(getLimeSwitchPath(), "project/build/vulkan/lib");

			libs.push("-L" + vulkanLibDir);

			// SDL resolves the ICD entry point through a weak symbol so apps
			// without Vulkan never pull it. -u forces the member into the link
			// when the app does enable Vulkan.
			// mesa-switch/libvulkan.a is linked statically (loaderless NVK).
			// Pull the loaderless shim explicitly: GNU ld does not extract an
			// archive member for a weak undefined reference, and that object
			// is the one whose constructor configures NVK for the Switch GPU
			// (without it vkEnumeratePhysicalDevices returns zero devices).
			libs.push("-Wl,-u,vkGetInstanceProcAddr");
			libs.push("-Wl,-u,vk_icdGetInstanceProcAddr");
			libs.push("-lvulkan");

			// Dependencies of Mesa's Vulkan driver. They resolve from the
			// portlibs, or from the Vulkan staging directory when present.
			libs.push("-lexpat");
			libs.push("-lzstd");

			if (FileSystem.exists(Path.combine(vulkanLibDir, "libelf.a")))
			{
				libs.push("-lelf");
			}
		}

		if (options.additionalLibs != null)
		{
			for (lib in options.additionalLibs)
			{
				lib = lib.trim();

				if (lib == "")
				{
					continue;
				}

				if (!lib.startsWith("-l"))
				{
					lib = "-l" + lib;
				}

				if (libs.indexOf(lib) == -1)
				{
					libs.push(lib);
				}
			}
		}

		return libs.join(" ");
	}
}
