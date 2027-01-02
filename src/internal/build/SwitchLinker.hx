package internal.build;

import hxp.Log;
import hxp.Path;
import hxp.System;
import sys.FileSystem;
import sys.io.File;
import sys.io.Process;
import sys.thread.Lock;
import sys.thread.Mutex;
import sys.thread.Thread;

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

		final previousDirectory = Sys.getCwd();
		var exitCode = 1;
		final outputMutex = new Mutex();
		var progressActive = false;

		final clearLine = "\r\x1b[K";

		function emit(line:String):Void
		{
			outputMutex.acquire();

			try
			{
				if (progressActive)
				{
					Sys.print(clearLine);
					progressActive = false;
				}

				Log.info(line);
				Sys.stdout().flush();
			}
			catch (e:Dynamic) {}

			outputMutex.release();
		}

		function showProgress(text:String):Void
		{
			outputMutex.acquire();

			try
			{
				Sys.print(clearLine + text);
				Sys.stdout().flush();
				progressActive = true;
			}
			catch (e:Dynamic) {}

			outputMutex.release();
		}

		function finishProgress(text:String):Void
		{
			outputMutex.acquire();

			try
			{
				if (progressActive)
				{
					Sys.print(clearLine);
					progressActive = false;
				}

				Log.info(text);
				Sys.stdout().flush();
			}
			catch (e:Dynamic) {}

			outputMutex.release();
		}

		emit("-----------------------------");

		try
		{
			Sys.setCwd(options.switchExportPath);

			final process = new Process("make", ["-j" + jobs]);
			final stderrDone = new Lock();

			// Compiler/linker diagnostics arrive on stderr. Read that pipe on its
			// own thread so a busy stderr can never block the build, and print
			// each line as soon as make produces it.
			Thread.create(function()
			{
				try
				{
					while (true)
					{
						emit(process.stderr.readLine());
					}
				}
				catch (e:Dynamic) {}

				stderrDone.release();
			});

			// Collapse libnx's make/elf2nro chatter into a single live progress
			// line, replacing it as each RomFS asset is written.
			var romfsStarted = false;
			var romfsTotal = 0;
			var romfsWritten = 0;

			function progressLine(asset:String):String
			{
				final count = if (romfsTotal > 0)
				{
					romfsWritten + "/" + romfsTotal + " files";
				}
				else
				{
					romfsWritten == 1 ? "1 file" : romfsWritten + " files";
				}

				final suffix = asset == "" ? "" : "  " + asset;
				return " - Writing " + count + " to RomFS..." + suffix;
			}

			function startRomfs():Void
			{
				if (romfsStarted)
				{
					return;
				}

				romfsStarted = true;
				romfsTotal = countFiles(options.romfsPath);
				showProgress(progressLine(""));
			}

			function finishRomfs():Void
			{
				if (!romfsStarted)
				{
					return;
				}

				final count = romfsWritten > 0 ? romfsWritten : romfsTotal;
				final files = count == 1 ? "1 file" : count + " files";
				finishProgress(" - Writing " + files + " to RomFS...");
				romfsStarted = false;
			}

			try
			{
				while (true)
				{
					final line = process.stdout.readLine();

					if (line.startsWith("linking "))
					{
						emit(style("Link: ") + line.substr(8).trim());
					}
					else if (line.startsWith("built ... "))
					{
						final target = line.substr(10).trim();

						if (target.endsWith(".nacp"))
						{
							emit(style("NACP: ") + target);
						}
						else if (target.endsWith(".nro"))
						{
							finishRomfs();
							emit(style("NRO: ") + target);
						}
						else
						{
							emit(style("Built: ") + target);
						}
					}
					else if (line.startsWith("Visiting directories"))
					{
						startRomfs();
					}
					else if (line.startsWith("Calculating metadata"))
					{
						// elf2nro chatter, already summarized above.
					}
					else if (line.startsWith("Writing ") && line.indexOf(" to RomFS image") != -1)
					{
						startRomfs();
						romfsWritten++;
						final asset = relativeRomfsPath(extractRomfsPath(line), options.romfsPath);

						// elf2nro writes all assets in a few milliseconds, faster than
						// a terminal can repaint a replaced line. Pace the display over
						// a short budget so the per-asset progress is actually visible.
						final delay = Math.min(0.05, 0.9 / Math.max(1, romfsTotal));

						if (delay > 0)
						{
							Sys.sleep(delay);
						}

						showProgress(progressLine(asset));
					}
					else
					{
						emit(line);
					}
				}
			}
			catch (e:Dynamic) {}

			stderrDone.wait();
			exitCode = process.exitCode();
			process.close();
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

		emit("-----------------------------");

		if (exitCode != 0)
		{
			Log.error("lime-switch: make failed with exit code " + exitCode);
			return;
		}

		final nro = Path.combine(options.outputDir, options.projectName + ".nro");

		if (!FileSystem.exists(nro))
		{
			Log.error("lime-switch: Expected NRO not found at " + nro);
		}
	}

	private static inline function style(text:String):String
	{
		return "\x1b[31m" + text + "\x1b[0m";
	}

	private static function extractRomfsPath(line:String):String
	{
		final prefix = "Writing ";
		final suffix = " to RomFS image";
		final end = line.indexOf(suffix);

		if (end > prefix.length)
		{
			return line.substr(prefix.length, end - prefix.length).trim();
		}

		return "";
	}

	private static function relativeRomfsPath(file:String, root:String):String
	{
		var normalized = file.replace("\\", "/");

		if (root != null && root != "")
		{
			final base = root.replace("\\", "/");

			if (normalized.startsWith(base))
			{
				var relative = normalized.substr(base.length);

				if (relative.startsWith("/"))
				{
					relative = relative.substr(1);
				}

				return relative;
			}
		}

		final index = normalized.indexOf("romfs/");

		if (index != -1)
		{
			return normalized.substr(index + 6);
		}

		return normalized;
	}

	private static function countFiles(path:String):Int
	{
		if (path == null || path == "" || !FileSystem.exists(path))
		{
			return 0;
		}

		if (!FileSystem.isDirectory(path))
		{
			return 1;
		}

		var count = 0;

		for (name in FileSystem.readDirectory(path))
		{
			count += countFiles(Path.combine(path, name));
		}

		return count;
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
		final libs = [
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
			"-lcurl",

			"-lavformat",
			"-lavcodec",
			"-lswresample",
			"-lswscale",
			"-lavutil",
			// FFmpeg's static portlibs archives call the unprefixed zlib
			// API. liblime.a bundles zlib-ng under the lime_ prefix, so the
			// portlibs libz.a is what resolves these references.
			"-lz",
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
