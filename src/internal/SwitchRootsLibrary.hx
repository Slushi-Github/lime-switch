package internal;

import sys.FileSystem;
import lime.switchlib.CrashHandler;
import internal.macros.SwitchRootsMacro;

#if (openfl && LIME_SWITCH_DOWNLOAD_ASSETS_URL)
import internal.download.SwitchAssetsDownload;
#end

/**
	Sets the Lime asset root on Switch.

	By default assets are packed into RomFS, which libnx mounts at `romfs:/`,
	so the process working directory is moved there at the end of
	`lime.app.Application.new()` (injected by ApplicationMacro).

	When `-D LIME_SWITCH_ROOT_PATH=...` is used, that path is the SD folder
	that holds the app. Assets are read from `<root>/APP_CONTENT/` and writable
	data goes to `<root>/LimeSwitchData/<company>/<app>/`, so both stay
	separated and RomFS is not embedded in that mode.

	The `APP_CONTENT` check also runs on the first window: a missing folder is
	reported with `window.alert` in application mode, or thrown into the
	HxNXRuntime crash handler in applet mode, where no window can be shown.
 */
@:keep
@:noCompletion
@:cppFileCode('extern "C" bool nxAppletModeDetected(void);')
final class SwitchRootsLibrary
{
	private static inline final LOG_PREFIX = "[lime-switch/appRoots] ";
	private static inline final CONTENT_DIRECTORY = "APP_CONTENT";

	@:keep
	public static function init():Void
	{
		#if switch
		CrashHandler.install();

		var customRoot = SwitchRootsMacro.getCustomRoot();
		var base:String;

		if (customRoot != null && customRoot != "")
		{
			log('init(): Called with custom root "$customRoot"');

			base = ensureTrailingSlash(customRoot);
			contentRoot = base + CONTENT_DIRECTORY + "/";
			applyRoot(contentRoot, base);
		}
		else
		{
			log('init(): Called without custom root, using "romfs:/"');
			base = getFallbackStorageDirectory();
			contentRoot = "romfs:/";
			applyRoot(contentRoot, base);
		}

		scheduleWindowChecks(base);
		#end
	}

	/**
		Writable root used when no `LIME_SWITCH_ROOT_PATH` is set. The `.nro`
		itself lives on the SD card, so its own folder is writable; there is no
		need to assume `sdmc:/switch/<app>`. `init()` runs before the chdir to
		RomFS, so `Sys.getCwd()` is still the real program folder if the runtime
		cannot report `programPath()`.

		The directory is not created here: the first writer (saves, logs...)
		creates it on demand.
	 */
	private static function getFallbackStorageDirectory():String
	{
		final program = Sys.programPath();

		if (program != null && program.length > 0)
		{
			final directory = haxe.io.Path.directory(program);

			if (directory != null && directory.length > 0)
				return ensureTrailingSlash(directory);
		}

		final cwd = Sys.getCwd();

		if (cwd != null && cwd.length > 0 && !StringTools.startsWith(cwd, "romfs:"))
			return ensureTrailingSlash(cwd);

		// Last resort. Writers create their own subfolders under the SD root.
		return "sdmc:/";
	}

	private static var writableRoot:String = null;
	private static var contentRoot:String = null;
	private static var windowChecksAdded:Bool = false;

	/**
		Initial guess for `applicationStorageDirectory`, used until the real
		company/app metadata is available: `<root>/LimeSwitchData/<nro>/`.
		`Application.meta` is still empty when `init()` runs, so this is the
		best deterministic value at that point.
	 */
	private static function getProvisionalStorageDirectory(base:String):String
	{
		return ensureTrailingSlash(base) + "LimeSwitchData/" + getAppName() + "/";
	}

	/**
		`Application.meta` is filled after `Application.new()` (where `init()`
		runs), so wait for the first window to move the storage folder to
		`<root>/LimeSwitchData/<company>/<app>/` and to check that
		`<root>/APP_CONTENT/` exists. Both have to happen before the app binds
		its saves and before the preloader reads assets, which is exactly when
		`onCreateWindow` fires.
	 */
	private static function scheduleWindowChecks(base:String):Void
	{
		writableRoot = base;

		if (windowChecksAdded)
			return;

		final app = lime.app.Application.current;

		if (app == null)
			return;

		windowChecksAdded = true;
		app.onCreateWindow.add(function(_) {
			try
			{
				refreshStorageDirectory();
				verifyContentRoot();
			}
			catch (e:Dynamic)
			{
				CrashHandler.report(Std.string(e));
			}
		});
	}

