package switchlib.download;

#if openfl
import sys.FileSystem;
import sys.io.File;
import sys.thread.Thread;

/**
	Checks, downloads and extracts the assets archive.

	Two independent workers live here:

	- `runCheck` fetches the small signature table and compares the SHA-256 of
		the running application version with the one inside `APP_CONTENT`. If
		they match, or the user already skipped that update, nothing happens
		and the app starts. Otherwise it leaves a `Prompt` phase so the screen
		can ask the user before touching anything.
	- `runDownload` downloads the archive, extracts it to `<APP_CONTENT>.tmp`
		and merges it into `APP_CONTENT`, overwriting only the files the ZIP
		contains. user mods and extra files inside `APP_CONTENT` survive.

	The signature table lets one file describe every released version, so an
	old NRO can still find the assets that belong to it even after a newer
	release exists:

	```
	# app version   assets id     sha256 of the archive
	1.2.0           2026-11-26    75dfb5bfad817f104c7087d72227ca664035e4bbe4d16c7e08fd6018c84e88bc
	1.3.0           2026-12-04    <sha256>
	```

	The "assets id" is what the copy inside `APP_CONTENT` carries, and the
	SHA-256 is only used to verify the download. They cannot be the same
	value: a file inside the ZIP cannot contain the hash of that ZIP, because
	adding it would change the hash.
**/
private typedef SignatureEntry = {
	var version:String;
	var id:String;
	var sha256:String;
}

@:access(lime.app.Application)
@:keep
@:noCompletion
final class SwitchAssetsDownload
{
	private var state:SwitchDownloadState;
	private var finalDirectory:String;
	private var temporaryDirectory:String;
	private var temporaryZip:String;
	private var temporarySignature:String;
	private var skipFile:String;
	private var checkSignature:Bool;

	private static inline final SIGNATURE_TIMEOUT = 4.0;

	// The first TLS connection of the process is also the one that loads the
	// root store. If that load fails, the chain is not cached, so a fresh
	// socket makes Haxe try again; one retry turns a transient failure into a
	// normal boot instead of "keeping the installed assets".
	private static inline final SIGNATURE_ATTEMPTS = 2;

	public function new(state:SwitchDownloadState, contentRoot:String, checkSignature:Bool)
	{
		this.state = state;
		this.checkSignature = checkSignature;

		finalDirectory = trimTrailingSlash(contentRoot);
		temporaryDirectory = finalDirectory + ".tmp";
		temporaryZip = finalDirectory + ".zip.tmp";
		temporarySignature = finalDirectory + "." + SwitchDownloadConfig.signatureFile + ".tmp";
		skipFile = finalDirectory + ".skip";
	}

	/**
		Starts the check (when signature updates are configured) or goes
		straight to the download.
	**/
	public function start():Void
	{
		state.reset();
		final generation = ++state.generation;

		if (checkSignature)
		{
			Thread.create(function()
			{
				runCheck(generation);
			});
		}
		else
		{
			Thread.create(function()
			{
				runDownload(generation, null);
			});
		}
	}

	/**
		Starts the download after the user confirmed the prompt. Called from
		the main thread.
	**/
	public function startDownload(expectedSha256:String):Void
	{
		state.phase = Connecting;
		state.showScreen = true;

		final generation = ++state.generation;

		Thread.create(function()
		{
			runDownload(generation, expectedSha256);
		});
	}

	/**
		Records the user's choice to skip this update, so the same prompt
		does not appear again on every boot. Called from the main thread.
	**/
	public function markSkipped():Void
	{
		if (state.pendingKey != null)
		{
			try
			{
				File.saveContent(skipFile, state.pendingKey);
			}
			catch (e:Dynamic) {}
		}

		state.phase = Done;
	}

