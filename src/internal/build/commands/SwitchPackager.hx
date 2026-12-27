package internal.build.commands;

import haxe.io.Bytes;
import sys.io.File;
import sys.FileSystem;
import DateTools;
import hxp.HostPlatform;
import hxp.Log;
import hxp.Path;
import hxp.System;
import internal.download.SwitchSha256;
import internal.build.support.SwitchContext;
import internal.build.support.SwitchProcess;

using StringTools;

/**
	Exports the NRO and staged assets to deploy packages, including the
	signature table used by the optional asset download screen.
**/
@:noCompletion
final class SwitchPackager
{
	/**
	 * Exports the project to a ZIP package.
	**/
	public static function deploy(ctx:SwitchContext, additionalArguments:Array<String>):Void
	{
		final project = ctx.project;

		// `haxelib run lime deploy switch -args --assets-only` regenerates just the
		// asset archive and its signature table, without needing an NRO.
		final assetsOnly = (additionalArguments != null && additionalArguments.indexOf("--assets-only") != -1)
			|| project.targetFlags.exists("assets-only");

		Log.info("lime-switch: assetsOnly = " + assetsOnly);

		if (assetsOnly)
		{
			if (!ctx.hasStagedAssets())
			{
				Log.error('lime-switch: --assets-only requires staged assets (build with LIME_SWITCH_ROOT_PATH first)');
				return;
			}

			packageAssets(ctx);
			return;
		}

		final nroPath = Path.combine(ctx.applicationDirectory, project.app.file + ".nro");

		if (!FileSystem.exists(nroPath))
		{
			Log.error('lime-switch: NRO not found at $nroPath (run "lime build switch" first)');
			return;
		}

		// hxp writes the archive itself on Windows; everywhere else it calls
		// `zip`. Check before staging the assets, not after copying them.
		if (System.hostPlatform != HostPlatform.WINDOWS && !SwitchProcess.commandAvailable("zip"))
		{
			Log.error('lime-switch: The "zip" program is required to create the deploy package (install it with your package manager)');
		}

		final deployDirectory = Path.combine(ctx.targetDirectory, SwitchContext.DEPLOY_DIRECTORY);
		final stagingDirectory = Path.combine(ctx.targetDirectory, "deploy");

		System.mkdir(deployDirectory);

		if (FileSystem.exists(stagingDirectory))
		{
			System.removeDirectory(stagingDirectory);
		}

		System.mkdir(stagingDirectory);
		System.copyFile(nroPath, Path.combine(stagingDirectory, project.app.file + ".nro"));

		// Assets only need to travel in the package when they are not embedded
		// in the NRO, which is exactly the LIME_SWITCH_ROOT_PATH case.
		final sdLayout = ctx.hasStagedAssets() ? getSdAssetsLayout(ctx) : null;

		if (sdLayout != null)
		{
			System.recursiveCopy(Path.combine(ctx.switchAssetsDirectory, "romfs"), Path.combine(stagingDirectory, SwitchContext.COPY_CONTENT_DIRECTORY + "/" + sdLayout.relative));
		}

		File.saveContent(Path.combine(stagingDirectory, SwitchContext.INSTRUCTIONS_FILE), buildInstructions(ctx, sdLayout));

		final zipPath = Path.combine(deployDirectory, buildDeployFileName(ctx));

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
	private static function packageAssets(ctx:SwitchContext):Void
	{
		final project = ctx.project;

		if (!ctx.hasStagedAssets())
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

		final romfsDirectory = Path.combine(ctx.switchAssetsDirectory, "romfs");
		final signatureFile = getAssetsSignatureFile(ctx);
		final version = ctx.getAssetsVersion();
		final assetsId = computeAssetsId(romfsDirectory, signatureFile);

		File.saveContent(Path.combine(romfsDirectory, signatureFile), assetsId + "\n");

		final deployDirectory = Path.combine(ctx.targetDirectory, SwitchContext.DEPLOY_DIRECTORY);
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

	private static function getAssetsSignatureFile(ctx:SwitchContext):String
	{
		final value = ctx.getDefine("LIME_SWITCH_DOWNLOAD_ASSETS_SIGNATURE_FILE");

		return (value != null && StringTools.trim(value) != "") ? StringTools.trim(value) : "assets.sha256";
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
			if (SwitchProcess.commandAvailable(command))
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

	/**
	 * Where the staged assets go inside the package, and the path the NRO
	 * reads them from on the console.
	 *
	 * `LIME_SWITCH_ROOT_PATH` is normally `sdmc:/switch/<App>`, so the folder
	 * inside `COPY_CONTENT_TO_SD` mirrors that path relative to the SD root
	 * and the whole thing can be copied to the card in one go. Assets live in
	 * the `APP_CONTENT` subfolder, next to `LimeSwitchData`.
	**/
	private static function getSdAssetsLayout(ctx:SwitchContext):{relative:String, target:String}
	{
		final root = ctx.getExternalRoot();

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
		return {relative: "switch/" + ctx.project.app.file + "/APP_CONTENT", target: configured + "/APP_CONTENT"};
	}

	/**
	 * `<app>_<version>_<date>_<time>.zip`, with anything that is not safe in
	 * a file name replaced by underscores.
	**/
	private static function buildDeployFileName(ctx:SwitchContext):String
	{
		final project = ctx.project;
		final appName = sanitizeFileName(project.app.file);
		final version = sanitizeFileName(project.meta.version);
		final timestamp = DateTools.format(Date.now(), "%Y-%m-%d_%H-%M-%S");

		return (version == "" ? appName : appName + "_" + version) + "_" + timestamp + ".zip";
	}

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
	**/
	private static function buildInstructions(ctx:SwitchContext, sdLayout:{relative:String, target:String}):String
	{
		final project = ctx.project;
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
			lines.push("  " + SwitchContext.COPY_CONTENT_DIRECTORY + "/  (files that must be copied to the SD card)");
		}

		lines.push("");
		lines.push("How to install:");
		lines.push("");
		lines.push("  1. Copy " + appName + ".nro to the switch folder on your SD card,");
		lines.push("     so it ends up at sdmc:/switch/" + appName + ".nro");

		if (sdLayout != null)
		{
			lines.push("");
			lines.push("  2. Copy the contents of " + SwitchContext.COPY_CONTENT_DIRECTORY + "/ to the root of");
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

		final crashDirectory = getCrashReportDirectory(ctx);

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
	**/
	private static function getCrashReportDirectory(ctx:SwitchContext):String
	{
		final root = ctx.getExternalRoot();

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
}