	/**
		The folder the app reads its assets from has to exist on the SD card.
		When `LIME_SWITCH_DOWNLOAD_ASSETS_URL`, a missing folder is 
		downloaded and extracted instead of failing: the download screen 
		replaces the preloader and the program starts normally 
		once `APP_CONTENT` is in place.

		Otherwise, in application mode `window.alert` shows the error through
		the native message box; in applet mode there is no window, so the
		error is thrown and the crash handler saves the report and shows it
		instead.
	 */
	private static function verifyContentRoot():Void
	{
		if (contentRoot == null || contentRoot == "romfs:/")
			return;

		if (FileSystem.exists(contentRoot))
		{
			#if (openfl && LIME_SWITCH_DOWNLOAD_ASSETS_URL)
			// The assets are installed. When a signature URL is configured, the
			// preloader checks whether they match the running app version and
			// only then asks the user about installing a newer set.
			if (!isAppletMode() && SwitchAssetsDownload.canCheckUpdates())
			{
				if (SwitchAssetsDownload.install(contentRoot, true))
					log('"$contentRoot" exists, checking for asset updates');
				else
					log('"$contentRoot" exists, update check could not start');
			}
			#end

			return;
		}

		var rootMissing = writableRoot != null && !FileSystem.exists(writableRoot);

		#if (openfl && LIME_SWITCH_DOWNLOAD_ASSETS_URL)
		if (!rootMissing && !isAppletMode())
		{
			if (SwitchAssetsDownload.install(contentRoot))
			{
				log('"$contentRoot" is missing, download screen started');
				return;
			}

			log('"$contentRoot" is missing and the download could not start');
		}
		#end

		var message:String;

		if (rootMissing)
			message = '"$writableRoot" was not found.';
		else
			message = '"$contentRoot" was not found. Copy the staged assets into it.';

		log(message);

		var app = lime.app.Application.current;
		var window = (app != null) ? app.window : null;

		if (isAppletMode() || window == null)
		{
			// No usable window alert here: hand the error to HxNXRuntime.
			throw message;
		}

		window.alert(message, "lime-switch");
		lime.system.System.exit(1);
	}

	private static function isAppletMode():Bool
	{
		#if (switch && cpp)
		return untyped __cpp__("nxAppletModeDetected()");
		#else
		return false;
		#end
	}

	private static function refreshStorageDirectory():Void
	{
		if (writableRoot == null)
			return;

		var app = lime.app.Application.current;
		var company = "LimeSwitch";
		var file = getAppName();

		if (app != null && app.meta != null)
		{
			if (app.meta.exists("company") && app.meta.get("company") != null && app.meta.get("company") != "")
				company = app.meta.get("company");

			if (app.meta.exists("file") && app.meta.get("file") != null && app.meta.get("file") != "")
				file = app.meta.get("file");
		}

		var path = ensureTrailingSlash(writableRoot) + "LimeSwitchData/" + sanitize(company) + "/" + sanitize(file) + "/";
		setApplicationStorageDirectory(path);
	}

	/**
		Folder name of the running `.nro`, sanitized for filesystem use.
	 */
	private static function getAppName():String
	{
		var program = Sys.programPath();

		if (program != null && program.length > 0)
		{
			var name = haxe.io.Path.withoutExtension(haxe.io.Path.withoutDirectory(program));

			if (name != null && name.length > 0)
				return sanitize(name);
		}

		return "app";
	}

	private static function sanitize(name:String):String
	{
		var result = new StringBuf();

		for (i in 0...name.length)
		{
			var c = name.charAt(i);

			if (~/^[A-Za-z0-9._-]$/.match(c))
				result.add(c);
			else
				result.add("_");
		}

		return result.toString();
	}

	private static function ensureTrailingSlash(path:String):String
	{
		if (path.length > 0 && !StringTools.endsWith(path, "/"))
			path += "/";

		return path;
	}

	/**
		Applies `path` as the process working directory and as the Lime asset
		root, and `base` as the writable data root, then logs what actually
		happened.
	 */
	private static function applyRoot(path:String, base:String):Void
	{
		final before = Sys.getCwd();
		Sys.setCwd(path);
		final after = Sys.getCwd();

		setApplicationDirectory(path);
		setApplicationStorageDirectory(getProvisionalStorageDirectory(base));

		final changed = (before != after) ? " (changed)" : "";
		log('CWD -> "$before" -> "$after"' + changed);
		log('applicationDirectory -> "${lime.system.System.applicationDirectory}"');
		log('applicationStorageDirectory -> "${lime.system.System.applicationStorageDirectory}"');
	}

	/**
		Override the cached value
		(the getter only queries the backend while it is null) so the manifest
		and every asset resolve from the mounted root.
	 */
	@:access(lime.system.System)
	private static function setApplicationDirectory(path:String):Void
	{
		#if (switch && lime)
		lime.system.System.__applicationDirectory = path;
		#end
	}

	/**
		Points Lime's writable data directory at `path` (a per-app folder inside
		the writable root). With `LIME_SWITCH_ROOT_PATH` that root is the app
		folder on the SD card, so saves or another thing, never touch the
		read-only RomFS mount. Without it, `getFallbackStorageDirectory()` uses
		the folder that contains the `.nro`. The getter caches the value, so
		assigning the field directly also works if something read it before
		`init()` ran.
	 */
	@:access(lime.system.System)
	private static function setApplicationStorageDirectory(path:String):Void
	{
		#if (switch && lime)
		lime.system.System.__applicationStorageDirectory = path;
		#end
	}

	private static function log(message:String):Void
	{
		#if (switch && cpp)
		Sys.println(LOG_PREFIX + message);
		#end
	}
}
