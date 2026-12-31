package internal;

import lime.system.CFFI;

/**
	Switch console information for `lime.system.System`.

	The values come from libnx's `set:sys` service through small CFFI
	primitives in `NXExternalInterface.cpp`. `SystemInfoMacro` calls these from
	the patched `lime.system.System` getters, which Lime leaves without a
	Switch branch.
**/
@:noCompletion
final class SwitchSystemInfo
{
	public static function platformName():String
	{
		#if switch
		return call("lime_switch_system_get_platform_name", "Nintendo Switch");
		#else
		return "Nintendo Switch";
		#end
	}

	public static function platformVersion():String
	{
		#if switch
		return call("lime_switch_system_get_platform_version", "Unknown");
		#else
		return "Unknown";
		#end
	}

	public static function deviceModel():String
	{
		#if switch
		return call("lime_switch_system_get_device_model", "Unknown");
		#else
		return "Unknown";
		#end
	}

	public static function deviceVendor():String
	{
		#if switch
		return call("lime_switch_system_get_device_vendor", "Nintendo");
		#else
		return "Nintendo";
		#end
	}

	#if switch
	private static function call(name:String, fallback:String):String
	{
		var value:Dynamic = CFFI.load("lime", name, 0)();

		if (value == null)
		{
			return fallback;
		}

		return Std.string(value);
	}
	#end
}