	private function runCheck(generation:Int):Void
	{
		try
		{
			state.phase = Checking;
			log('Checking "${SwitchDownloadConfig.signatureUrl}"');

			// Without a signature URL the check is purely local: the signature
			// baked into the NRO is compared with the copy inside APP_CONTENT.
			if (!SwitchDownloadConfig.hasSignature())
			{
				final expected = SwitchDownloadConfig.hasSha256() ? StringTools.trim(SwitchDownloadConfig.sha256).toLowerCase() : null;
				final installed = readLocalId();

				if (expected == null || installed == null || installed.toLowerCase() == expected)
				{
					log("Assets match the signature baked into the app");
					state.phase = Done;
					return;
				}

				if (isSkipped(expected))
				{
					log('Update to $expected was skipped before');
					state.phase = Done;
					return;
				}

				log('Installed assets ($installed) do not match the app signature ($expected)');

				state.pendingKey = expected;
				state.pendingSha256 = null;
				state.promptVersion = appVersion();
				state.showScreen = true;
				state.phase = Prompt;
				return;
			}

			final remoteTable = fetchSignatureTable();

			if (generation != state.generation)
				return;

			if (remoteTable == null)
			{
				if (FileSystem.exists(finalDirectory))
				{
					// Offline, a broken server... Starting the installed assets
					// is much better than a blind multi-megabyte download.
					log("Signature check failed, keeping the installed assets");
					state.phase = Done;
				}
				else
				{
					runDownload(generation, null);
				}

				return;
			}

			final remote = findVersionEntry(parseSignatureTable(remoteTable));

			if (remote == null)
			{
				log("The signature table has no entry for this application version");

				if (FileSystem.exists(finalDirectory))
				{
					state.phase = Done;
				}
				else
				{
					runDownload(generation, null);
				}

				return;
			}

			final localId = readLocalId();

			if (localId != null && localId == remote.id)
			{
				log('Assets for version ${remote.version} are up to date ($localId)');
				state.phase = Done;
				return;
			}

			final skipKey = (remote.sha256 != null) ? remote.sha256 : remote.id;

			if (isSkipped(skipKey))
			{
				log('Update to $skipKey was skipped before');
				state.phase = Done;
				return;
			}

			log('Update available for version ${remote.version} (local=$localId remote=${remote.id})');

			state.pendingSha256 = remote.sha256;
			state.pendingKey = skipKey;
			state.promptVersion = remote.version;
			state.showScreen = true;
			state.phase = Prompt;
		}
		catch (e:Dynamic)
		{
			if (generation != state.generation)
				return;

			log('Check failed: ' + Std.string(e));
			state.error = describeError(e);
			state.phase = Failed;
		}
	}

	private function runDownload(generation:Int, expectedSha256:String):Void
	{
		try
		{
			state.showScreen = true;
			state.phase = Connecting;
			log('Connecting to "${SwitchDownloadConfig.url}"');

			final startedAt = haxe.Timer.stamp();
			var lastLog = -1.0;

			SwitchHttpDownload.download(SwitchDownloadConfig.url, temporaryZip, function(downloaded, total)
			{
				if (generation != state.generation)
					return;

				state.phase = Downloading;
				state.downloaded = downloaded;
				state.total = total;

				if (downloaded - lastLog >= 10 * 1024 * 1024)
				{
					lastLog = downloaded;
					log('Downloaded $downloaded / $total bytes');
				}
			}, expectedSha256);

			if (generation != state.generation)
				return;

			log('Download finished in ' + Std.int(haxe.Timer.stamp() - startedAt) + " s");

			state.phase = Extracting;

			final extractStart = haxe.Timer.stamp();
			lastLog = -1.0;

			SwitchZipExtractor.extract(temporaryZip, temporaryDirectory, function(extractedBytes, extractedFiles, totalBytes, totalFiles)
			{
				if (generation != state.generation)
					return;

				state.extractedBytes = extractedBytes;
				state.extractedFiles = extractedFiles;
				state.totalBytes = totalBytes;
				state.totalFiles = totalFiles;

				if (extractedBytes - lastLog >= 10 * 1024 * 1024)
				{
					lastLog = extractedBytes;
					log('Extracted $extractedFiles / $totalFiles files, $extractedBytes / $totalBytes bytes');
				}
			});

			if (generation != state.generation)
				return;

			log('Extraction finished in ' + Std.int(haxe.Timer.stamp() - extractStart) + " s");

			try
			{
				FileSystem.deleteFile(temporaryZip);
			}
			catch (e:Dynamic) {}

			if (FileSystem.exists(finalDirectory))
			{
				// Only the files shipped in the archive are replaced; anything
				// the user added (e.g. mods) stays in place.
				log("Merging into the existing content folder");
				SwitchZipExtractor.mergeInto(temporaryDirectory, finalDirectory);
				SwitchZipExtractor.deleteDirectory(temporaryDirectory);
			}
			else
			{
				FileSystem.rename(temporaryDirectory, finalDirectory);
			}

			if (generation != state.generation)
				return;

			clearSkip();

			log('"$finalDirectory" is ready');
			state.installed = true;
			state.phase = Done;
		}
		catch (e:Dynamic)
		{
			if (generation != state.generation)
				return;

			log('Failed: ' + Std.string(e));
			state.error = describeError(e);
			state.phase = Failed;
			cleanup();
		}
	}

