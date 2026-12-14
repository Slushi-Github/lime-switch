package switchlib;

import haxe.io.Bytes;
import sys.io.File;
import sys.FileSystem;
import DateTools;
import hxp.Haxelib;
import hxp.HXML;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;
import lime.graphics.Image;
import lime.graphics.ImageFileFormat;
import lime.tools.Architecture;
import lime.tools.AssetHelper;
import lime.tools.AssetType;
import lime.tools.DeploymentHelper;
import lime.tools.HXProject;
import lime.tools.Icon;
import lime.tools.IconHelper;
import lime.tools.Orientation;
import lime.tools.PlatformTarget;
import lime.tools.ProjectHelper;
import switchlib.download.SwitchSha256;

using StringTools;

/**
	Nintendo Switch target handler for Lime.

	The native part (liblime.a) is rebuilt from Lime's own sources into
	`lime-switch/project/build/liblime.a`. `lime-switch/project` mirrors a Lime
	project directory: src, include and lib are symlinks into the Lime
	checkout, while native holds lime-switch's own Switch overrides. The build
	works without modifying Lime.

	The final application is linked by SwitchLinker using devkitPro's libnx
	Makefile rules, following HaxeNXCompiler's structure.
 */
class SwitchPlatform extends PlatformTarget
{
	private var applicationDirectory:String;
	private var executablePath:String;
	private var targetType:String;
	private var switchAssetsDirectory:String;

	public static inline final HAXELIB_NAME = "lime-switch";
	public static inline final OUTPUT_DIRECTORY = "switch";
	public static inline final NATIVE_PROJECT_DIRECTORY = "project";
	public static inline final NATIVE_OUTPUT_DIRECTORY = "project/build";
	public static inline final LIME_LIBRARY = "liblime.a";
	public static inline final DEPLOY_DIRECTORY = "deploys";
	public static inline final COPY_CONTENT_DIRECTORY = "COPY_CONTENT_TO_SD";
	public static inline final INSTRUCTIONS_FILE = "INSTRUCTIONS.txt";

	public function new(command:String, _project:HXProject, targetFlags:Map<String, String>)
	{
		super(command, _project, targetFlags);

		var defaults = new HXProject();

		defaults.meta =
			{
				title: "MyApplication",
				description: "",
				packageName: "com.example.myapp",
				version: "1.0.0",
				company: "",
				companyUrl: "",
				buildNumber: null,
				companyId: ""
			};

		defaults.app =
			{
				main: "Main",
				file: "MyApplication",
				path: "Export",
				preloader: "",
				swfVersion: 17,
				url: "",
				init: null
			};

		defaults.window =
			{
				width: 1280,
				height: 720,
				parameters: "{}",
				background: 0xFFFFFF,
				fps: 60,
				hardware: true,
				display: 0,
				resizable: true,
				borderless: false,
				orientation: Orientation.AUTO,
				vsync: false,
				fullscreen: false,
				allowHighDPI: false,
				alwaysOnTop: false,
				antialiasing: 0,
				allowShaders: true,
				requireShaders: false,
				depthBuffer: true,
				stencilBuffer: true,
				colorDepth: 32,
				maximized: false,
				minimized: false,
				hidden: false,
				title: ""
			};

		defaults.architectures = [ARM64];

		for (i in 1...project.windows.length)
		{
			defaults.windows.push(defaults.window);
		}

		defaults.merge(project);
		project = defaults;

		// Lime defines `lime-curl` for Switch before it processes lime-switch,
		// but curl is not compiled for this target.
		project.haxedefs.remove("lime-curl");
		project.defines.remove("lime-curl");

		// Audio on Switch is managed by OpenAL Soft plus Lime's own Vorbis
		// bindings for Ogg and the PCM decoder for WAV, never SDL_sound.
		// Lime defines `lime_sdl_sound` for every native target, but that
		// code path is not compiled into liblime.a here (see
		// templates/switch/Build.xml), so drop it from the Haxe build.
		project.haxedefs.remove("lime_sdl_sound");
		project.defines.remove("lime_sdl_sound");


		for (excludeArchitecture in project.excludeArchitectures)
		{
			project.architectures.remove(excludeArchitecture);
		}

		targetType = "cpp";

		var outputDirectory = project.config.getString("switch.output-directory", OUTPUT_DIRECTORY);
		targetDirectory = Path.combine(project.app.path, outputDirectory);
		applicationDirectory = targetDirectory + "/bin/";
		executablePath = Path.combine(applicationDirectory, project.app.file);
		switchAssetsDirectory = Path.combine(applicationDirectory, "SWITCH_ASSETS");
	}

	//////////////////////////////////
	// Commands
	//////////////////////////////////

