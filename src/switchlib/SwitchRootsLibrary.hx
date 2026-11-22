package switchlib;

import sys.FileSystem;
import switchlib.macros.SwitchRootsMacro;

/**
	Sets the Lime asset root on Switch.

	By default assets are packed into RomFS, which libnx mounts at `romfs:/`,
	so the process working directory is moved there at the end of
	`lime.app.Application.new()` (injected by ApplicationMacro).

	When `-D LIME_SWITCH_ROOT_PATH=...` is used, that path becomes the root and the
	assets are staged in `bin/SWITCH_ASSETS/romfs` so they can be copied to the
	SD card manually. RomFS is not embedded in that mode.
 */
@:keep
class SwitchRootsLibrary
{
	@:keep
	public static function init():Void
	{
		#if switch
		CrashHandler.install();

		var customRoot = SwitchRootsMacro.getCustomRoot();

		if (customRoot != null && customRoot != "")
		{
			if (!FileSystem.exists(customRoot))
			{
				alert('lime-switch: LIME_SWITCH_ROOT_PATH "$customRoot" was not found.');
				lime.system.System.exit(1);
			}

			if (!StringTools.endsWith(customRoot, "/"))
			{
				customRoot += "/";
			}

			Sys.setCwd(customRoot);
			setApplicationDirectory(customRoot);
			return;
		}

		Sys.setCwd("romfs:/");
		setApplicationDirectory("romfs:/");
		#end
	}

	/**
		Lime's generated `ManifestResources.init()` uses
		`lime.system.System.applicationDirectory` as the asset root whenever the
		target is a console or `sys`. On Switch that getter goes through
		SDL_GetBasePath(), which points at the NRO location, not at RomFS, so
		the assets are looked for outside the NRO. Override the cached value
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

	private static function alert(message:String):Void
	{
		#if (switch && cpp)
		// Because the Lime's normal way (`lime.app.Application.alert()`) maybe
		// isn't available yet, we use `lime_window_alert` from Prime.
		var show = new cpp.Callable<cpp.Object->String->String->cpp.Void>(cpp.Prime._loadPrime("lime", "lime_window_alert", "ossv", false));
		show(null, message, "lime-switch");
		#else
		trace(message);

		#end
	}
}