	/**
		Downloads the small signature table. Returns null on any failure
		(offline, 404, timeout...); the caller then decides what to do.
	**/
	private function fetchSignatureTable():String
	{
		for (attempt in 1...SIGNATURE_ATTEMPTS + 1)
		{
			try
			{
				SwitchHttpDownload.download(SwitchDownloadConfig.signatureUrl, temporarySignature, null, null, SIGNATURE_TIMEOUT);

				final text = StringTools.trim(File.getContent(temporarySignature));
				deleteSignatureFile();

				return (text.length > 0) ? text : null;
			}
			catch (e:Dynamic)
			{
				log('Signature fetch failed (attempt $attempt/$SIGNATURE_ATTEMPTS): ' + Std.string(e));
				deleteSignatureFile();
			}
		}

		return null;
	}

	/**
		Parses `version id [sha256]` lines, ignoring blank lines and `#`
		comments.
	**/
	private static function parseSignatureTable(text:String):Map<String, SignatureEntry>
	{
		final table = new Map<String, SignatureEntry>();

		for (line in text.split("\n"))
		{
			var trimmed = StringTools.trim(line);

			if (trimmed == "" || StringTools.startsWith(trimmed, "#"))
				continue;

			final fields = new Array<String>();

			for (field in trimmed.split("\t").join(" ").split(" "))
			{
				if (field != "")
					fields.push(field);
			}

			if (fields.length < 2)
				continue;

			final sha256 = (fields.length > 2 && looksLikeSha256(fields[2])) ? fields[2].toLowerCase() : null;

			table.set(fields[0], {version: fields[0], id: fields[1], sha256: sha256});
		}

		return table;
	}

	/**
		Picks the entry for the running application version. When the app has
		no version metadata and the table has a single entry, that one is
		used.
	**/
	private static function findVersionEntry(table:Map<String, SignatureEntry>):SignatureEntry
	{
		final version = appVersion();

		if (version != "" && table.exists(version))
			return table.get(version);

		if (version == "" && table.keys().hasNext())
		{
			final only = [for (key in table.keys()) key][0];
			return table.get(only);
		}

		return null;
	}

	private static function appVersion():String
	{
		final app = lime.app.Application.current;

		if (app != null && app.meta != null && app.meta.exists("version"))
		{
			final value = app.meta.get("version");

			if (value != null && StringTools.trim(value) != "")
				return StringTools.trim(value);
		}

		return "";
	}

	/**
		Assets id stored in `<APP_CONTENT>/<signature file>`. That file ships
		inside the archive, so it always describes the installed assets.
	**/
	private function readLocalId():String
	{
		final path = finalDirectory + "/" + SwitchDownloadConfig.signatureFile;

		try
		{
			if (!FileSystem.exists(path))
				return null;

			final text = StringTools.trim(File.getContent(path));
			return (text.length > 0) ? text : null;
		}
		catch (e:Dynamic)
		{
			return null;
		}
	}

	private function isSkipped(hash:String):Bool
	{
		if (!SwitchDownloadConfig.optionalUpdate)
			return false;

		try
		{
			return FileSystem.exists(skipFile) && StringTools.trim(File.getContent(skipFile)) == hash;
		}
		catch (e:Dynamic)
		{
			return false;
		}
	}

	private function clearSkip():Void
	{
		try
		{
			if (FileSystem.exists(skipFile))
				FileSystem.deleteFile(skipFile);
		}
		catch (e:Dynamic) {}
	}

	private function deleteSignatureFile():Void
	{
		try
		{
			if (FileSystem.exists(temporarySignature))
				FileSystem.deleteFile(temporarySignature);
		}
		catch (e:Dynamic) {}
	}

	private static function looksLikeSha256(text:String):Bool
	{
		if (text == null || text.length != 64)
			return false;

		for (i in 0...text.length)
		{
			final code = text.charCodeAt(i);

			final isDigit = code >= 48 && code <= 57;
			final isLower = code >= 97 && code <= 102;
			final isUpper = code >= 65 && code <= 70;

			if (!isDigit && !isLower && !isUpper)
				return false;
		}

		return true;
	}