	public override function build():Void
	{
		// Fail before the Haxe pass and before make. The message names every
		// missing piece at once, instead of surfacing as a compiler or linker
		// error after minutes of compilation.
		if (!preflight(true))
		{
			return;
		}

		final additionalLibs = getAdditionalLibs();

		// Check the requested libraries before the Haxe pass and before make:
		// a missing liblua5.1.a otherwise surfaces as a linker error about
		// undefined symbols, which does not name the missing package.
		if (!validateAdditionalLibs(additionalLibs))
		{
			return;
		}

		var hxml = targetDirectory + "/haxe/" + buildType + ".hxml";

		System.mkdir(targetDirectory);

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

		if (noOutput)
		{
			return;
		}

		final mainLib = Path.combine(targetDirectory, "obj/libApplicationMain" + (project.debug ? "-debug" : "") + ".a");
		final limeLib = getLimeLibraryPath();

		if (!FileSystem.exists(mainLib))
		{
			Log.error('lime-switch: Haxe did not produce $mainLib');
		}

		if (!FileSystem.exists(limeLib))
		{
			Log.error('lime-switch: liblime.a not found at $limeLib. Run "lime rebuild switch" first.');
		}

		final externalRoot = getExternalRoot();
		final romfs = externalRoot == null ? Path.tryFullPath(Path.combine(switchAssetsDirectory, "romfs")) : null;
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
				switchExportPath: Path.tryFullPath(Path.combine(targetDirectory, "obj")),
				projectName: project.app.file,
				projectTitle: project.meta.title,
				projectAuthor: project.meta.company,
				projectVersion: project.meta.version,
				mainLibPath: Path.tryFullPath(mainLib),
				limeLibPath: limeLib,
				hxcppPath: Haxelib.getPath(new Haxelib("hxcpp")),
				romfsPath: romfs,
				outputDir: Path.tryFullPath(applicationDirectory),
				switchAssetsDir: Path.tryFullPath(switchAssetsDirectory),
				maxJobs: 2,
				additionalLibs: additionalLibs,
				cDefines: cDefines,
				cppDefines: [],
				vulkan: isVulkanEnabled()
			}
		);
	}

	public override function clean():Void
	{
		if (FileSystem.exists(targetDirectory))
		{
			System.removeDirectory(targetDirectory);
		}
	}

	/**
	 * Exports the project to a ZIP package.
	*/
	public override function deploy():Void
	{
		// `haxelib run lime deploy switch -args --assets-only` regenerates just the
		// asset archive and its signature table, without needing an NRO.
		final assetsOnly = additionalArguments.indexOf("--assets-only") != -1
			|| project.targetFlags.exists("assets-only");

		Log.info("lime-switch: assetsOnly = " + assetsOnly);

		if (assetsOnly)
		{
			if (!hasStagedAssets())
			{
				Log.error('lime-switch: --assets-only requires staged assets (build with LIME_SWITCH_ROOT_PATH first)');
				return;
			}

			packageAssets();
			return;
		}

		final nroPath = Path.combine(applicationDirectory, project.app.file + ".nro");

		if (!FileSystem.exists(nroPath))
		{
			Log.error('lime-switch: NRO not found at $nroPath (run "lime build switch" first)');
			return;
		}

		// hxp writes the archive itself on Windows; everywhere else it calls
		// `zip`. Check before staging the assets, not after copying them.
		if (System.hostPlatform != HostPlatform.WINDOWS && !commandAvailable("zip"))
		{
			Log.error('lime-switch: The "zip" program is required to create the deploy package (install it with your package manager)');
		}

		final deployDirectory = Path.combine(targetDirectory, DEPLOY_DIRECTORY);
		final stagingDirectory = Path.combine(targetDirectory, "deploy");

		System.mkdir(deployDirectory);

		if (FileSystem.exists(stagingDirectory))
		{
			System.removeDirectory(stagingDirectory);
		}

		System.mkdir(stagingDirectory);
		System.copyFile(nroPath, Path.combine(stagingDirectory, project.app.file + ".nro"));

		// Assets only need to travel in the package when they are not embedded
		// in the NRO, which is exactly the LIME_SWITCH_ROOT_PATH case.
		final sdLayout = hasStagedAssets() ? getSdAssetsLayout() : null;

		if (sdLayout != null)
		{
			System.recursiveCopy(Path.combine(switchAssetsDirectory, "romfs"), Path.combine(stagingDirectory, COPY_CONTENT_DIRECTORY + "/" + sdLayout.relative));
		}

		File.saveContent(Path.combine(stagingDirectory, INSTRUCTIONS_FILE), buildInstructions(sdLayout));

		final zipPath = Path.combine(deployDirectory, buildDeployFileName());

		if (FileSystem.exists(zipPath))
		{
			FileSystem.deleteFile(zipPath);
		}

		Log.info("lime-switch: Packaging " + zipPath);

		try
		{
			System.compress(stagingDirectory, zipPath);
		}
		catch (e:Dynamic)
		{
			Log.error('lime-switch: Could not create the package: $e');
		}

		System.removeDirectory(stagingDirectory);

		if (!FileSystem.exists(zipPath))
		{
			Log.error("lime-switch: The package was not created. On Linux and macOS this command needs the `zip` program (install it with your package manager).");
		}

		final stat = FileSystem.stat(zipPath);
		final sizeMB = Math.round((stat.size / 1024.0 / 1024.0) * 100) / 100;

		Log.info('lime-switch: Package created at $zipPath ($sizeMB MB)');
	}

	/**
		Creates `<App>-assets.zip` and `assets-table.txt` in the deploys folder.

		The ZIP carries a small signature file (default `assets.sha256`) whose
		only content is an "assets id": a stable hash of the staged files. The
		table maps the application version to that id and to the SHA-256 of the
		ZIP, so the app can tell whether its installed assets are current.

		The id cannot be the ZIP hash: a file inside the archive cannot contain
		the hash of that archive, because adding it would change the hash.
	**/
	private function packageAssets():Void
	{
		if (!hasStagedAssets())
		{
			Log.error('lime-switch: No staged assets to package (run "lime build switch" first)');
			return;
		}

		final sha256Command = findSha256Command();

		if (sha256Command == null)
		{
			Log.error("lime-switch: No SHA-256 tool found (install coreutils for sha256sum, or shasum)");
			return;
		}

		final romfsDirectory = Path.combine(switchAssetsDirectory, "romfs");
		final signatureFile = getAssetsSignatureFile();
		final version = getAssetsVersion();
		final assetsId = computeAssetsId(romfsDirectory, signatureFile);

		File.saveContent(Path.combine(romfsDirectory, signatureFile), assetsId + "\n");

		final deployDirectory = Path.combine(targetDirectory, DEPLOY_DIRECTORY);
		System.mkdir(deployDirectory);

		final zipPath = Path.combine(deployDirectory, project.app.file + "-assets.zip");

		if (FileSystem.exists(zipPath))
		{
			FileSystem.deleteFile(zipPath);
		}

		Log.info("lime-switch: Packaging assets into " + zipPath);
		
		// System.compress can hang silently on some systems; we log before/after.
		Log.info("lime-switch: Compressing...");
		var zipSuccess = false;
		try
		{
			System.compress(romfsDirectory, zipPath);
			zipSuccess = FileSystem.exists(zipPath) && FileSystem.stat(zipPath).size > 0;
		}
		catch (e:Dynamic)
		{
			zipSuccess = false;
		}

		if (!zipSuccess)
		{
			Log.error("lime-switch: The asset package was not created");
			return;
		}

		Log.info("lime-switch: Computing SHA-256...");
		final sha256 = computeFileSha256(sha256Command, zipPath);
		Log.info('lime-switch: SHA-256 = $sha256');
		
		final tablePath = Path.combine(deployDirectory, "assets-table.txt");

		Log.info('lime-switch: Updating assets table at $tablePath');
		updateAssetsTable(tablePath, version, assetsId, sha256);
		Log.info("lime-switch: Assets table updated");

		final stat = FileSystem.stat(zipPath);
		final sizeMB = Math.round((stat.size / 1024.0 / 1024.0) * 100) / 100;

		Log.info('lime-switch: Assets package created at $zipPath ($sizeMB MB)');
		Log.info('lime-switch: Version $version');
		Log.info('lime-switch: Signature table updated at $tablePath');
		Sys.println("");
		Sys.println("Paste this into Project.xml so the app can detect old assets:");
		Sys.println("  <haxedef name=\"LIME_SWITCH_DOWNLOAD_ASSETS_SHA256\" value=\"" + assetsId + "\" />");
	}

	private function getAssetsSignatureFile():String
	{
		final value = getDefine("LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_FILE");

		return (value != null && StringTools.trim(value) != "") ? StringTools.trim(value) : "assets.sha256";
	}

	private function getAssetsVersion():String
	{
		final value = getDefine("LIME_SWITCH_DOWNLOAD_ASSETS_VERSION");

		if (value != null && StringTools.trim(value) != "")
			return StringTools.trim(value);

		if (project.meta != null && project.meta.version != null && project.meta.version != "")
			return project.meta.version;

		return "0.0.0";
	}

	private function getDefine(name:String):String
	{
		try
		{
			if (project.defines != null && project.defines.exists(name))
			{
				final value:Dynamic = project.defines.get(name);

				if (value != null)
					return Std.string(value);
			}
		}
		catch (e:Dynamic) {}

		try
		{
			final env = Sys.getEnv(name);

			if (env != null && StringTools.trim(env) != "")
				return env;
		}
		catch (e:Dynamic) {}

		return null;
	}

	/**
		Stable hash of the staged files (path, size and modification time).
		Cheap, and it changes whenever the assets really change.
	**/
	private static function computeAssetsId(directory:String, signatureFile:String):String
	{
		final entries = new Array<String>();

		collectAssetEntries(directory, "", signatureFile, entries);

		entries.sort(function(a, b)
		{
			return (a < b) ? -1 : ((a > b) ? 1 : 0);
		});

		final sha = new SwitchSha256();

		for (entry in entries)
		{
			final bytes = Bytes.ofString(entry + "\n");
			sha.update(bytes, 0, bytes.length);
		}

		return SwitchSha256.hex(sha.digest()).toLowerCase().substr(0, 16);
	}

	private static function collectAssetEntries(root:String, relative:String, signatureFile:String, out:Array<String>):Void
	{
		final directory = (relative == "") ? root : Path.combine(root, relative);

		for (name in FileSystem.readDirectory(directory))
		{
			if (relative == "" && name == signatureFile)
				continue;

			final next = (relative == "") ? name : relative + "/" + name;
			final full = Path.combine(root, next);

			if (FileSystem.isDirectory(full))
			{
				collectAssetEntries(root, next, signatureFile, out);
			}
			else
			{
				final stat = FileSystem.stat(full);
				out.push(next + "|" + stat.size + "|" + stat.mtime.getTime());
			}
		}
	}

		/**
	 * Returns the name of the SHA-256 tool available on this host,
	 * or null if none is installed.
	 */
	private static function findSha256Command():String
	{
		final candidates = switch (System.hostPlatform)
		{
			case HostPlatform.WINDOWS: ["certutil"];
			case HostPlatform.MAC: ["shasum", "sha256sum"];
			default: ["sha256sum", "shasum"];
		}

		for (command in candidates)
		{
			if (commandAvailable(command))
				return command;
		}

		return null;
	}

	private static function computeFileSha256(command:String, path:String):String
	{
		final args = switch (command)
		{
			case "certutil": ["-hashfile", path.replace("/", "\\"), "SHA256"];
			case "shasum": ["-a", "256", path];
			default: [path];
		}

		final proc = new sys.io.Process(command, args);
		final output = proc.stdout.readAll().toString();
		final error = proc.stderr.readAll().toString();
		final code = proc.exitCode();
		proc.close();

		if (code != 0)
			throw 'lime-switch: $command failed with exit code $code: $error $output';

		final pattern = ~/^[0-9a-f]{64}$/;

		for (line in output.split("\n"))
		{
			final trimmed = line.trim();

			// certutil prints the hash on its own line (older Windows versions
			// separate the bytes with spaces); the others print "<hash>  <file>".
			final candidate = (command == "certutil" ? trimmed.replace(" ", "") : trimmed.split(" ")[0]).toLowerCase();

			if (pattern.match(candidate))
				return candidate;
		}

		throw 'lime-switch: could not read the hash from $command output: $output';
	}

	/**
		Rewrites the table keeping one row per version, replacing the row for
		`version` when it already exists.
	**/
	private static function updateAssetsTable(path:String, version:String, assetsId:String, sha256:String):Void
	{
		var rows = new Array<String>();

		if (FileSystem.exists(path))
		{
			for (line in File.getContent(path).split("\n"))
			{
				var trimmed = StringTools.trim(line);

				if (trimmed == "" || StringTools.startsWith(trimmed, "#"))
					continue;

				var fields = new Array<String>();

				for (field in trimmed.split("\t").join(" ").split(" "))
				{
					if (field != "")
						fields.push(field);
				}

				if (fields.length < 2 || fields[0] == version)
					continue;

				rows.push(fields[0] + " " + fields[1] + ((fields.length > 2) ? " " + fields[2] : ""));
			}
		}

		rows.push(version + " " + assetsId + " " + sha256);

		var content = "# app version   assets id        sha256 of the archive\n";

		for (row in rows)
		{
			content += row + "\n";
		}

		File.saveContent(path, content);
	}

	public override function display():Void
	{
		if (project.targetFlags.exists("output-file"))
		{
			Sys.println(executablePath);
			return;
		}

		Sys.println(getDisplayHXML().toString());
	}

	public override function rebuild():Void
	{
		// `lime rebuild switch -tools` only regenerates this library's handler
		// (run.n). Lime turns single-dash arguments into target flags, while
		// `--tools` goes into haxeflags; accept both so the friendlier
		// spelling works too. It needs Haxe and the haxelibs, not devkitPro,
		// so it runs before the toolchain preflight.
		if (project.targetFlags.exists("tools")
			|| (project.haxeflags != null && project.haxeflags.indexOf("--tools") != -1))
		{
			rebuildTools();
			return;
		}

		if (!preflight(false))
		{
			return;
		}

		final ownPath = getLimeSwitchPath();
		final limePath = Haxelib.getPath(new Haxelib("lime"));
		final hxcppPath = Haxelib.getPath(new Haxelib("hxcpp"));
		final projectPath = Path.combine(ownPath, NATIVE_PROJECT_DIRECTORY);
		final library = getLimeLibraryPath();

		Log.info("lime-switch: Preparing Lime native build for Nintendo Switch...");

		if (hxcppPath == null || hxcppPath == "")
		{
			Log.error("lime-switch: HXCPP was not found");
		}

		System.mkdir(projectPath);

		// Lime only applies -clean to build/update/test, never to rebuild, so
		// honor it here: a full rebuild is needed when the active Lime checkout
		// changes, because hxcpp compares timestamps and would otherwise reuse
		// objects compiled against the previous Lime.
		if (project.targetFlags.exists("clean"))
		{
			removePath(Path.combine(projectPath, "obj"));
			removePath(Path.combine(projectPath, "build"));
		}

		// Never call System.removeDirectory() on the project directory: it
		// follows symlinks and would delete Lime's own sources. `native` is
		// not touched: it holds lime-switch's own sources.
		removePath(Path.combine(projectPath, "src"));
		removePath(Path.combine(projectPath, "include"));
		removePath(Path.combine(projectPath, "lib"));
		removePath(Path.combine(projectPath, "toolchain"));

		linkDirectory(Path.combine(limePath, "project/src"), Path.combine(projectPath, "src"));
		linkDirectory(Path.combine(limePath, "project/include"), Path.combine(projectPath, "include"));
		linkDirectory(Path.combine(limePath, "project/lib"), Path.combine(projectPath, "lib"));

		final buildTemplate = Path.combine(ownPath, "templates/switch/Build.xml");

		File.saveContent(Path.combine(projectPath, "Build.xml"), File.getContent(buildTemplate));

		System.mkdir(Path.combine(projectPath, "toolchain"));
		System.mkdir(Path.combine(ownPath, NATIVE_OUTPUT_DIRECTORY));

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

	public override function run():Void
	{
		final nroPath = Path.combine(applicationDirectory, project.app.file + ".nro");

		// `--ip=1.2.3.4` reaches the platform as the "ip" target flag; the
		// project file fallback is <config:switch ip="..." />.
		var consoleIP = targetFlags.get("ip");

		if (consoleIP == null || consoleIP == "")
		{
			consoleIP = project.config.getString("switch.ip");
		}

		if (consoleIP != null)
		{
			consoleIP = consoleIP.trim();
		}

		// nxlink happily accepts anything here and then fails with a DNS or
		// connection error, so reject values that are not a dotted IPv4.
		if (consoleIP != null && consoleIP != "" && !isValidIPv4(consoleIP))
		{
			Log.error('lime-switch: "$consoleIP" is not a valid IPv4 address (expected something like 192.168.1.120)');
			return;
		}

		if (!FileSystem.exists(nroPath))
		{
			Log.error('lime-switch: NRO not found at $nroPath');
			return;
		}

		if (consoleIP == null || consoleIP == "")
		{
			Log.warn("Console IP not found, letting nxlink decide");
		}

		final stat = FileSystem.stat(nroPath);
		final sizeMB = Math.round((stat.size / 1024.0 / 1024.0) * 100) / 100;
		final destination = (consoleIP == null || consoleIP == "") ? "???" : consoleIP;

		Log.info('Sending: [${project.app.file}.nro] ($sizeMB MB) to $destination');

		final devkitPro = Sys.getEnv("DEVKITPRO");

		if (devkitPro == null || devkitPro == "")
		{
			Log.error("lime-switch: DEVKITPRO is not defined");
			return;
		}

		var nxlink = Path.combine(devkitPro, "tools/bin/nxlink");

		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			nxlink += ".exe";
		}

		if (!FileSystem.exists(nxlink))
		{
			Log.error('lime-switch: nxlink not found at $nxlink (install switch-tools)');
			return;
		}

		final arguments = (consoleIP == null || consoleIP == "")
			? ["-s", nroPath]
			: ["-a", consoleIP, nroPath, "-s"];

		Log.info("-----------------------------");

		// hxp throws on a non-zero exit, so the check below would never run.
		final exitCode = runCommandExitCode(nxlink, arguments);

		// Ctrl+C ends `lime test` by stopping nxlink with SIGINT. That is the
		// expected way out, not a connection failure, so stay quiet about it.
		if (wasInterrupted(exitCode))
		{
			return;
		}

		if (exitCode != 0)
		{
			Log.error("lime-switch: nxlink failed (is the console in hbmenu with NetLoader opened?)");
		}
	}

	public override function update():Void
	{
		// `lime build` runs update first, so this is the earliest point where
		// the toolchain can be checked before any asset or Haxe work.
		if (!preflight(false))
		{
			return;
		}

		AssetHelper.processLibraries(project, targetDirectory);

		final context = generateContext();

		System.mkdir(targetDirectory);
		System.mkdir(targetDirectory + "/obj");
		System.mkdir(targetDirectory + "/haxe");
		System.mkdir(applicationDirectory);
		System.mkdir(switchAssetsDirectory);

		final romfsDirectory = Path.combine(switchAssetsDirectory, "romfs");
		System.mkdir(romfsDirectory);

		createIcon(context);

		ProjectHelper.recursiveSmartCopyTemplate(project, "haxe", targetDirectory + "/haxe", context);
		ProjectHelper.recursiveSmartCopyTemplate(project, targetType + "/hxml", targetDirectory + "/haxe", context);
		ProjectHelper.recursiveSmartCopyTemplate(project, targetType + "/static", targetDirectory + "/obj", context);

		// The template path order is not guaranteed, so install our own
		// Main.cpp explicitly (nxlink + romfs lifecycle).
		final mainTemplate = Path.combine(getLimeSwitchPath(), "templates/cpp/static/Main.cpp");

		if (FileSystem.exists(mainTemplate))
		{
			System.copyFile(mainTemplate, targetDirectory + "/obj/Main.cpp", context);
		}
		else
		{
			Log.error("lime-switch: Main.cpp template not found at " + mainTemplate);
		}

		final externalRoot = getExternalRoot();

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
					AssetHelper.copyAsset(asset, path, context);
				}
			}
		}
	}

	/**
	 * Watch for file changes.
	*/
	public override function watch():Void
	{
		final hxml = getDisplayHXML();

		if (hxml == null)
		{
			return;
		}

		final dirs = hxml.getClassPaths(true);
		final command = ProjectHelper.getCurrentCommand();

		System.watch(command, dirs);
	}

	@ignore public override function install():Void {}
	@ignore public override function trace():Void {}
	@ignore public override function uninstall():Void {}

	//////////////////////////////////
	// Helpers
	//////////////////////////////////

	/**
	 * Generate the template context.
	 * 
	 * @return Context
	 */
	private function generateContext():Dynamic
	{
		final context = project.templateContext;

		context.OUTPUT_DIR = targetDirectory;
		context.CPP_DIR = targetDirectory + "/obj/";
		context.BUILD_DIR = project.app.path + "/" + OUTPUT_DIRECTORY;
		context.LIME_SWITCH_ROOT_PATH = getExternalRoot();

		// A Haxe define cannot reach the prebuilt liblime.a, so the project's
		// choice of OpenGL profile and the applet-mode guard becomes a choice in the Main.cpp template.
		context.LIME_SWITCH_DESKTOP_GL = project.haxedefs.exists("LIME_SWITCH_DESKTOP_GL")
			|| project.defines.exists("LIME_SWITCH_DESKTOP_GL");

		context.LIME_SWITCH_VULKAN = isVulkanEnabled();

		context.LIME_SWITCH_NO_APPLET = project.haxedefs.exists("LIME_SWITCH_NO_APPLET")
			|| project.defines.exists("LIME_SWITCH_NO_APPLET");

		return context;
	}

	/**
	 * Return the HXML to use for the display.
	 * 
	 * @return HXML
	*/
	private override function getDisplayHXML():HXML
	{
		final path = targetDirectory + "/haxe/" + buildType + ".hxml";

		if (FileSystem.exists(path))
		{
			return File.getContent(path);
		}

		final context = project.templateContext;
		final hxml = HXML.fromString(context.HAXE_FLAGS);
		hxml.addClassName(context.APP_MAIN);
		hxml.cpp = "_";
		hxml.noOutput = true;

		return hxml;
	}

	/**
	 * Convert a project icon to a 256x256 JPEG.
	 * 
	 * @param context
	 */
	private function createIcon(context:Dynamic):Void
	{
		final pngPath = Path.combine(switchAssetsDirectory, "icon_temp.png");
		final jpgPath = Path.combine(switchAssetsDirectory, "icon.jpg");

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

		order.sort(function (a, b)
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
			if (createIconFrom(icons[index], pngPath, jpgPath, context))
			{
				return;
			}
		}

		Log.warn("lime-switch: could not create the Switch icon (tried " + icons.length + " candidate(s))");
	}

	/**
	 * Convert a project icon to a 256x256 JPEG.
	 * Returns true if a JPEG was created.
	 * 
	 * @param icon The icon to convert.
	 * @param pngPath The path to the temporary PNG file.
	 * @param jpgPath The path to the JPEG file.
	 * @param context The template context.
	 * 
	 * @returns True if a JPEG was created.
	*/
	private function createIconFrom(icon:Icon, pngPath:String, jpgPath:String, context:Dynamic):Bool
	{
		var created = false;

		try
		{
			if (IconHelper.createIcon([icon], 256, 256, pngPath))
			{
				final image = Image.fromFile(pngPath);

				if (image != null)
				{
					if (image.width != 256 || image.height != 256)
					{
						image.resize(256, 256);
					}

					final bytes = image.encode(ImageFileFormat.JPEG, 100);

					if (bytes != null)
					{
						File.saveBytes(jpgPath, bytes);
						context.HAS_ICON = true;
						created = true;
					}
				}
			}
		}
		catch (e:Dynamic)
		{
			Log.warn('lime-switch: could not convert icon ${icon.path}: $e');
		}

		if (FileSystem.exists(pngPath))
		{
			FileSystem.deleteFile(pngPath);
		}

		return created;
	}

	/**
	 * Writes a copy of Lime's generated HXML without `-D no-compilation`.
	 * 
	 * @param hxml The original HXML
	 * 
	 * @return The path to the copy
	 */
	private function writeBuildHXML(hxml:String):String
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
	 * Get addtional libraries specified for the project.
	 * 
	 * @return The list of additional libraries
	 */
	private function getAdditionalLibs():Array<String>
	{
		final libs:Array<String> = [];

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
	 * 
	 * @param libs The list of libraries to check
	 * 
	 * @return True if all libraries were found
	 */
	private function validateAdditionalLibs(libs:Array<String>):Bool
	{
		if (libs.length == 0)
		{
			return true;
		}

		final searchPaths = getLibrarySearchPaths();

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

	/**
	 * Checks if a library with the given name exists in any of the given
	 * directories.
	 * 
	 * @param name The name of the library
	 * @param searchPaths The directories to search
	 * 
	 * @return True if the library exists
	*/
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
	 * 
	 * @return The search paths
	 */
	private function getLibrarySearchPaths():Array<String>
	{
		final devkitPro = Sys.getEnv("DEVKITPRO");

		if (devkitPro == null || devkitPro == "")
		{
			return [];
		}

		final paths = [
			Path.combine(devkitPro, "portlibs/switch/lib"),
			Path.combine(devkitPro, "libnx/lib"),
			Path.directory(getLimeLibraryPath()),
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

	/**
	 * Get the value of `LIME_SWITCH_ROOT_PATH`
	 * 
	 * @return The path
	*/
	private function getExternalRoot():String
	{
		var value = project.haxedefs.get("LIME_SWITCH_ROOT_PATH");

		if (value == null || value == "")
		{
			value = project.defines.get("LIME_SWITCH_ROOT_PATH");
		}

		return (value == null || value == "") ? null : value;
	}

	/**
	 * True when the assets were staged outside the NRO and actually contain
	 * files. That is the only case where the package needs a
	 * `COPY_CONTENT_TO_SD` folder.
	 * 
	 * @return True when assets were staged
	 */
	private function hasStagedAssets():Bool
	{
		if (getExternalRoot() == null)
		{
			return false;
		}

		return hasFiles(Path.combine(switchAssetsDirectory, "romfs"));
	}

	/**
	 * Checks if a directory contains any files.
	 * 
	 * @param directory The directory to check
	 * @return True if it contains files
	 */
	private static function hasFiles(directory:String):Bool
	{
		if (!FileSystem.exists(directory) || !FileSystem.isDirectory(directory))
		{
			return false;
		}

		for (entry in FileSystem.readDirectory(directory))
		{
			final fullPath = Path.combine(directory, entry);

			if (!FileSystem.isDirectory(fullPath) || hasFiles(fullPath))
			{
				return true;
			}
		}

		return false;
	}

	/**
	 * Where the staged assets go inside the package, and the path the NRO
	 * reads them from on the console.
	 * 
	 * `LIME_SWITCH_ROOT_PATH` is normally `sdmc:/switch/<App>`, so the folder
	 * inside `COPY_CONTENT_TO_SD` mirrors that path relative to the SD root
	 * and the whole thing can be copied to the card in one go. Assets live in
	 * the `APP_CONTENT` subfolder, next to `LimeSwitchData`.
	 * 
	 * @return The layout
	 */
	private function getSdAssetsLayout():{relative:String, target:String}
	{
		final root = getExternalRoot();

		if (root == null)
		{
			return null;
		}

		final configured = root.trim();
		var path = StringTools.replace(configured, "\\", "/");

		if (path.startsWith("sdmc:"))
		{
			path = path.substr("sdmc:".length);

			while (path.startsWith("/"))
			{
				path = path.substr(1);
			}

			while (path.endsWith("/"))
			{
				path = path.substr(0, path.length - 1);
			}

			if (path != "")
			{
				return {relative: path + "/APP_CONTENT", target: "sdmc:/" + path + "/APP_CONTENT"};
			}
		}

		// Not an SD path (or empty): keep a predictable folder and write the
		// exact path from the project in the instructions.
		return {relative: "switch/" + project.app.file + "/APP_CONTENT", target: configured + "/APP_CONTENT"};
	}

	/**
	 * `<app>_<version>_<date>_<time>.zip`, with anything that is not safe in
	 * a file name replaced by underscores.
	 * 
	 * @return The file name
	 */
	private function buildDeployFileName():String
	{
		final appName = sanitizeFileName(project.app.file);
		final version = sanitizeFileName(project.meta.version);
		final timestamp = DateTools.format(Date.now(), "%Y-%m-%d_%H-%M-%S");

		return (version == "" ? appName : appName + "_" + version) + "_" + timestamp + ".zip";
	}

	/**
	 * Sanitize a string for using it as file name
	 * 
	 * @param value The file
	 * 
	 * @return The sanitized string
	 */
	private static function sanitizeFileName(value:String):String
	{
		if (value == null || value == "")
		{
			return "";
		}

		final buffer = new StringBuf();

		for (i in 0...value.length)
		{
			final character = value.charAt(i);

			if (isSafeFileNameChar(character.charCodeAt(0)))
			{
				buffer.add(character);
			}
			else
			{
				buffer.add("_");
			}
		}

		return buffer.toString();
	}

	/**
	 * Check if a character is allowed in a file name.
	 * 
	 * @param code The character code
	 * 
	 * @return True if it is
	*/
	private static inline function isSafeFileNameChar(code:Int):Bool
	{
		return (code >= "a".code && code <= "z".code)
			|| (code >= "A".code && code <= "Z".code)
			|| (code >= "0".code && code <= "9".code)
			|| code == "-".code
			|| code == "_".code
			|| code == ".".code;
	}

	/**
	 * The instructions file is generated from the project, so it only
	 * mentions the steps this build actually needs.
	 * 
	 * @param sdLayout The SD layout
	 * 
	 * @return The instructions
	 */
	private function buildInstructions(sdLayout:{relative:String, target:String}):String
	{
		final appName = project.app.file;
		final version = project.meta.version;
		final noApplet = project.haxedefs.exists("LIME_SWITCH_NO_APPLET")
			|| project.defines.exists("LIME_SWITCH_NO_APPLET");

		final lines:Array<String> = [];

		lines.push(project.meta.title + " " + version + " (Nintendo Switch)");
		lines.push("");
		lines.push("This package contains:");
		lines.push("  " + appName + ".nro");

		if (sdLayout != null)
		{
			lines.push("  " + COPY_CONTENT_DIRECTORY + "/  (files that must be copied to the SD card)");
		}

		lines.push("");
		lines.push("How to install:");
		lines.push("");
		lines.push("  1. Copy " + appName + ".nro to the switch folder on your SD card,");
		lines.push("     so it ends up at sdmc:/switch/" + appName + ".nro");

		if (sdLayout != null)
		{
			lines.push("");
			lines.push("  2. Copy the contents of " + COPY_CONTENT_DIRECTORY + "/ to the root of");
			lines.push("     the SD card, keeping the folders. That places the assets at:");
			lines.push("       " + sdLayout.target);
			lines.push("     Without them the app starts but cannot load its assets.");
		}
		else
		{
			lines.push("");
			lines.push("  2. Nothing else to copy: the assets are packed inside the NRO.");
		}

		lines.push("");
		lines.push("  3. Start the app from the homebrew menu.");

		if (noApplet)
		{
			lines.push("");
			lines.push("IMPORTANT: this app only runs in application mode.");
			lines.push("  Do not launch it from the Album. Start the homebrew menu from a app");
			lines.push("  instead (hold R while starting a title) and launch " + appName + " from");
			lines.push("  there. In applet mode it shows a notice and closes, because it needs");
			lines.push("  the extra memory of a full application.");
		}

		lines.push("");
		lines.push("Notes:");
		lines.push("  - Requires a custom firmware with homebrew support (Atmosphere).");

		final crashDirectory = getCrashReportDirectory();

		if (crashDirectory != null)
		{
			lines.push("  - If the app crashes, and the app not has a custom crash handler, a report is saved automatically to");
			lines.push("    " + crashDirectory);
		}
		else
		{
			lines.push("  - If the app crashes, and the app not has a custom crash handler, press MINUS on the crash screen to save a");
			lines.push("    report to sdmc:/switch/HxNXRuntime/nativeCrashes");
		}

		// CRLF keeps the file readable in old Windows editors; everywhere else
		// LF is what editors expect.
		final newline = System.hostPlatform == HostPlatform.WINDOWS ? "\r\n" : "\n";

		return lines.join(newline) + newline;
	}

	/**
	 * Mirrors the path `Main.cpp` hands to `nxCrashInstall()`: the project
	 * root when `LIME_SWITCH_ROOT_PATH` is set, where the report is written as
	 * soon as the crash happens. Returns null when the runtime default is
	 * used, which is only written when MINUS is pressed on the crash screen.
	 * 
	 * @return The crash report directory
	 */
	private function getCrashReportDirectory():String
	{
		final root = getExternalRoot();

		if (root == null)
		{
			return null;
		}

		var path = StringTools.replace(root.trim(), "\\", "/");

		while (path.endsWith("/"))
		{
			path = path.substr(0, path.length - 1);
		}

		return path + "/nativeCrashes";
	}

	/**
	 * Returns true for a dotted-quad IPv4 address (0.0.0.0 - 255.255.255.255).
	 * Hostnames and IPv6 literals are rejected on purpose: `--ip` names the
	 * console nxlink should talk to, and a typo there is much easier to spot
	 * here than as a failed transfer.
	 * 
	 * @param value The string to check
	 * 
	 * @return True if valid
	 */
	private static function isValidIPv4(value:String):Bool
	{
		final parts = value.split(".");

		if (parts.length != 4)
		{
			return false;
		}

		for (part in parts)
		{
			if (part.length == 0 || part.length > 3)
			{
				return false;
			}

			for (i in 0...part.length)
			{
				final code = part.charCodeAt(i);

				if (code < "0".code || code > "9".code)
				{
					return false;
				}
			}

			final octet = Std.parseInt(part);

			if (octet == null || octet < 0 || octet > 255)
			{
				return false;
			}
		}

		return true;
	}

	/**
	 * Returns the path to the lime-switch project root directory. This is
	 * where the build output is written.
	 * 
	 * @return The path
	 */
	/**
		Rebuilds this library's handler (`run.n`) from `tools/` with Haxe.

		Lime's own `rebuild tools` runs a `rebuild.hxml` shipped with the
		haxelib, but the Switch target is handled by this library, so
		`lime rebuild switch --tools` is the equivalent entry point. Only Haxe
		and the haxelibs are needed; devkitPro is not.
	 */
	private function rebuildTools():Void
	{
		final ownPath = getLimeSwitchPath();
		final toolsPath = Path.combine(ownPath, "tools");
		final hxml = Path.combine(toolsPath, "tools.hxml");
		final output = Path.combine(ownPath, "run.n");

		if (!FileSystem.exists(hxml))
		{
			Log.error('lime-switch: tools build file not found at $hxml');
			return;
		}

		if (!commandAvailable("haxe"))
		{
			Log.error('lime-switch: "haxe" is not in PATH');
			return;
		}

		Log.info("Rebuilding lime-switch tools (run.n)...");

		// Run from tools/ so the relative paths in tools.hxml resolve and
		// -neko ../run.n lands next to the library. The active Lime checkout
		// is added explicitly: tools.hxml is compiled from the library
		// directory, where `-lib lime` can resolve to a different (older)
		// haxelib than the one the project builds against.
		final args = [Path.withoutDirectory(hxml)];
		final limePath = Haxelib.getPath(new Haxelib("lime"));

		if (limePath != null && limePath != "")
		{
			args.push("-cp");
			args.push(Path.combine(limePath, "src"));
		}

		final exitCode = runCommandExitCode("haxe", args, toolsPath);

		if (exitCode != 0)
		{
			Log.error('lime-switch: haxe failed with exit code $exitCode');
			return;
		}

		Log.info('lime-switch: tools rebuilt at $output');
	}

	private function getLimeSwitchPath():String
	{
		return Haxelib.getPath(new Haxelib(HAXELIB_NAME));
	}

	/**
	 * Returns the path to the lime-switch library file.
	 * 
	 * @return The path
	 */
	private function getLimeLibraryPath():String
	{
		return Path.combine(getLimeSwitchPath(), NATIVE_OUTPUT_DIRECTORY + "/" + LIME_LIBRARY);
	}

	/**
	 * Checks, before any Haxe or native work, that lime-switch can actually
	 * build for the Switch. All problems are collected and reported in one
	 * go, because Log.error() exits.
	 * 
	 * `forBuild` adds the pieces only the final application needs (Haxe,
	 * make/sh and liblime.a); `update` and `rebuild` do not require them.
	 * 
	 * @param forBuild True if building for the Switch
	 * 
	 * @return True if everything is fine
	 */
	private function preflight(forBuild:Bool):Bool
	{
		final problems:Array<String> = [];
		final devkitPro = Sys.getEnv("DEVKITPRO");
		final executable = System.hostPlatform == HostPlatform.WINDOWS ? ".exe" : "";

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

			final bin = Path.combine(devkitPro, "devkitA64/bin");

			for (tool in ["aarch64-none-elf-g++", "aarch64-none-elf-as", "aarch64-none-elf-ar", "aarch64-none-elf-ranlib", "aarch64-none-elf-strip"])
			{
				requireFile(problems, Path.combine(bin, tool + executable), "devkitA64 toolchain");
			}
		}

		requireHaxelib(problems, "lime", "Lime");
		requireHaxelib(problems, "hxcpp", "libhxcpp");
		requireHaxelib(problems, HAXELIB_NAME, "lime-switch");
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

				if (getExternalRoot() == null)
				{
					requireFile(problems, Path.combine(tools, "bin2s" + executable), "devkitPro tools");
				}
			}

			final limeLib = getLimeLibraryPath();

			if (limeLib == null || !FileSystem.exists(limeLib))
			{
				problems.push('liblime.a not found at $limeLib (run "lime rebuild switch" first)');
			}

			if (isVulkanEnabled())
			{
				if (!VulkanRuntime.ensureStaged(getLimeSwitchPath()))
				{
					problems.push('Vulkan runtime not staged at ${VulkanRuntime.stagedLibPath(getLimeSwitchPath())}');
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
	 * Checks that the given file/directory exists.
	 * 
	 * @param problems The collection of problems
	 * @param path The path
	 * @param description The description
	*/
	private static function requireFile(problems:Array<String>, path:String, description:String):Void
	{
		if (!FileSystem.exists(path))
		{
			problems.push('$description not found at $path');
		}
	}

	/**
	 * Checks that the given directory exists.
	 * 
	 * @param problems The collection of problems
	 * @param path The path
	 * @param description The description
	 */
	private static function requireDirectory(problems:Array<String>, path:String, description:String):Void
	{
		if (!FileSystem.exists(path) || !FileSystem.isDirectory(path))
		{
			problems.push('$description not found at $path');
		}
	}

	/**
	 * Checks that the given haxelib is installed.
	 * 
	 * @param problems The collection of problems
	 * @param name The haxelib name
	 * @param description The description
	 */
	private static function requireHaxelib(problems:Array<String>, name:String, description:String):Void
	{
		final path = Haxelib.getPath(new Haxelib(name));

		if (path == null || path == "" || !FileSystem.exists(path))
		{
			problems.push('$description is not installed (haxelib install $name)');
		}
	}

	/**
	 * Checks that the given command is available.
	 * 
	 * @param problems The collection of problems
	 * @param name The command
	*/
	private static function requireCommand(problems:Array<String>, name:String):Void
	{
		if (commandAvailable(name))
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

	/**
	 * True when `name` resolves to an executable in PATH. `where` is part of
	 * "cmd.exe" on Windows; on Unix the check runs through "/bin/sh", so it also fails when
	 * sh itself is missing (the Makefile recipes need it).
	 * 
	 * @param name The command
	 */
	private static function commandAvailable(name:String):Bool
	{
		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			return Sys.command('cmd /c where ' + name + ' >nul 2>nul') == 0;
		}

		return Sys.command('command -v ' + name + ' >/dev/null 2>&1') == 0;
	}

	/**
	 * Copies HxNXRuntime's toolchain into the native project.
	 * 
	 * `${haxelib:hx-nx-runtime}` is normally resolved by executing
	 * `haxelib path` from the build directory. That fails outside the
	 * application's haxelib repository, so the path is resolved here and
	 * baked into the copied file.
	 * 
	 * @param projectPath The path to the native project
	 * 
	 * @return True when successful
	 */
	private function installToolchain(projectPath:String):Bool
	{
		var nxRuntime = Haxelib.getPath(new Haxelib("hx-nx-runtime"));
		var source = Path.combine(nxRuntime, "xml/nx-toolchain.xml");

		if (nxRuntime == null || nxRuntime == "" || !FileSystem.exists(source))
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
	 * 
	 * @param hxcppPath The path to hxcpp
	 * @param projectPath The path to the native project
	 * @param flags The hxcpp flags
	 * @param buildFile The build file
	 * 
	 * @return The exit code
	 */
	private function runHxcpp(hxcppPath:String, projectPath:String, flags:Array<String>, buildFile:String):Int
	{
		var hxcppBuild = Path.combine(hxcppPath, "hxcpp.n");

		if (!FileSystem.exists(hxcppBuild))
		{
			Log.error('lime-switch: hxcpp.n not found at $hxcppBuild');
			return 1;
		}

		var args = [hxcppBuild, buildFile].concat(flags);
		args.push(Path.tryFullPath(projectPath));

		return runCommandExitCode("neko", args, hxcppPath);
	}

	/**
	 * Removes a build artifact or symlink without following it.
	 * 
	 * @param path The path
	 */
	private function removePath(path:String):Void {
		if (System.hostPlatform == HostPlatform.WINDOWS) {
			var winPath = path.replace("/", "\\");

			// A trailing separator would escape the closing quote.
			while (winPath.length > 0 && winPath.charAt(winPath.length - 1) == "\\") {
				winPath = winPath.substr(0, winPath.length - 1);
			}

			// `rmdir` deletes a directory link without following it and
			// fails on a real directory or a file. The recursive delete
			// handles a real directory, `del` handles a file.
			//
			// FileSystem.exists() is not checked first: a symlink whose
			// target was moved is reported as missing, but it still has to
			// be removed or `mklink` will fail with "already exists".
			if (Sys.command('cmd /c rmdir "' + winPath + '" 2>nul') != 0
				&& Sys.command('cmd /c rmdir /S /Q "' + winPath + '" 2>nul') != 0) {
				Sys.command('cmd /c del /F /Q "' + winPath + '" 2>nul');
			}

			return;
		}

		// `rm -rf` exits with 0 when the path is already gone.
		if (runCommandExitCode("rm", ["-rf", path]) != 0) {
			Log.warn('lime-switch: could not remove $path');
		}
	}

	/**
	 * Runs a command and returns its real exit code.
	 *
	 * hxp's `System.runCommand()` throws on a non-zero exit, so the code is
	 * lost (and with `ignoreErrors` it swallows the failure and returns 0).
	 * `Sys.command()` returns it and quotes the arguments on both Windows and
	 * Unix; the working directory is handled here because `Sys.command()`
	 * does not change it.
	 * 
	 * @param command The command
	 * @param args The arguments
	 * @param workingDirectory The working directory
	 * 
	 * @return The exit code
	 */
	private static function runCommandExitCode(command:String, args:Array<String>, workingDirectory:String = ""):Int
	{
		final previousDirectory = Sys.getCwd();
		var exitCode = 1;

		try
		{
			if (workingDirectory != "")
			{
				Sys.setCwd(workingDirectory);
			}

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

	/**
	 * Whether `runCommandExitCode` returned a child stopped by a signal (for
	 * example Ctrl+C) instead of a real non-zero exit status. `Sys.command`
	 * runs through `system()`, which reports a signaled child as
	 * `signal << 8` on POSIX (SIGINT is 512); some shells report the same as
	 * `128 + signal` (SIGINT 130, SIGQUIT 131, SIGTERM 143). On Windows the
	 * equivalent is `STATUS_CONTROL_C_EXIT` (0xC000013A).
	 */
	private static function wasInterrupted(exitCode:Int):Bool
	{
		if (System.hostPlatform == HostPlatform.WINDOWS)
		{
			return exitCode == -1073741510;
		}

		if ((exitCode & 0xFF00) != 0)
		{
			return true;
		}

		return exitCode == 130 || exitCode == 131 || exitCode == 143;
	}

	/**
	 * Returns hxcpp flags for aarch64.
	 * 
	 * @return The hxcpp flags
	*/
	private function isVulkanEnabled():Bool
	{
		return project.haxedefs.exists("lime_vulkan")
			|| project.haxedefs.exists("lime-vulkan")
			|| project.defines.exists("lime_vulkan")
			|| project.defines.exists("lime-vulkan");
	}

	private function hxcppFlags():Array<String>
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
	 * 
	 * @param source The source
	 * @param target The target
	*/
	private function linkDirectory(source:String, target:String):Void {
		var exitCode = -1;

		if (System.hostPlatform == HostPlatform.WINDOWS) {
			final winSource = Path.tryFullPath(source).replace("/", "\\");
			final winTarget = Path.tryFullPath(target).replace("/", "\\");

			removePath(winTarget);

			exitCode = runCommandExitCode("cmd", ["/c", "mklink", "/D", winTarget, winSource]);
		} else {
			exitCode = runCommandExitCode("ln", ["-sfn", source, target]);
		}

		if (exitCode != 0) {
			if (System.hostPlatform == HostPlatform.WINDOWS) {
				Log.warn('lime-switch: mklink failed for $target (needs Administrator rights or Developer Mode); copying the folder instead');
			} else {
				Log.warn('lime-switch: ln failed for $target; copying the folder instead');
			}

			System.recursiveCopy(source, target);
		}
	}
}