	/**
		Turns the raw exception into something a user can act on. The
		underlying messages ("EOF", "HTTP 404", "CRC mismatch", ...) are
		accurate but unreadable, so common cases get a sentence and the rest
		keep the original text.
	**/
	private static function describeError(e:Dynamic):String
	{
		final text = Std.string(e);
		final lower = text.toLowerCase();

		if (Std.isOfType(e, haxe.io.Eof) || lower == "eof")
			return "The connection closed unexpectedly.\nCheck your connection and try again.";

		if (lower.indexOf("connection refused") >= 0)
			return "Could not connect to the server.\nCheck your connection and try again.";

		if (lower.indexOf("unknown host") >= 0 || lower.indexOf("host not found") >= 0 || lower.indexOf("nodename") >= 0)
			return "The server could not be found.\nCheck your connection and try again.";

		if (lower.indexOf("timed out") >= 0 || lower.indexOf("timeout") >= 0)
			return "The connection timed out.\nCheck your connection and try again.";

		if (lower.indexOf("http 404") >= 0)
			return "The file does not exist on the server (404).";

		if (lower.indexOf("http ") >= 0)
			return "The server returned an error.\n(" + text + ")";

		if (lower.indexOf("sha-256") >= 0 || lower.indexOf("crc mismatch") >= 0 || lower.indexOf("size mismatch") >= 0)
			return "The downloaded file is damaged or incomplete.\nTry again.";

		if (lower.indexOf("central directory") >= 0 || lower.indexOf("not a valid zip") >= 0)
			return "The server did not return a valid ZIP file.";

		if (lower.indexOf("no space") >= 0 || lower.indexOf("enospc") >= 0)
			return "There is not enough space on the SD card.\nFree some space and try again.";

		if (lower.indexOf("permission") >= 0 || lower.indexOf("eacces") >= 0)
			return "Could not write to the SD card.";

		if (lower.indexOf("unsupported zip compression") >= 0)
			return "The ZIP uses an unsupported compression method.";

		return "Error: " + text;
	}

	private function cleanup():Void
	{
		try
		{
			if (FileSystem.exists(temporaryZip))
				FileSystem.deleteFile(temporaryZip);
		}
		catch (e:Dynamic) {}

		try
		{
			if (FileSystem.exists(temporaryDirectory))
				SwitchZipExtractor.deleteDirectory(temporaryDirectory);
		}
		catch (e:Dynamic) {}

		deleteSignatureFile();
	}

	/**
		True when the project can check whether `APP_CONTENT` is outdated.
	**/
	public static function canCheckUpdates():Bool
	{
		return SwitchDownloadConfig.hasUrl() && (SwitchDownloadConfig.hasSignature() || SwitchDownloadConfig.hasSha256());
	}

	/**
		Replaces the application preloader and shows the download screen.

		Called from `SwitchRootsLibrary.verifyContentRoot()` when `APP_CONTENT`
		is missing, or when it exists and the signature check has to run.
		Returns false when the download cannot be installed (no URL, no
		window, ...), so the caller can fall back to the old path.
	**/
	public static function install(contentRoot:String, checkSignature:Bool = false):Bool
	{
		if (!SwitchDownloadConfig.hasUrl())
			return false;

		if (checkSignature && !canCheckUpdates())
			return false;

		final app = lime.app.Application.current;

		if (app == null || app.window == null)
			return false;

		final stage = app.window.stage;

		if (stage == null)
			return false;

		final state = new SwitchDownloadState();
		final screen = new SwitchDownloadScreen(state);

		final preloader = new SwitchDeferredPreloader(app, screen, state, contentRoot, checkSignature);
		preloader.onProgress.add(app.onPreloadProgress);
		preloader.onComplete.add(app.onPreloadComplete);

		app.__preloader = preloader;
		return true;
	}

	private static function trimTrailingSlash(path:String):String
	{
		var result = path;

		while (result.length > 1 && StringTools.endsWith(result, "/"))
			result = result.substr(0, result.length - 1);

		return result;
	}

	private static function log(message:String):Void
	{
		#if (switch && cpp)
		Sys.println("[lime-switch/downloadScreen] " + message);
		#end
	}
}
#end
